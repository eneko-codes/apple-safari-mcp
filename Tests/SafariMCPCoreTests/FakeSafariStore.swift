import Foundation
import Synchronization

@testable import SafariMCPCore

final class Gate: Sendable {
    private struct State {
        var isOpen = true
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    func close() { state.withLock { $0.isOpen = false } }

    func release() {
        let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isOpen = true
            defer { state.waiting = [] }
            return state.waiting
        }
        for continuation in waiting { continuation.resume() }
    }

    func pass() async {
        await withCheckedContinuation { continuation in
            let passes = state.withLock { state -> Bool in
                if state.isOpen { return true }
                state.waiting.append(continuation)
                return false
            }
            if passes { continuation.resume() }
        }
    }
}

final class FakeSafariStore: SafariStore, @unchecked Sendable {
    var state: SafariAvailability
    var windowList: [WindowRecord]
    var pageText: [String: String] = Fixtures.pageText
    var pageSource: [String: String] = Fixtures.pageSource
    let gate = Gate()
    var scriptResults: [String: String] = [:]
    var javascriptFailure: ToolError?

    private(set) var createdTabs: [(windowID: Int?, url: String?)] = []
    private(set) var createdDocuments: [String?] = []
    private(set) var navigations: [(id: TabID, url: String)] = []
    private(set) var closedTabs: [TabID] = []
    private(set) var windowUpdates: [(id: Int, changes: WindowChanges)] = []
    private(set) var closedWindows: [Int] = []
    private(set) var scriptsRun: [(id: TabID, script: String)] = []
    private(set) var searches: [(query: String, tab: TabID?)] = []
    private(set) var emailed: [TabID] = []
    private(set) var bookmarksShown = 0
    private(set) var readingListItems: [(url: String, title: String?, previewText: String?)] = []
    private(set) var printed: [(windowID: Int, settings: PrintSettings, printDialog: Bool)] = []
    private(set) var applicationReads = 0

    init(state: SafariAvailability = .ready, windows: [WindowRecord] = Fixtures.windows) {
        self.state = state
        self.windowList = windows
    }

    var anythingSent: Bool {
        !createdTabs.isEmpty || !createdDocuments.isEmpty || !navigations.isEmpty
            || !closedTabs.isEmpty || !windowUpdates.isEmpty || !closedWindows.isEmpty
            || !scriptsRun.isEmpty || !searches.isEmpty || !emailed.isEmpty || bookmarksShown > 0
            || !readingListItems.isEmpty || !printed.isEmpty
    }

    func availability() -> SafariAvailability { state }

    func application() async throws -> ApplicationRecord {
        applicationReads += 1
        return ApplicationRecord(name: "Safari", version: "27.0", frontmost: true)
    }

    func windows() async throws -> [WindowRecord] {
        await gate.pass()
        return windowList
    }

    func window(_ windowID: Int) async throws -> WindowRecord {
        await gate.pass()
        return try liveWindow(windowID)
    }

    private func liveTab(_ id: TabID) throws -> TabSummary {
        guard let window = windowList.first(where: { $0.id == id.windowID }),
            let tab = window.tabs.first(where: { $0.id.index == id.index })
        else { throw ToolError.tabGone(id: id.text) }
        return tab
    }

    private func matchingTab(_ id: TabID) throws -> TabSummary {
        let tab = try liveTab(id)
        guard id.matches(url: tab.url) else { throw ToolError.tabChanged(id: id.text, url: tab.url) }
        return tab
    }

    private func liveWindow(_ id: Int) throws -> WindowRecord {
        guard let window = windowList.first(where: { $0.id == id }) else {
            throw ToolError.windowGone(id: id)
        }
        return window
    }

    func tabSummary(_ id: TabID) async throws -> TabSummary {
        await gate.pass()
        return try liveTab(id)
    }

    func tabContent(_ id: TabID, kind: TabContentKind) async throws -> TabContent {
        let tab = try matchingTab(id)
        let whole = (kind == .text ? pageText[tab.url] : pageSource[tab.url]) ?? ""
        return TabContent(name: tab.name, url: tab.url, kind: kind, content: whole)
    }

    func createTab(windowID: Int?, url: String?) async throws -> TabSummary {
        createdTabs.append((windowID, url))
        let window = try liveWindow(windowID ?? windowList.first?.id ?? 0)
        let address = url ?? ""
        return TabSummary(
            id: TabID(windowID: window.id, index: window.tabs.count + 1, url: address), name: "",
            url: address, visible: false)
    }

    func createDocument(url: String?) async throws -> WindowRecord {
        createdDocuments.append(url)
        let address = url ?? ""
        return WindowRecord(
            id: 900, name: "", index: 1, bounds: Fixtures.bounds, currentTabIndex: 1,
            tabs: [
                TabSummary(
                    id: TabID(windowID: 900, index: 1, url: address), name: "", url: address,
                    visible: true)
            ])
    }

