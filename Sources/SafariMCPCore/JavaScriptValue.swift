import Foundation

extension EventSafariStore {

    static let noValue = "(no value)"

    static let userFields = Code("usrf")

    static func render(_ value: EventValue) throws -> String {
        switch value {
        case .missing: return noValue
        case .text(let text): return text
        case .list, .record:
            let object = try jsonObject(value)
            guard JSONSerialization.isValidJSONObject(object),
                let data = try? JSONSerialization.data(
                    withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
                let text = String(data: data, encoding: .utf8)
            else { throw unreadable(value) }
            return text
        default:
            return try scalar(value)
        }
    }

    private static func scalar(_ value: EventValue) throws -> String {
        switch value {
        case .boolean(let flag): return flag ? "true" : "false"
        case .integer(let number): return String(number)
        case .real(let number):
            return number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : "\(number)"
        case .date(let moment):
            return moment.formatted(.iso8601)
        case .type(let code), .enumerated(let code): return code.description
        case .text(let text): return text
        default: throw unreadable(value)
        }
    }

    private static func jsonObject(_ value: EventValue) throws -> Any {
        switch value {
        case .missing: return NSNull()
        case .text(let text): return text
        case .boolean(let flag): return flag
        case .integer(let number): return number
        case .real(let number): return number
        case .date, .type, .enumerated: return try scalar(value)
        case .list(let items): return try items.map(jsonObject)
        case .record(let fields):
            var object: [String: Any] = [:]
            for field in fields {
                if field.key == userFields, case .list(let pairs) = field.value {
                    for position in stride(from: 0, to: pairs.count - 1, by: 2) {
                        guard case .text(let key) = pairs[position] else { throw unreadable(value) }
                        object[key] = try jsonObject(pairs[position + 1])
                    }
                } else {
                    object[field.key.description] = try jsonObject(field.value)
                }
            }
            return object
        case .specifier, .insertion, .data: throw unreadable(value)
        }
    }

    static func unreadable(_ value: EventValue) -> ToolError {
        .storeFailure(
            "The script ran, but Safari answered with \(value.typeName), which this server cannot read. The script was not run again.")
    }
}
