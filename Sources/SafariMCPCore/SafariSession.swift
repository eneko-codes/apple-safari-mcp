import Foundation

public struct SafariSession: Sendable {
    public let connection: any SafariConnection
    public let eventTimeout: Duration

    public static let defaultEventTimeout = Duration.seconds(ToolCatalog.eventTimeoutSeconds)

    public init(connection: any SafariConnection, eventTimeout: Duration = SafariSession.defaultEventTimeout) {
        self.connection = connection
        self.eventTimeout = eventTimeout
    }

    public enum Outcome: Sendable {
        case value(EventValue)
        case failed(EventFailure)
    }

    func failure(_ failure: EventFailure, changes: Bool) -> ToolError {
        if failure.number == EventFailure.timedOut {
            return .eventTimedOut(seconds: Int(eventTimeout.components.seconds), changes: changes)
        }
        let detail = failure.message.map { ": \(ToolStandard.echo($0))" } ?? ""
        return .storeFailure("Safari did not carry out an Apple event (error \(failure.number))\(detail)")
    }

    @discardableResult
    func send(_ event: ScriptEvent) async throws -> EventValue {
        try await connection.send(event, timeout: eventTimeout)
    }

    public func outcome(of target: Specifier) async throws -> Outcome {
        do {
            return .value(try await send(SafariTerms.Commands.get.event(direct: .specifier(target))))
        } catch let failure as EventFailure where !failure.safariIsLost {
            return .failed(failure)
        }
    }

    func get(_ target: Specifier) async throws -> EventValue {
        try await send(SafariTerms.Commands.get.event(direct: .specifier(target)))
    }

    func read(_ definition: PropertyDefinition, of target: Specifier) async throws -> EventValue {
        switch try await outcome(of: target.property(definition.code)) {
        case .value(let value): return value
        case .failed(let failure): throw Self.readFailure(failure, property: definition.name)
        }
    }

    static func readFailure(_ failure: EventFailure, property: String) -> ToolError {
        .readFailed(property: property, number: failure.number, detail: failure.message)
    }

    func column(_ definition: PropertyDefinition, of elements: Specifier)
        async throws -> [EventValue]
    {
        switch try await outcome(of: elements.property(definition.code)) {
        case .value(let reply): return reply.listValue ?? [reply]
        case .failed(let failure): throw Self.readFailure(failure, property: definition.name)
        }
    }

    func set(_ definition: PropertyDefinition, of target: Specifier, to value: EventValue) async throws {
        try await send(
            SafariTerms.Commands.set.event(
                direct: .specifier(target.property(definition.code)), [("to", value)]))
    }

    func count(_ kind: Code, of container: Specifier) async throws -> Int {
        let reply = try await send(
            SafariTerms.Commands.count.event(direct: .specifier(container), [("each", .type(kind))]))
        guard let total = reply.integerValue else {
            throw ToolError.storeFailure("Safari did not answer a count with a number.")
        }
        return total
    }

    func countOrNone(_ kind: Code, of container: Specifier) async throws -> Int {
        do {
            return try await count(kind, of: container)
        } catch let failure as EventFailure where failure.number == EventFailure.noSuchObject {
            return 0
        }
    }
}

extension EventValue {
    var typeName: String {
        switch self {
        case .missing: return "a missing value"
        case .boolean: return "a boolean"
        case .integer: return "an integer"
        case .real: return "a real number"
        case .text: return "text"
        case .date: return "a date"
        case .type: return "a type"
        case .enumerated: return "an enumerator"
        case .list(let items): return "a list of \(items.count)"
        case .record: return "a record"
        case .specifier: return "an object"
        case .insertion: return "a location"
        case .data(let code, let bytes): return "\(bytes.count) bytes of type '\(code)'"
        }
    }
}

extension PropertyDefinition {
    func unexpected(_ value: EventValue) -> ToolError {
        .storeFailure("Safari answered '\(name)' with \(value.typeName) where a different type was expected.")
    }

    func text(_ value: EventValue) throws -> String {
        switch value {
        case .text(let text): return text
        case .missing: return ""
        default: throw unexpected(value)
        }
    }

    func integer(_ value: EventValue) throws -> Int {
        switch value {
        case .missing: return 0
        default:
            guard let number = value.integerValue else { throw unexpected(value) }
            return number
        }
    }

    func boolean(_ value: EventValue) throws -> Bool {
        switch value {
        case .missing: return false
        case .boolean(let flag): return flag
        default: throw unexpected(value)
        }
    }

    func rectangle(_ value: EventValue) throws -> [Int] {
        guard case .list(let items) = value else { throw unexpected(value) }
        let edges = items.compactMap(\.integerValue)
        guard edges.count == 4, items.count == 4 else { throw unexpected(value) }
        return edges
    }
}
