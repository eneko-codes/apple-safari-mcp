import Foundation
public final class Arguments {
    private let values: [String: Value]
    private let calendar: Calendar
    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?, calendar: Calendar) {
        self.values = values ?? [:]
        self.calendar = calendar
    }
    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }
    public func refuseUnknown(allowed: [String]) throws {
        let unknown = values.keys.filter { !allowed.contains($0) }.sorted()
        guard let first = unknown.first else { return }
        throw ToolError.unknownArgument(
            name: first, others: unknown.count - 1, allowed: allowed.sorted())
    }

    public func expectedName(_ name: String = "expected_name") throws -> String {
        guard let raw = given(name) else { throw ToolError.missingArgument(name) }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        return text
    }

    public func optionalExpectedName(_ name: String = "expected_name") throws -> String? {
        guard given(name) != nil else { return nil }
        return try expectedName(name)
    }

    public func requiredString(_ name: String) throws -> String {
        guard given(name) != nil else { throw ToolError.missingArgument(name) }
        guard let text = try optionalString(name) else {
            throw ToolError.badArgument(name: name, reason: "it is empty")
        }
        return text
    }
    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    public func bool(_ name: String) throws -> Bool {
        guard let raw = given(name) else { return false }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }
    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let raw = given(name) else { return fallback }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }
    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: ToolCatalog.offsetRange)
        )
    }
    public func window() throws -> (characterOffset: Int, maxCharacters: Int) {
        (
            try int("character_offset", default: 0, in: ToolCatalog.characterOffsetRange),
            try maxCharacters()
        )
    }

    public func maxCharacters() throws -> Int {
        try int(
            "max_characters", default: ToolCatalog.defaultMaxCharacters,
            in: ToolCatalog.maxCharactersRange)
    }

    public func optionalDate(_ name: String) throws -> Date? {
        guard let raw = try optionalString(name) else { return nil }
        let refusal = ToolError.badDate(argument: name, value: raw)

        let parts = raw.split(separator: "T", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { throw refusal }
        let hasOffset =
            parts.count == 2
            && (parts[1].contains("+") || parts[1].contains("-")
                || parts[1].uppercased().hasSuffix("Z"))

        let dayParts = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard dayParts.count == 3, let year = Int(dayParts[0]), let month = Int(dayParts[1]),
            let day = Int(dayParts[2]), Self.dayExists(year: year, month: month, day: day)
        else { throw refusal }

        if hasOffset {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: raw) else { throw refusal }
            return date
        }

        var components = DateComponents(year: year, month: month, day: day)
        var precisionIsDay = true
        if parts.count == 2 {
            let time = parts[1].split(separator: ":", omittingEmptySubsequences: false)
            guard time.count == 2 || time.count == 3, let hour = Int(time[0]),
                let minute = Int(time[1]), (0...23).contains(hour), (0...59).contains(minute)
            else { throw refusal }
            components.hour = hour
            components.minute = minute
            precisionIsDay = false
            if time.count == 3 {
                guard let second = Int(time[2]), (0...59).contains(second) else { throw refusal }
                components.second = second
            }
        }
        guard let date = calendar.date(from: components) else { throw refusal }
        let readBack = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        guard readBack.year == year, readBack.month == month, readBack.day == day,
            precisionIsDay
                || (readBack.hour == components.hour && readBack.minute == components.minute
                    && readBack.second == (components.second ?? 0))
        else { throw refusal }
        return date
    }

    private static func dayExists(year: Int, month: Int, day: Int) -> Bool {
        guard (1...12).contains(month), day >= 1 else { return false }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        guard let first = gregorian.date(from: DateComponents(year: year, month: month, day: 1)),
            let days = gregorian.range(of: .day, in: .month, for: first)
        else { return false }
        return days.contains(day)
    }
    public func optionalQuantity(_ name: String, in range: ClosedRange<Int>) throws -> Int? {
        guard given(name) != nil else { return nil }
        return try int(name, default: range.lowerBound, in: range)
    }

    public func optionalBool(_ name: String) throws -> Bool? {
        guard let raw = given(name) else { return nil }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }

    public func optionalInteger(_ name: String, atLeast minimum: Int) throws -> Int? {
        guard let raw = given(name) else { return nil }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        guard number >= minimum else {
            throw ToolError.badArgument(name: name, reason: "it must be at least \(minimum)")
        }
        return number
    }

    public func windowID(_ name: String = "window") throws -> Int {
        guard let id = try optionalInteger(name, atLeast: 1) else {
            throw ToolError.missingArgument(name)
        }
        return id
    }

    public func optionalWindowID(_ name: String = "window") throws -> Int? {
        try optionalInteger(name, atLeast: 1)
    }

    public func bounds(_ name: String) throws -> WindowBounds? {
        guard let raw = given(name) else { return nil }
        let numbers = raw.arrayValue?.compactMap(\.intValue) ?? []
        guard raw.arrayValue?.count == 4, numbers.count == 4 else {
            throw ToolError.badArgument(
                name: name, reason: "four whole numbers were expected: left, top, right, bottom")
        }
        guard numbers[2] > numbers[0], numbers[3] > numbers[1] else {
            throw ToolError.badArgument(
                name: name, reason: "right must be greater than left and bottom greater than top")
        }
        return WindowBounds(left: numbers[0], top: numbers[1], right: numbers[2], bottom: numbers[3])
    }

    public func optionalEnumeration<Case: RawRepresentable & CaseIterable>(
        _ name: String, as type: Case.Type
    ) throws -> Case? where Case.RawValue == String {
        guard let text = try optionalString(name) else { return nil }
        guard let found = Case(rawValue: text) else {
            let allowed = Case.allCases.map(\.rawValue).joined(separator: ", ")
            throw ToolError.badArgument(name: name, reason: "it must be one of: \(allowed)")
        }
        return found
    }

    public func tabID(_ name: String = "tab") throws -> TabID {
        let raw = try requiredString(name)
        guard let id = TabID.parse(raw) else { throw ToolError.badIdentifier(raw) }
        return id
    }

    public func optionalTabID(_ name: String = "tab") throws -> TabID? {
        guard let raw = try optionalString(name) else { return nil }
        guard let id = TabID.parse(raw) else { throw ToolError.badIdentifier(raw) }
        return id
    }
    public static let allowedSchemes: Set<String> = ["http", "https"]

    static func scriptSafeURL(_ raw: String, argument: String) throws -> String {
        let controlsAndSpace = CharacterSet(charactersIn: "\u{0}"..."\u{20}")
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars where scalar != "\t" && scalar != "\n" && scalar != "\r" {
            scalars.append(scalar)
        }
        var text = String(scalars)
        while let first = text.unicodeScalars.first, controlsAndSpace.contains(first) {
            text.unicodeScalars.removeFirst()
        }
        while let last = text.unicodeScalars.last, controlsAndSpace.contains(last) {
            text.unicodeScalars.removeLast()
        }
        guard !text.isEmpty else { throw ToolError.badArgument(name: argument, reason: "it is empty") }
        guard let colon = text.firstIndex(of: ":") else {
            throw ToolError.badArgument(
                name: argument, reason: "it needs an http or https scheme, as in https://example.com")
        }
        let scheme = String(text[text.startIndex..<colon]).lowercased()
        let isScheme =
            scheme.first?.isASCII == true && scheme.first?.isLetter == true
            && scheme.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || "+-.".contains($0) }
        guard isScheme else {
            throw ToolError.badArgument(
                name: argument, reason: "it needs an http or https scheme, as in https://example.com")
        }
        guard scheme != "javascript" else { throw ToolError.javascriptURL(argument: argument) }
        guard Self.allowedSchemes.contains(scheme) else {
            throw ToolError.unsupportedScheme(argument: argument, scheme: scheme)
        }
        return text
    }

    public func url(_ name: String = "URL") throws -> String {
        try Self.scriptSafeURL(try requiredString(name), argument: name)
    }

    public func optionalURL(_ name: String = "URL") throws -> String? {
        guard let raw = try optionalString(name) else { return nil }
        return try Self.scriptSafeURL(raw, argument: name)
    }
}
