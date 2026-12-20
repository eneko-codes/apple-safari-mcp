import Foundation

public struct Format: Sendable {
    let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    static func oneLine(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func clip(_ text: String, to width: Int) -> (text: String, wasClipped: Bool) {
        text.count > width ? (String(text.prefix(width)) + "…", true) : (text, false)
    }

    func date(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: date)
    }

    final class Fields {
        private var longest: [String: (width: Int, total: Int)] = [:]

        func fit(_ text: String, field: String, width: Int) -> String {
            let result = Format.clip(Format.oneLine(text), to: width)
            if result.wasClipped {
                let total = Format.oneLine(text).count
                longest[field] = (width, max(longest[field]?.total ?? 0, total))
            }
            return result.text
        }

        func clippedNotices(tool: String) -> [String] {
            longest.keys.sorted().compactMap { field in
                longest[field].map { Notice.clipped(field: field, width: $0.width, tool: tool) }
            }
        }

        func shownCutNotices() -> [String] {
            longest.keys.sorted().compactMap { field in
                longest[field].map { "\(field) is shown cut to \($0.width) characters in this receipt; Safari received it whole." }
            }
        }

        func cutForGoodNotices() -> [String] {
            longest.keys.sorted().compactMap { field in
                longest[field].map { Notice.cutForGood(limit: $0.width, total: $0.total) }
            }
        }
    }

    static func name(_ availability: SafariAvailability) -> String {
        switch availability {
        case .ready: return "ready"
        case .notInstalled: return "notInstalled"
        case .notRunning: return "notRunning"
        case .automationDenied: return "automationDenied"
        case .consentNotGranted: return "consentNotGranted"
        }
    }

    public func status(
        _ state: SafariAvailability, application: ApplicationRecord?, binaryPath: String
    ) -> String {
        var fields: [String: Value] = [
            "availability": .string(Self.name(state)),
            "target": .string(SystemSafariConnection.bundleIdentifier),
            "binary": .string(binaryPath),
            "process": .int(Int(ProcessInfo.processInfo.processIdentifier)),
            "timeLimitSeconds": .int(Int(ToolCatalog.callDeadline.components.seconds)),
            "application": .null,
        ]
        if let application {
            fields["application"] = [
                "name": .string(application.name), "version": .string(application.version),
                "frontmost": .bool(application.frontmost),
            ]
        }
        let body = Self.json(.object(fields))
        guard state != .ready else { return body }
        return ToolStandard.withNotices([ToolError.availabilityMessage(state)], body)
    }

    func value(_ tab: TabSummary, fields: Fields) -> Value {
        [
            "window": .int(tab.id.windowID), "index": .int(tab.id.index),
            "name": .string(fields.fit(tab.name, field: "name", width: ToolCatalog.titleWidth)),
            "URL": .string(fields.fit(tab.url, field: "URL", width: ToolCatalog.urlWidth)),
            "visible": .bool(tab.visible), "tab": .string(tab.id.text),
        ]
    }

    func value(_ window: WindowRecord, fields: Fields) -> Value {
        let current: Value =
            window.currentTab.map {
                [
                    "index": .int($0.id.index),
                    "name": .string(fields.fit($0.presentName, field: "name", width: ToolCatalog.titleWidth)),
                    "tab": .string($0.id.text),
                ]
            } ?? .null
        return [
            "id": .int(window.id),
            "name": .string(fields.fit(window.name, field: "name", width: ToolCatalog.titleWidth)),
            "index": .int(window.index),
            "bounds": .array(window.bounds.rectangle.map(Value.int)),
            "closeable": .bool(window.closeable), "miniaturizable": .bool(window.miniaturizable),
            "miniaturized": .bool(window.miniaturized), "resizable": .bool(window.resizable),
            "visible": .bool(window.visible), "zoomable": .bool(window.zoomable),
            "zoomed": .bool(window.zoomed), "currentTab": current,
            "tabCount": .int(window.tabs.count),
        ]
    }

