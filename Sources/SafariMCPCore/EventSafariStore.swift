import Foundation

public struct EventSafariStore: SafariStore {
    let session: SafariSession
    let settleLimit: Duration
    let settlePoll: Duration

    public static let defaultSettleLimit = Duration.seconds(3)
    public static let defaultSettlePoll = Duration.milliseconds(100)

    public init(
        connection: any SafariConnection = SystemSafariConnection(),
        eventTimeout: Duration = SafariSession.defaultEventTimeout,
        settleLimit: Duration = EventSafariStore.defaultSettleLimit,
        settlePoll: Duration = EventSafariStore.defaultSettlePoll
    ) {
        session = SafariSession(connection: connection, eventTimeout: eventTimeout)
        self.settleLimit = settleLimit
        self.settlePoll = settlePoll
    }

    public func availability() -> SafariAvailability {
        session.connection.availability()
    }

    func perform<Result>(changes: Bool, _ body: () async throws -> Result) async throws -> Result {
        let state = availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }
        do {
            return try await body()
        } catch let failure as EventFailure {
            let now = availability()
            if now.blocksCalls { throw ToolError.notAvailable(now) }
            throw session.failure(failure, changes: changes)
        }
    }

    func settle<Value>(
        _ read: () async throws -> Value, until expected: (Value) -> Bool
    ) async throws -> (value: Value, settled: Bool) {
        let clock = ContinuousClock()
        let deadline = clock.now + settleLimit
        while true {
            let value = try await read()
            if expected(value) { return (value, true) }
            if clock.now >= deadline { return (value, false) }
            try await Task.sleep(for: settlePoll)
        }
    }

    var settleSeconds: Int { Int(settleLimit.components.seconds) }

    func windowRead(
        _ windowID: Int, _ definition: PropertyDefinition, of target: Specifier,
        missingMeansGone: Bool = false
    ) async throws -> EventValue {
        switch try await session.outcome(of: target.property(definition.code)) {
        case .value(let value): return value
        case .failed(let failure) where missingMeansGone && failure.number == EventFailure.noSuchObject:
            throw ToolError.windowGone(id: windowID)
        case .failed(let failure): throw SafariSession.readFailure(failure, property: definition.name)
        }
    }

    func tabRead(
        _ id: TabID, _ definition: PropertyDefinition, of tab: Specifier, missingMeansGone: Bool = false
    ) async throws -> EventValue {
        switch try await session.outcome(of: tab.property(definition.code)) {
        case .value(let value): return value
        case .failed(let failure) where missingMeansGone && failure.number == EventFailure.noSuchObject:
            throw ToolError.tabGone(id: id.text)
        case .failed(let failure): throw SafariSession.readFailure(failure, property: definition.name)
        }
    }

    func windowIdentifiers() async throws -> [Int] {
        let definition = SafariTerms.Properties.windowID
        let reply = try await session.read(definition, of: Specifier.application.every(SafariTerms.window))
        if reply.isMissing { return [] }
        return try (reply.listValue ?? [reply]).map { try definition.integer($0) }
    }

    func requireWindow(_ windowID: Int) async throws {
        let definition = SafariTerms.Properties.windowID
        let found = try await windowRead(
            windowID, definition, of: SafariTerms.window(windowID), missingMeansGone: true)
        guard try definition.integer(found) == windowID else { throw ToolError.windowGone(id: windowID) }
    }

    func readWindow(_ windowID: Int) async throws -> WindowRecord {
        let target = SafariTerms.window(windowID)
        typealias Properties = SafariTerms.Properties
        func read(_ definition: PropertyDefinition) async throws -> EventValue {
            try await windowRead(windowID, definition, of: target)
        }
        let name = try Properties.windowName.text(
            try await windowRead(windowID, Properties.windowName, of: target, missingMeansGone: true))
        let index = try Properties.windowIndex.integer(try await read(Properties.windowIndex))
        let edges = try Properties.bounds.rectangle(try await read(Properties.bounds))
        let closeable = try Properties.closeable.boolean(try await read(Properties.closeable))
        let miniaturizable = try Properties.miniaturizable.boolean(try await read(Properties.miniaturizable))
        let miniaturized = try Properties.miniaturized.boolean(try await read(Properties.miniaturized))
        let resizable = try Properties.resizable.boolean(try await read(Properties.resizable))
        let visible = try Properties.windowVisible.boolean(try await read(Properties.windowVisible))
        let zoomable = try Properties.zoomable.boolean(try await read(Properties.zoomable))
        let zoomed = try Properties.zoomed.boolean(try await read(Properties.zoomed))

        let tabCount = try await session.countOrNone(SafariTerms.tab, of: target)
        var tabs: [TabSummary] = []
        var currentTabIndex = 0
        if tabCount > 0 {
            let elements = SafariTerms.tabs(inWindow: windowID)
            let names = try await session.column(Properties.tabName, of: elements)
            let addresses = try await session.column(Properties.tabURL, of: elements)
            let visibilities = try await session.column(Properties.tabVisible, of: elements)
            guard names.count == tabCount, addresses.count == tabCount, visibilities.count == tabCount else {
                throw ToolError.storeFailure("The tabs of a window changed while they were being read.")
            }
            for position in 0..<tabCount {
                let address = try Properties.tabURL.text(addresses[position])
                tabs.append(
                    TabSummary(
                        id: TabID(windowID: windowID, index: position + 1, url: address),
                        name: try Properties.tabName.text(names[position]), url: address,
                        visible: try Properties.tabVisible.boolean(visibilities[position])))
            }
            let current = try await read(Properties.currentTab)
            switch current {
            case .specifier(let currentSpecifier):
                currentTabIndex = try Properties.tabIndex.integer(
                    try await session.read(Properties.tabIndex, of: currentSpecifier))
            case .missing:
                currentTabIndex = 0
            default:
                throw Properties.currentTab.unexpected(current)
            }
        }
        return WindowRecord(
            id: windowID, name: name, index: index,
            bounds: WindowBounds(left: edges[0], top: edges[1], right: edges[2], bottom: edges[3]),
            closeable: closeable, miniaturizable: miniaturizable, miniaturized: miniaturized,
            resizable: resizable, visible: visible, zoomable: zoomable, zoomed: zoomed,
            currentTabIndex: currentTabIndex, tabs: tabs)
    }

    func frontBrowserWindowIdentifier() async throws -> Int {
        for identifier in try await windowIdentifiers() {
            if try await session.countOrNone(SafariTerms.tab, of: SafariTerms.window(identifier)) > 0 {
                return identifier
            }
        }
        throw ToolError.storeFailure("Safari has no browser window open.")
    }

    func locate(_ id: TabID) async throws -> (tab: Specifier, url: String) {
        let tab = SafariTerms.tab(id.index, inWindow: id.windowID)
        let definition = SafariTerms.Properties.tabURL
        let url = try definition.text(try await tabRead(id, definition, of: tab, missingMeansGone: true))
        guard id.matches(url: url) else { throw ToolError.tabChanged(id: id.text, url: url) }
        return (tab, url)
    }

    func summary(of tab: Specifier, id: TabID, url: String? = nil) async throws -> TabSummary {
        typealias Properties = SafariTerms.Properties
        var address = url ?? ""
        if url == nil {
            address = try Properties.tabURL.text(
                try await tabRead(id, Properties.tabURL, of: tab, missingMeansGone: true))
        }
        let name = try Properties.tabName.text(try await tabRead(id, Properties.tabName, of: tab))
        let visible = try Properties.tabVisible.boolean(try await tabRead(id, Properties.tabVisible, of: tab))
        return TabSummary(
            id: TabID(windowID: id.windowID, index: id.index, url: address), name: name, url: address,
            visible: visible)
    }

    public func application() async throws -> ApplicationRecord {
        try await perform(changes: false) {
            typealias Properties = SafariTerms.Properties
            let name = try Properties.applicationName.text(
                try await session.read(Properties.applicationName, of: .application))
            let version = try Properties.version.text(try await session.read(Properties.version, of: .application))
            let frontmost = try Properties.frontmost.boolean(
                try await session.read(Properties.frontmost, of: .application))
            return ApplicationRecord(name: name, version: version, frontmost: frontmost)
        }
    }

    public func windows() async throws -> [WindowRecord] {
        try await perform(changes: false) {
            var records: [WindowRecord] = []
            for identifier in try await windowIdentifiers() {
                do {
                    records.append(try await readWindow(identifier))
                } catch ToolError.windowGone {
                    continue
                }
            }
            return records
        }
    }

    public func window(_ windowID: Int) async throws -> WindowRecord {
        try await perform(changes: false) {
            try await requireWindow(windowID)
            return try await readWindow(windowID)
        }
    }

    public func tabSummary(_ id: TabID) async throws -> TabSummary {
        try await perform(changes: false) {
            try await summary(of: SafariTerms.tab(id.index, inWindow: id.windowID), id: id)
        }
    }

    public func tabContent(_ id: TabID, kind: TabContentKind) async throws -> TabContent {
        try await perform(changes: false) {
            typealias Properties = SafariTerms.Properties
            let found = try await locate(id)
            let name = try Properties.tabName.text(try await tabRead(id, Properties.tabName, of: found.tab))
            let definition = kind == .text ? Properties.tabText : Properties.tabSource
            let content = try definition.text(try await tabRead(id, definition, of: found.tab))
            return TabContent(name: name, url: found.url, kind: kind, content: content)
        }
    }

    public func createTab(windowID: Int?, url: String?) async throws -> TabSummary {
        try await perform(changes: true) {
            let target =
                if let windowID { windowID } else { try await frontBrowserWindowIdentifier() }
            try await requireWindow(target)
            let before = try await session.countOrNone(SafariTerms.tab, of: SafariTerms.window(target))
            var fields: [(String, EventValue)] = [
                ("new", .type(SafariTerms.tab)),
                (
                    "at",
                    .insertion(position: SafariTerms.endOfContainer, of: SafariTerms.tabs(inWindow: target))
                ),
            ]
            if let url {
                fields.append(
                    ("with properties", .record([RecordField(SafariTerms.Properties.tabURL.code, .text(url))])))
            }
            try await session.send(SafariTerms.Commands.make.event(fields, subject: .application))
            let counted = try await settle(
                { try await session.countOrNone(SafariTerms.tab, of: SafariTerms.window(target)) },
                until: { $0 == before + 1 })
            guard counted.settled else {
                throw ToolError.didNotSettle(action: "A new tab was requested.", seconds: settleSeconds)
            }
            let position = counted.value
            let created = try await summary(
                of: SafariTerms.tab(position, inWindow: target),
                id: TabID(windowID: target, index: position, url: ""))
            guard created.url.isEmpty, let url else { return created }
            return TabSummary(
                id: TabID(windowID: target, index: position, url: url), name: created.name, url: url,
                visible: created.visible)
        }
    }

    public func createDocument(url: String?) async throws -> WindowRecord {
        try await perform(changes: true) {
            let before = Set(try await windowIdentifiers())
            var fields: [(String, EventValue)] = [
                ("new", .type(SafariTerms.document)),
                (
                    "at",
                    .insertion(
                        position: SafariTerms.endOfContainer,
                        of: Specifier.application.every(SafariTerms.document))
                ),
            ]
            if let url {
                fields.append(
                    (
                        "with properties",
                        .record([RecordField(SafariTerms.Properties.documentURL.code, .text(url))])
                    ))
            }
            try await session.send(SafariTerms.Commands.make.event(fields, subject: .application))
            let listed = try await settle(
                { try await windowIdentifiers().first { !before.contains($0) } }, until: { $0 != nil })
            guard let created = listed.value else {
                throw ToolError.didNotSettle(
                    action: "A new window was requested.", seconds: settleSeconds)
            }
            return try await readWindow(created)
        }
    }

    public func updateTab(_ id: TabID, url: String) async throws -> TabSummary {
        try await perform(changes: true) {
            let found = try await locate(id)
            try await session.set(SafariTerms.Properties.tabURL, of: found.tab, to: .text(url))
            let navigated = try await settle(
                {
                    try SafariTerms.Properties.tabURL.text(
                        try await tabRead(id, SafariTerms.Properties.tabURL, of: found.tab))
                },
                until: { $0 == url || $0 != found.url })
            guard navigated.settled else {
                throw ToolError.didNotSettle(action: "Navigation was requested.", seconds: settleSeconds)
            }
            return try await summary(of: found.tab, id: id, url: navigated.value)
        }
    }

    public func closeTab(_ id: TabID) async throws -> TabSummary {
        try await perform(changes: true) {
            let found = try await locate(id)
            let closed = try await summary(of: found.tab, id: id, url: found.url)
            try await session.send(
                SafariTerms.Commands.close.event(
                    direct: .specifier(found.tab),
                    [("saving", .enumerated(SafariTerms.saveOptions.code(named: "no")))]))
            return closed
        }
    }

    public func updateWindow(_ windowID: Int, changes: WindowChanges) async throws -> WindowRecord {
        try await perform(changes: true) {
            typealias Properties = SafariTerms.Properties
            let target = SafariTerms.window(windowID)
            try await requireWindow(windowID)
            if let tab = changes.currentTab {
                let found = try await locate(tab)
                try await session.set(Properties.currentTab, of: target, to: .specifier(found.tab))
            }
            if let bounds = changes.bounds {
                try await session.set(Properties.bounds, of: target, to: .list(bounds.rectangle.map(EventValue.integer)))
            }
            if let zoomed = changes.zoomed { try await session.set(Properties.zoomed, of: target, to: .boolean(zoomed)) }
            if let miniaturized = changes.miniaturized {
                try await session.set(Properties.miniaturized, of: target, to: .boolean(miniaturized))
            }
            if let visible = changes.visible {
                try await session.set(Properties.windowVisible, of: target, to: .boolean(visible))
            }
            if let index = changes.index {
                try await session.set(Properties.windowIndex, of: target, to: .integer(index))
            }
            return try await settle(
                { try await readWindow(windowID) }, until: { changes.notApplied(in: $0).isEmpty }
            ).value
        }
    }

    public func closeWindow(_ windowID: Int) async throws -> WindowRecord {
        try await perform(changes: true) {
            let record = try await readWindow(windowID)
            try await session.send(
                SafariTerms.Commands.close.event(
                    direct: .specifier(SafariTerms.window(windowID)),
                    [("saving", .enumerated(SafariTerms.saveOptions.code(named: "no")))]))
            return record
        }
    }

    public func doJavaScript(_ id: TabID, script: String) async throws -> JavaScriptResult {
        try await perform(changes: true) {
            let found = try await locate(id)
            let reply: EventValue
            do {
                reply = try await session.send(
                    SafariTerms.Commands.doJavaScript.event(
                        direct: .text(script), [("in", .specifier(found.tab))]))
            } catch let failure as EventFailure where failure.number != EventFailure.timedOut {
                let state = availability()
                if state.blocksCalls { throw ToolError.notAvailable(state) }
                let detail = failure.message.map { ": \(ToolStandard.echo($0))" } ?? ""
                throw ToolError.javascriptRefused("error \(failure.number)\(detail)")
            }
            return JavaScriptResult(id: id, result: try Self.render(reply))
        }
    }

    public func searchTheWeb(query: String, in tab: TabID?) async throws {
        try await perform(changes: true) {
            var fields: [(String, EventValue)] = [("for", .text(query))]
            if let tab { fields.append(("in", .specifier(try await locate(tab).tab))) }
            try await session.send(SafariTerms.Commands.searchTheWeb.event(fields))
        }
    }

    public func emailContents(of tab: TabID) async throws {
        try await perform(changes: true) {
            let found = try await locate(tab)
            do {
                try await session.send(
                    SafariTerms.Commands.emailContents.event([("of", .specifier(found.tab))]))
            } catch let failure as EventFailure {
                let state = availability()
                if state.blocksCalls { throw ToolError.notAvailable(state) }
                let answered = failure.number == EventFailure.timedOut ? nil : failure.number
                throw ToolError.mailMayHaveBeenSent(number: answered, detail: failure.message)
            }
        }
    }

    public func showBookmarks() async throws {
        try await perform(changes: true) {
            _ = try await session.send(SafariTerms.Commands.showBookmarks.event())
        }
    }

    public func addReadingListItem(url: String, title: String?, previewText: String?) async throws {
        try await perform(changes: true) {
            var fields: [(String, EventValue)] = []
            if let previewText { fields.append(("and preview text", .text(previewText))) }
            if let title { fields.append(("with title", .text(title))) }
            try await session.send(SafariTerms.Commands.addReadingListItem.event(direct: .text(url), fields))
        }
    }

    public func printDocument(windowID: Int, settings: PrintSettings, printDialog: Bool) async throws {
        try await perform(changes: true) {
            try await requireWindow(windowID)
            var fields: [(String, EventValue)] = []
            let properties = Self.printRecord(settings)
            if !properties.isEmpty { fields.append(("with properties", .record(properties))) }
            fields.append(("print dialog", .boolean(printDialog)))
            try await session.send(
                SafariTerms.Commands.print.event(
                    direct: .specifier(SafariTerms.windowDocument(windowID)), fields))
        }
    }

    static func printRecord(_ settings: PrintSettings) -> [RecordField] {
        typealias Properties = SafariTerms.Properties
        var fields: [RecordField] = []
        if let copies = settings.copies { fields.append(RecordField(Properties.printCopies.code, .integer(copies))) }
        if let collating = settings.collating {
            fields.append(RecordField(Properties.printCollating.code, .boolean(collating)))
        }
        if let startingPage = settings.startingPage {
            fields.append(RecordField(Properties.printStartingPage.code, .integer(startingPage)))
        }
        if let endingPage = settings.endingPage {
            fields.append(RecordField(Properties.printEndingPage.code, .integer(endingPage)))
        }
        if let pagesAcross = settings.pagesAcross {
            fields.append(RecordField(Properties.printPagesAcross.code, .integer(pagesAcross)))
        }
        if let pagesDown = settings.pagesDown {
            fields.append(RecordField(Properties.printPagesDown.code, .integer(pagesDown)))
        }
        if let time = settings.requestedPrintTime {
            fields.append(RecordField(Properties.printTime.code, .date(time)))
        }
        if let errorHandling = settings.errorHandling {
            fields.append(
                RecordField(
                    Properties.printErrorHandling.code,
                    .enumerated(SafariTerms.printingErrorHandling.code(named: errorHandling.rawValue))))
        }
        if let faxNumber = settings.faxNumber {
            fields.append(RecordField(Properties.printFaxNumber.code, .text(faxNumber)))
        }
        if let targetPrinter = settings.targetPrinter {
            fields.append(RecordField(Properties.printTargetPrinter.code, .text(targetPrinter)))
        }
        return fields
    }
}