    func updateTab(_ id: TabID, url: String) async throws -> TabSummary {
        let tab = try matchingTab(id)
        navigations.append((id, url))
        return TabSummary(
            id: TabID(windowID: id.windowID, index: id.index, url: url), name: tab.name, url: url,
            visible: tab.visible)
    }

    func closeTab(_ id: TabID) async throws -> TabSummary {
        await gate.pass()
        let tab = try matchingTab(id)
        closedTabs.append(id)
        windowList = windowList.map { window in
            guard window.id == id.windowID else { return window }
            return WindowRecord(
                id: window.id, name: window.name, index: window.index, bounds: window.bounds,
                currentTabIndex: window.currentTabIndex,
                tabs: window.tabs.filter { $0.id.index != id.index })
        }
        return tab
    }

    func updateWindow(_ windowID: Int, changes: WindowChanges) async throws -> WindowRecord {
        let window = try liveWindow(windowID)
        windowUpdates.append((windowID, changes))
        return WindowRecord(
            id: window.id, name: window.name, index: changes.index ?? window.index,
            bounds: changes.bounds ?? window.bounds, miniaturized: changes.miniaturized ?? window.miniaturized,
            visible: changes.visible ?? window.visible, zoomed: changes.zoomed ?? window.zoomed,
            currentTabIndex: changes.currentTab?.index ?? window.currentTabIndex, tabs: window.tabs)
    }

    func closeWindow(_ windowID: Int) async throws -> WindowRecord {
        let window = try liveWindow(windowID)
        closedWindows.append(windowID)
        windowList.removeAll { $0.id == windowID }
        return window
    }

    func doJavaScript(_ id: TabID, script: String) async throws -> JavaScriptResult {
        _ = try matchingTab(id)
        if let javascriptFailure { throw javascriptFailure }
        scriptsRun.append((id, script))
        return JavaScriptResult(id: id, result: scriptResults[script] ?? "(no value)")
    }

    func searchTheWeb(query: String, in tab: TabID?) async throws {
        if let tab { _ = try matchingTab(tab) }
        searches.append((query, tab))
    }

    func emailContents(of tab: TabID) async throws {
        _ = try matchingTab(tab)
        emailed.append(tab)
    }

    func showBookmarks() async throws { bookmarksShown += 1 }

    func addReadingListItem(url: String, title: String?, previewText: String?) async throws {
        readingListItems.append((url, title, previewText))
    }

    func printDocument(windowID: Int, settings: PrintSettings, printDialog: Bool) async throws {
        _ = try liveWindow(windowID)
        printed.append((windowID, settings, printDialog))
    }
}

enum Fixtures {
    static let timeZone = TimeZone(identifier: "America/New_York")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static let bounds = WindowBounds(left: 10, top: 20, right: 810, bottom: 620)

    static let articleURL = "https://example.com/articles/tide-tables"
    static let dashboardURL = "https://dashboard.example.invalid/reports/2026"
    static let searchURL = "https://example.com/search?q=swift+scripting+bridge"
    static let manualURL = "https://docs.example.invalid/manual"

    static func tab(windowID: Int, index: Int, name: String, url: String, visible: Bool = false)
        -> TabSummary
    {
        TabSummary(
            id: TabID(windowID: windowID, index: index, url: url), name: name, url: url,
            visible: visible)
    }

    static let windows: [WindowRecord] = [
        WindowRecord(
            id: 101, name: "Tide tables", index: 1, bounds: bounds, currentTabIndex: 1,
            tabs: [
                tab(windowID: 101, index: 1, name: "Tide tables for August", url: articleURL, visible: true),
                tab(windowID: 101, index: 2, name: "Quarterly reports", url: dashboardURL),
                tab(windowID: 101, index: 3, name: "swift scripting bridge", url: searchURL),
            ]),
        WindowRecord(
            id: 102, name: "Manual", index: 2, bounds: bounds, currentTabIndex: 1,
            tabs: [tab(windowID: 102, index: 1, name: "The manual", url: manualURL, visible: true)]),
    ]

    static let pageText: [String: String] = [
        articleURL: "High water at 04:12 and 16:38. Low water at 10:25 and 22:51.",
        dashboardURL: String(repeating: "Signed-in dashboard row. ", count: 400),
        searchURL: "Results for swift scripting bridge.",
        manualURL: "Chapter one. The manual begins here.",
    ]

    static let pageSource: [String: String] = [
        articleURL: "<html><head><title>Tide tables for August</title></head><body>…</body></html>",
        manualURL: "<html><body><h1>The manual</h1></body></html>",
    ]

    static let staleTab = TabID(windowID: 101, index: 1, url: "https://elsewhere.example.invalid/page")
    static let articleName = "Tide tables for August"
    static let dashboardName = "Quarterly reports"
    static let articleID = TabID(windowID: 101, index: 1, url: articleURL)
    static let dashboardID = TabID(windowID: 101, index: 2, url: dashboardURL)
}