    public func windowList(
        _ windows: [WindowRecord], offset: Int, total: Int, limit: Int, notices: [String]
    ) -> String {
        ToolStandard.fitting(limit) { size in
            let shown = Array(windows.prefix(size))
            let fields = Fields()
            let rows = shown.map { value($0, fields: fields) }
            let position = Notice.page(
                offset: offset, count: shown.count, total: total, things: "windows")
            return ToolStandard.withNotices(
                notices + [position].compactMap { $0 } + fields.cutForGoodNotices(),
                Self.json(.array(rows)))
        }
    }

    public func tabList(
        _ tabs: [TabSummary], offset: Int, total: Int, limit: Int, notices: [String]
    ) -> String {
        ToolStandard.fitting(limit) { size in
            let shown = Array(tabs.prefix(size))
            let fields = Fields()
            let rows = shown.map { value($0, fields: fields) }
            let position = Notice.page(
                offset: offset, count: shown.count, total: total, things: "tabs")
            return ToolStandard.withNotices(
                notices + [position].compactMap { $0 }
                    + fields.clippedNotices(tool: ToolCatalog.tabTextName),
                Self.json(.array(rows)))
        }
    }

    public func tabContent(
        _ tab: TabContent, id: TabID, characterOffset: Int, maxCharacters: Int, notices: [String]
    ) -> String {
        let total = tab.content.count
        return ToolStandard.fitting(maxCharacters) { size in
            let window = ToolStandard.window(
                of: tab.content, characterOffset: characterOffset, maxCharacters: size)
            let fields = Fields()
            let body = Self.json([
                "tab": .string(id.text),
                "name": .string(
                    fields.fit(tab.name, field: "name", width: ToolCatalog.contentNameWidth)),
                "URL": .string(fields.fit(tab.url, field: "URL", width: ToolCatalog.contentURLWidth)),
                "length": .int(total), tab.kind.rawValue: .string(window.text),
            ])
            return ToolStandard.withNotices(
                notices + [window.notice].compactMap { $0 } + fields.cutForGoodNotices(), body)
        }
    }

    public func receipt(_ done: String, _ result: Value, notices: [String] = []) -> String {
        ToolStandard.withNotices(notices, Self.json(["done": .string(done), "result": result]))
    }

    public func tabReceipt(_ done: String, _ tab: TabSummary, permanent: Bool = false, notices: [String] = []) -> String {
        let fields = Fields()
        let body = value(tab, fields: fields)
        return receipt(
            done, body,
            notices: notices
                + (permanent
                    ? fields.cutForGoodNotices() : fields.clippedNotices(tool: ToolCatalog.tabTextName)))
    }

    public func windowReceipt(
        _ done: String, _ window: WindowRecord, notApplied: [String] = [], notices: [String] = [], permanent: Bool = false
    ) -> String {
        let fields = Fields()
        let body = value(window, fields: fields)
        let unapplied =
            notApplied.isEmpty
            ? []
            : [
                "Safari reports a different value than the one set for: \(notApplied.joined(separator: ", ")). It may apply it a moment later, or refuse it; safari_list_windows shows the state."
            ]
        return receipt(
            done, body,
            notices: notices + unapplied + (permanent ? fields.cutForGoodNotices() : fields.clippedNotices(tool: ToolCatalog.windowsListName)))
    }

    public func javascriptResult(
        _ done: String, tab: TabSummary, result: JavaScriptResult, maxCharacters: Int, notices: [String]
    ) -> String {
        ToolStandard.fitting(maxCharacters) { size in
            let total = result.result.count
            let cut = total > size
            let shown = cut ? String(result.result.prefix(size)) : result.result
            let fields = Fields()
            let note = (result.result == EventSafariStore.noValue ? [Notice.noScriptValue] : [])
                + (cut ? [Notice.cutForGood(limit: size, total: total)] : [])
                + fields.clippedNotices(tool: ToolCatalog.tabTextName)
            let page: Value = [
                "tab": .string(result.id.text),
                "name": .string(fields.fit(tab.name, field: "name", width: ToolCatalog.titleWidth)),
                "URL": .string(fields.fit(tab.url, field: "URL", width: ToolCatalog.urlWidth)),
            ]
            return ToolStandard.withNotices(
                notices + note,
                Self.json(["done": .string(done), "tab": page, "result": .string(shown)]))
        }
    }
}
