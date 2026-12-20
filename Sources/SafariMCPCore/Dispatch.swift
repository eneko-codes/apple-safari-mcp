import Foundation
import Synchronization

public struct ToolReply: Sendable {
    public var text: String
    public var objects: [TouchedObject]
    public var count: Int?

    public init(_ text: String, objects: [TouchedObject], count: Int? = nil) {
        self.text = text
        self.objects = objects
        self.count = count
    }
}

final class Subject: Sendable {
    private let held = Mutex<[TouchedObject]>([])
    var objects: [TouchedObject] { held.withLock { $0 } }
    func set(_ objects: [TouchedObject]) { held.withLock { $0 = objects } }
}

public struct SafariTools: ToolHandler {
    @TaskLocal static var subject: Subject?

    private let store: any SafariStore
    private let calendar: Calendar
    private let format: Format
    private let deadline: Duration

    public init(
        store: any SafariStore,
        calendar: Calendar = .current,
        deadline: Duration = ToolCatalog.callDeadline
    ) {
        self.store = store
        self.calendar = calendar
        self.format = Format(calendar: calendar)
        self.deadline = deadline
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let subject = Subject()
        let outcome = await Self.$subject.withValue(subject) {
            await Deadline.run(within: deadline) {
                do {
                    return Result<ToolReply, any Error>.success(try await run(parameters))
                } catch {
                    return .failure(error)
                }
            }
        }
        switch outcome {
        case .success(let reply)?:
            return ToolOutput(text: reply.text, objects: reply.objects, count: reply.count)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started, objects: subject.objects)
        case nil:
            let writes =
                ToolCatalog.all().first { $0.name == parameters.name }?
                .annotations.readOnlyHint == false
            let (seconds, attoseconds) = deadline.components
            let timeout =
                parameters.name == ToolCatalog.sendTabContentsName
                ? ToolError.mailMayHaveBeenSent(number: nil, detail: nil)
                : ToolError.timedOut(seconds: Int(seconds) + (attoseconds > 0 ? 1 : 0), changes: writes)
            return failure(timeout, tool: parameters.name, since: started, objects: subject.objects)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let known = error as? ToolError ?? .storeFailure(error.localizedDescription)
        return ToolOutput(failure: Diagnostics.kind(of: known), text: known.message, objects: objects)
    }

    private func run(_ parameters: ToolCall) async throws -> ToolReply {
        let arguments = Arguments(parameters.arguments, calendar: calendar)
        guard ToolCatalog.all().contains(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        try arguments.refuseUnknown(allowed: ToolCatalog.argumentNames(of: parameters.name))

        switch parameters.name {
        case ToolCatalog.statusName: return try await status()
        case ToolCatalog.windowsListName: return try await windows(arguments)
        case ToolCatalog.windowUpdateName: return try await updateWindow(arguments)
        case ToolCatalog.windowCloseName: return try await closeWindow(arguments)
        case ToolCatalog.tabsListName: return try await tabs(arguments)
        case ToolCatalog.tabTextName: return try await tabContent(arguments, kind: .text)
        case ToolCatalog.tabSourceName: return try await tabContent(arguments, kind: .source)
        case ToolCatalog.tabCreateName: return try await createTab(arguments)
        case ToolCatalog.documentCreateName: return try await createDocument(arguments)
        case ToolCatalog.tabUpdateName: return try await updateTab(arguments)
        case ToolCatalog.tabCloseName: return try await closeTab(arguments)
        case ToolCatalog.doJavaScriptName: return try await doJavaScript(arguments)
        case ToolCatalog.searchTheWebName: return try await searchTheWeb(arguments)
        case ToolCatalog.sendTabContentsName: return try await sendTabContents(arguments)
        case ToolCatalog.showBookmarksName: return try await showBookmarks()
        case ToolCatalog.readingListAddName: return try await addReadingListItem(arguments)
        case ToolCatalog.printDocumentName: return try await printDocument(arguments)
        default: throw ToolError.unknownTool(parameters.name)
        }
    }

    private func requireSafari() throws {
        let state = store.availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }
    }

    private func requireConfirmation(_ confirmed: Bool, for action: ConfirmedAction) throws {
        guard confirmed else { throw ToolError.confirmationRequired(action) }
    }

    private func requireName(_ expected: String, is present: String, kind: String) throws {
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed(expected).caseInsensitiveCompare(trimmed(present)) == .orderedSame else {
            throw ToolError.nameMismatch(kind: kind, expected: expected, present: present)
        }
    }

    private func concerning(_ objects: TouchedObject...) {
        Self.subject?.set(objects)
    }

    private func object(_ tab: TabSummary) -> TouchedObject {
        let page = Address.page(of: tab.url)
        let name = tab.name.isEmpty ? (page.isEmpty ? "untitled tab" : page) : tab.name
        return TouchedObject(name: name, identifier: tab.id.text)
    }

    private func object(_ window: WindowRecord) -> TouchedObject {
        let page = window.currentTab.map { Address.page(of: $0.url) } ?? ""
        let name = window.name.isEmpty ? (page.isEmpty ? "untitled window" : page) : window.name
        return TouchedObject(name: name, identifier: String(window.id))
    }

    private func described(_ tab: TabSummary) -> String {
        let page = Address.page(of: tab.url)
        let title = tab.name.isEmpty ? "an untitled page" : "'\(ToolStandard.echo(tab.name))'"
        return page.isEmpty ? "the tab \(title)" : "the tab \(title) (\(page))"
    }

    private func described(_ window: WindowRecord) -> String {
        let title = window.presentName.isEmpty ? "an untitled page" : "'\(ToolStandard.echo(window.presentName))'"
        return "the window \(title) (id \(window.id))"
    }

    private func verified(_ id: TabID) async throws -> TabSummary {
        let live = try await store.tabSummary(id)
        concerning(object(live))
        guard id.matches(url: live.url) else {
            throw ToolError.tabChanged(id: id.text, url: live.url)
        }
        return live
    }

    private func named(_ id: TabID, expected: String) async throws -> TabSummary {
        let live = try await verified(id)
        try requireName(expected, is: live.presentName, kind: "tab")
        return live
    }

    private func existing(_ windowID: Int, expected: String) async throws -> WindowRecord {
        let window = try await store.window(windowID)
        concerning(object(window))
        try requireName(expected, is: window.presentName, kind: "window")
        return window
    }

    private func status() async throws -> ToolReply {
        let state = store.availability()
        let application = state == .ready ? try await store.application() : nil
        return ToolReply(
            format.status(state, application: application, binaryPath: Self.binaryPath), objects: [])
    }

    private func windows(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultWindowLimit, limits: ToolCatalog.windowLimitRange)
        try requireSafari()
        let windows = try await store.windows().sorted { ($0.index, $0.id) < ($1.index, $1.id) }
        let shown = Array(windows.dropFirst(page.offset).prefix(page.limit))
        return ToolReply(
            format.windowList(
                shown, offset: page.offset, total: windows.count, limit: page.limit,
                notices: arguments.notices),
            objects: shown.map(object))
    }

    private func updateWindow(_ arguments: Arguments) async throws -> ToolReply {
        let windowID = try arguments.windowID()
        var changes = WindowChanges()
        changes.bounds = try arguments.bounds("bounds")
        changes.index = try arguments.optionalInteger("index", atLeast: 1)
        changes.miniaturized = try arguments.optionalBool("miniaturized")
        changes.visible = try arguments.optionalBool("visible")
        changes.zoomed = try arguments.optionalBool("zoomed")
        changes.currentTab = try arguments.optionalTabID("currentTab")
        guard !changes.isEmpty else {
            throw ToolError.nothingToChange(
                allowed: ToolCatalog.argumentNames(of: ToolCatalog.windowUpdateName).filter {
                    $0 != "window"
                })
        }
        if let tab = changes.currentTab, tab.windowID != windowID {
            throw ToolError.badArgument(
                name: "currentTab", reason: "that tab belongs to window \(tab.windowID), not \(windowID)")
        }
        try requireSafari()
        let window = try await store.updateWindow(windowID, changes: changes)
        let kept = changes.notApplied(in: window)
        var touched = [object(window)]
        if let tab = window.currentTab, changes.currentTab != nil { touched.append(object(tab)) }
        return ToolReply(
            format.windowReceipt("Changed \(described(window)).", window, notApplied: kept),
            objects: touched)
    }

    private func closeWindow(_ arguments: Arguments) async throws -> ToolReply {
        let windowID = try arguments.windowID()
        let expected = try arguments.expectedName()
        try requireConfirmation(try arguments.bool("confirm"), for: .closeWindow)
        try requireSafari()
        let window = try await existing(windowID, expected: expected)
        let closed = try await store.closeWindow(windowID)
        let tabs = closed.tabs.count == 1 ? "its 1 tab" : "its \(closed.tabs.count) tabs"
        return ToolReply(
            format.windowReceipt(
                "Closed \(described(window)) with \(tabs). This server cannot reopen it.", closed,
                permanent: true),
            objects: [object(window)])
    }

    private func tabs(_ arguments: Arguments) async throws -> ToolReply {
        let window = try arguments.optionalWindowID()
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultTabLimit, limits: ToolCatalog.tabLimitRange)
        try requireSafari()
        let windows: [WindowRecord]
        if let window {
            windows = [try await store.window(window)]
        } else {
            windows = try await store.windows()
        }
        let rows = windows
            .flatMap(\.tabs)
            .sorted { ($0.id.windowID, $0.id.index) < ($1.id.windowID, $1.id.index) }
        let shown = Array(rows.dropFirst(page.offset).prefix(page.limit))
        return ToolReply(
            format.tabList(
                shown, offset: page.offset, total: rows.count, limit: page.limit,
                notices: arguments.notices),
            objects: shown.map(object))
    }

    private func tabContent(_ arguments: Arguments, kind: TabContentKind) async throws -> ToolReply {
        let id = try arguments.tabID()
        let window = try arguments.window()
        try requireSafari()
        let content = try await store.tabContent(id, kind: kind)
        let touched = TouchedObject(
            name: content.name.isEmpty ? Address.page(of: content.url) : content.name, identifier: id.text)
        return ToolReply(
            format.tabContent(
                content, id: id, characterOffset: window.characterOffset,
                maxCharacters: window.maxCharacters, notices: arguments.notices),
            objects: [touched])
    }

    private func createTab(_ arguments: Arguments) async throws -> ToolReply {
        let windowID = try arguments.optionalWindowID()
        let url = try arguments.optionalURL()
        try requireSafari()
        let tab = try await store.createTab(windowID: windowID, url: url)
        let loading = url.map { ", loading \(ToolStandard.echo($0))" } ?? ""
        return ToolReply(
            format.tabReceipt(
                "Created \(described(tab)) at position \(tab.id.index) of window \(tab.id.windowID)\(loading).", tab,
                notices: url.map { [Notice.loading(requested: $0)] } ?? []),
            objects: [object(tab)])
    }

    private func createDocument(_ arguments: Arguments) async throws -> ToolReply {
        let url = try arguments.optionalURL()
        try requireSafari()
        let window = try await store.createDocument(url: url)
        let loading = url.map { ", loading \(ToolStandard.echo($0))" } ?? ""
        return ToolReply(
            format.windowReceipt(
                "Created \(described(window))\(loading).", window,
                notices: url.map { [Notice.loading(requested: $0)] } ?? []),
            objects: [object(window)])
    }

    private func updateTab(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.tabID()
        let expected = try arguments.expectedName()
        let url = try arguments.url()
        try requireSafari()
        let left = try await named(id, expected: expected)
        let arrived = try await store.updateTab(id, url: url)
        return ToolReply(
            format.tabReceipt(
                "Navigated \(described(left)) to \(ToolStandard.echo(url)); it now shows \(described(arrived)).",
                arrived, notices: [Notice.loading(requested: url)]),
            objects: [object(arrived)])
    }

    private func closeTab(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.tabID()
        let expected = try arguments.expectedName()
        try requireConfirmation(try arguments.bool("confirm"), for: .closeTab)
        try requireSafari()
        _ = try await named(id, expected: expected)
        let closed = try await store.closeTab(id)
        return ToolReply(
            format.tabReceipt(
                "Closed \(described(closed)). This server cannot reopen it.", closed, permanent: true),
            objects: [object(closed)])
    }

    private func doJavaScript(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.tabID()
        let expected = try arguments.expectedName()
        let script = try arguments.requiredString("script")
        let maxCharacters = try arguments.maxCharacters()
        try requireConfirmation(try arguments.bool("confirm"), for: .doJavaScript)
        try requireSafari()
        let live = try await named(id, expected: expected)
        let result = try await store.doJavaScript(id, script: script)
        return ToolReply(
            format.javascriptResult(
                "Ran a script in \(described(live)).", tab: live, result: result,
                maxCharacters: maxCharacters, notices: arguments.notices),
            objects: [object(live)])
    }

    private func searchTheWeb(_ arguments: Arguments) async throws -> ToolReply {
        let query = try arguments.requiredString("query")
        let tab = try arguments.optionalTabID()
        let expected = try arguments.optionalExpectedName()
        guard tab != nil || expected == nil else {
            throw ToolError.badArgument(
                name: "expected_name", reason: "it names the tab given in 'tab', and no tab was given")
        }
        if tab != nil, expected == nil { throw ToolError.missingArgument("expected_name") }
        try requireSafari()
        var live: TabSummary?
        if let tab, let expected { live = try await named(tab, expected: expected) }
        try await store.searchTheWeb(query: query, in: tab)
        let place = live.map { "in \(described($0))" } ?? "in a tab Safari chose"
        var result: [String: Value] = ["query": .string(query), "tab": .null]
        let fields = Format.Fields()
        if let live {
            result["tab"] = [
                "tab": .string(live.id.text),
                "name": .string(fields.fit(live.name, field: "name", width: ToolCatalog.titleWidth)),
                "URL": .string(fields.fit(live.url, field: "URL", width: ToolCatalog.urlWidth)),
            ]
        }
        return ToolReply(
            format.receipt(
                "Searched the web for '\(ToolStandard.echo(query))' \(place).", .object(result),
                notices: fields.clippedNotices(tool: ToolCatalog.tabTextName)),
            objects: live.map { [object($0)] } ?? [], count: 1)
    }

    private func sendTabContents(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.tabID()
        let expected = try arguments.expectedName()
        try requireConfirmation(try arguments.bool("confirm"), for: .emailContents)
        try requireSafari()
        let live = try await named(id, expected: expected)
        try await store.emailContents(of: id)
        return ToolReply(
            format.tabReceipt(
                "Handed the contents of \(described(live)) to Mail. Whether Mail sent them or left a draft was not observed: check Mail's Drafts, Outbox and Sent mailboxes.",
                live),
            objects: [object(live)])
    }

    private func showBookmarks() async throws -> ToolReply {
        try requireSafari()
        try await store.showBookmarks()
        return ToolReply(
            format.receipt("Opened Safari's bookmarks view.", .null),
            objects: [TouchedObject(name: "Safari bookmarks")])
    }

    private func addReadingListItem(_ arguments: Arguments) async throws -> ToolReply {
        let url = try arguments.url()
        let title = try arguments.optionalString("withTitle")
        let previewText = try arguments.optionalString("andPreviewText")
        try requireSafari()
        try await store.addReadingListItem(url: url, title: title, previewText: previewText)
        let host = Address.host(of: url)
        let fields = Format.Fields()
        let result: Value = [
            "URL": .string(fields.fit(url, field: "URL", width: ToolCatalog.urlWidth)),
            "withTitle": title.map { .string(fields.fit($0, field: "withTitle", width: ToolCatalog.titleWidth)) } ?? .null,
            "andPreviewText": previewText.map { .string(fields.fit($0, field: "andPreviewText", width: ToolCatalog.urlWidth)) } ?? .null,
        ]
        return ToolReply(
            format.receipt(
                "Saved \(ToolStandard.echo(url)) to the Reading List\(title.map { " as '\(ToolStandard.echo($0))'" } ?? ""). Safari cannot show the Reading List, so adding the same address again saves it twice.",
                result, notices: fields.shownCutNotices()),
            objects: [TouchedObject(name: title ?? host, identifier: host)])
    }

    private func printDocument(_ arguments: Arguments) async throws -> ToolReply {
        let windowID = try arguments.windowID()
        let expected = try arguments.expectedName()
        let printDialog = try arguments.optionalBool("printDialog") ?? true
        var settings = PrintSettings()
        settings.copies = try arguments.optionalQuantity("copies", in: ToolCatalog.printNumberRange)
        settings.collating = try arguments.optionalBool("collating")
        settings.startingPage = try arguments.optionalQuantity("startingPage", in: ToolCatalog.printNumberRange)
        settings.endingPage = try arguments.optionalQuantity("endingPage", in: ToolCatalog.printNumberRange)
        settings.pagesAcross = try arguments.optionalQuantity("pagesAcross", in: ToolCatalog.printNumberRange)
        settings.pagesDown = try arguments.optionalQuantity("pagesDown", in: ToolCatalog.printNumberRange)
        settings.requestedPrintTime = try arguments.optionalDate("requestedPrintTime")
        settings.errorHandling = try arguments.optionalEnumeration(
            "errorHandling", as: PrintErrorHandling.self)
        settings.faxNumber = try arguments.optionalString("faxNumber")
        settings.targetPrinter = try arguments.optionalString("targetPrinter")
        if let first = settings.startingPage, let last = settings.endingPage, last < first {
            throw ToolError.badArgument(
                name: "endingPage", reason: "it is before 'startingPage'")
        }
        let confirmed = try arguments.bool("confirm")
        if !printDialog || settings.faxNumber != nil {
            try requireConfirmation(confirmed, for: .print)
        }
        try requireSafari()
        let window = try await existing(windowID, expected: expected)
        try await store.printDocument(windowID: windowID, settings: settings, printDialog: printDialog)

        var sent: [String: Value] = [
            "window": ["id": .int(window.id), "name": .string(ToolStandard.echo(window.presentName))],
            "printDialog": .bool(printDialog),
        ]
        sent["copies"] = settings.copies.map { .int($0) } ?? .null
        sent["collating"] = settings.collating.map { .bool($0) } ?? .null
        sent["startingPage"] = settings.startingPage.map { .int($0) } ?? .null
        sent["endingPage"] = settings.endingPage.map { .int($0) } ?? .null
        sent["pagesAcross"] = settings.pagesAcross.map { .int($0) } ?? .null
        sent["pagesDown"] = settings.pagesDown.map { .int($0) } ?? .null
        sent["requestedPrintTime"] = settings.requestedPrintTime.map { .string(format.date($0)) } ?? .null
        sent["errorHandling"] = settings.errorHandling.map { .string($0.rawValue) } ?? .null
        sent["faxNumber"] = settings.faxNumber.map { .string($0) } ?? .null
        sent["targetPrinter"] = settings.targetPrinter.map { .string($0) } ?? .null
        let how = printDialog ? "Opened Safari's print dialog for" : "Sent to the printer"
        return ToolReply(
            format.receipt(
                "\(how) \(described(window)). Safari reports nothing else.", .object(sent),
                notices: arguments.notices),
            objects: [object(window)])
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }
}
