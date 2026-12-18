import Foundation
import Testing

@testable import SafariMCPCore

@Suite("Bounds")
struct BoundsTests {

    private static func call(_ name: String, _ arguments: [String: Value] = [:], store: FakeSafariStore = FakeSafariStore())
        async -> SafariToolsTests.Called
    { await SafariToolsTests.call(name, arguments, store: store) }

    private static func crowded(tabs: Int, width: Int) -> FakeSafariStore {
        let wide = String(repeating: "w", count: width)
        let windows = (1...3).map { window in
            WindowRecord(
                id: window, name: wide, index: window, bounds: Fixtures.bounds, currentTabIndex: 1,
                tabs: (1...tabs).map { index in
                    let url = "https://example.com/\(window)/\(index)/\(wide)"
                    return Fixtures.tab(windowID: window, index: index, name: "tab-\(window)-\(index)-\(wide)", url: url, visible: index == 1)
                })
        }
        return FakeSafariStore(windows: windows)
    }

    @Test("The descriptions and the instructions fit the standard")
    func textsFit() {
        #expect(ToolStandard.overlongTexts(instructions: SafariMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
    }

    @Test("A limit outside its range is moved and announced, one past each end")
    func limitsAreMoved() async {
        let low = await Self.call(ToolCatalog.tabsListName, ["limit": .int(0)])
        #expect(low.text.hasPrefix(Notice.adjusted(argument: "limit", asked: 0, range: ToolCatalog.tabLimitRange, used: 1)))
        let high = await Self.call(ToolCatalog.windowsListName, ["limit": .int(ToolCatalog.windowLimitRange.upperBound + 1)])
        #expect(high.text.hasPrefix(Notice.adjusted(
            argument: "limit", asked: ToolCatalog.windowLimitRange.upperBound + 1, range: ToolCatalog.windowLimitRange,
            used: ToolCatalog.windowLimitRange.upperBound)))
    }

    @Test("Pages chain: the offset in the notice returns the next rows")
    func pagesChain() async throws {
        let store = Self.crowded(tabs: 6, width: 5)
        let first = await Self.call(ToolCatalog.tabsListName, ["limit": .int(10)], store: store)
        #expect(first.text.hasPrefix("Showing 1–10 of 18 tabs. Pass offset=10 for the next page."))
        let second = await Self.call(ToolCatalog.tabsListName, ["limit": .int(10), "offset": .int(10)], store: store)
        #expect(second.text.hasPrefix("Showing 11–18 of 18 tabs. That is all."))
        let past = await Self.call(ToolCatalog.tabsListName, ["offset": .int(100)], store: store)
        #expect(past.text.contains("past the end"))
    }

    @Test("A full page of very wide tabs fits one result, with its fields clipped and announced")
    func wideTabsFit() async {
        let store = Self.crowded(tabs: 20, width: 2_000)
        let result = await Self.call(ToolCatalog.tabsListName, ["limit": .int(ToolCatalog.tabLimitRange.upperBound)], store: store)
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
        #expect(result.text.contains(Notice.clipped(field: "URL", width: ToolCatalog.urlWidth, tool: ToolCatalog.tabTextName)))
        #expect(result.text.contains(Notice.clipped(field: "name", width: ToolCatalog.titleWidth, tool: ToolCatalog.tabTextName)))
        let windows = await Self.call(ToolCatalog.windowsListName, ["limit": .int(ToolCatalog.windowLimitRange.upperBound)], store: store)
        #expect(windows.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("A long page is read in windows that chain, and the last one says that is all")
    func textWindows() async throws {
        let id = Fixtures.dashboardID.text
        let whole = Fixtures.pageText[Fixtures.dashboardURL]!
        let first = await Self.call(ToolCatalog.tabTextName, ["tab": .string(id), "max_characters": .int(4_000)])
        #expect(first.text.hasPrefix("Characters 1–4000 of \(whole.count). Pass character_offset=4000 for the rest."))
        let last = await Self.call(
            ToolCatalog.tabTextName, ["tab": .string(id), "character_offset": .int(whole.count - 10)])
        #expect(last.text.contains("That is all."))
        let moved = await Self.call(ToolCatalog.tabTextName, ["tab": .string(id), "max_characters": .int(ToolCatalog.maxCharactersRange.upperBound + 1)])
        #expect(moved.text.hasPrefix(Notice.adjusted(
            argument: "max_characters", asked: ToolCatalog.maxCharactersRange.upperBound + 1,
            range: ToolCatalog.maxCharactersRange, used: ToolCatalog.maxCharactersRange.upperBound)))
    }

    @Test("A text of wide characters is cut to fit the longest result")
    func wideCharacters() async {
        let store = FakeSafariStore()
        store.pageText[Fixtures.articleURL] = String(repeating: "😀", count: 40_000)
        let result = await Self.call(
            ToolCatalog.tabTextName,
            ["tab": .string(Fixtures.articleID.text), "max_characters": .int(ToolCatalog.maxCharactersRange.upperBound)],
            store: store)
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("A script's result is cut with the sentence for what cannot be read again")
    func scriptResultIsCut() async {
        let store = FakeSafariStore()
        store.scriptResults["big"] = String(repeating: "r", count: 300)
        let result = await Self.call(
            ToolCatalog.doJavaScriptName,
            [
                "tab": .string(Fixtures.articleID.text), "expected_name": .string(Fixtures.articleName),
                "script": .string("big"), "confirm": .bool(true), "max_characters": .int(100),
            ],
            store: store)
        #expect(result.text.hasPrefix(Notice.cutForGood(limit: 100, total: 300)))
    }

    @Test("A closed tab's receipt is cut with the sentence for what cannot be read again")
    func closedReceiptIsCut() async {
        let name = String(repeating: "t", count: ToolCatalog.titleWidth + 250)
        let url = Fixtures.articleURL
        let store = FakeSafariStore(windows: [
            WindowRecord(
                id: 5, name: "Invented", index: 1, bounds: Fixtures.bounds, currentTabIndex: 1,
                tabs: [Fixtures.tab(windowID: 5, index: 1, name: name, url: url, visible: true)])
        ])
        let id = TabID(windowID: 5, index: 1, url: url).text
        let result = await Self.call(
            ToolCatalog.tabCloseName,
            ["tab": .string(id), "expected_name": .string(name), "confirm": .bool(true)], store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix(Notice.cutForGood(limit: ToolCatalog.titleWidth, total: name.count)))
    }

    @Test("A command's receipt cuts a long echoed URL")
    func receiptEchoIsCut() async {
        let url = "https://example.com/" + String(repeating: "u", count: ToolCatalog.urlWidth)
        let result = await Self.call(ToolCatalog.readingListAddName, ["URL": .string(url)])
        #expect(result.text.hasPrefix("URL is shown cut to \(ToolCatalog.urlWidth) characters in this receipt; Safari received it whole."))
    }

    @Test("Every error stays within the longest error")
    func errorsFit() {
        let errors: [ToolError] = [
            .storeFailure(String(repeating: "e", count: 50_000)), .javascriptRefused(String(repeating: "e", count: 50_000)),
            .badIdentifier(String(repeating: "x", count: 50_000)), .tabChanged(id: "a", url: String(repeating: "u", count: 50_000)),
            .nameMismatch(kind: "tab", expected: String(repeating: "x", count: 50_000), present: String(repeating: "p", count: 50_000)),
            .unknownArgument(name: String(repeating: "n", count: 5_000), others: 3, allowed: ["a"]),
            .readFailed(property: String(repeating: "p", count: 50_000), number: -1708, detail: String(repeating: "d", count: 50_000)),
            .mailMayHaveBeenSent(number: -1708, detail: String(repeating: "d", count: 50_000)),
            .mailMayHaveBeenSent(number: nil, detail: nil), .didNotSettle(action: "A new tab was requested.", seconds: 3),
            .eventTimedOut(seconds: 50, changes: true), .timedOut(seconds: 60, changes: false),
        ]
        for error in errors { #expect(error.message.utf16.count <= ToolStandard.longestError) }
    }

    @Test("Window pages chain, a window with no tab is listed with none, and an offset past its range is moved")
    func windowPages() async throws {
        let store = Self.crowded(tabs: 1, width: 5)
        store.windowList.append(
            WindowRecord(id: 9, name: "Downloads", index: 4, bounds: Fixtures.bounds, currentTabIndex: 0, tabs: []))
        let first = await Self.call(ToolCatalog.windowsListName, ["limit": .int(2)], store: store)
        #expect(first.text.hasPrefix("Showing 1–2 of 4 windows. Pass offset=2 for the next page."))
        let second = await Self.call(ToolCatalog.windowsListName, ["limit": .int(2), "offset": .int(2)], store: store)
        #expect(second.text.hasPrefix("Showing 3–4 of 4 windows. That is all."))
        #expect(second.text.contains("\"tabCount\":0") && second.text.contains("\"currentTab\":null"))
        let past = await Self.call(
            ToolCatalog.tabTextName, ["tab": .string(Fixtures.articleID.text), "character_offset": .int(ToolCatalog.characterOffsetRange.upperBound + 1)])
        #expect(past.text.hasPrefix(Notice.adjusted(
            argument: "character_offset", asked: ToolCatalog.characterOffsetRange.upperBound + 1,
            range: ToolCatalog.characterOffsetRange, used: ToolCatalog.characterOffsetRange.upperBound)))
    }

    @Test("Each quantity is used at its edge and moved one past it, and the result says which")
    func quantityEdges() async {
        let tabs = ToolCatalog.tabLimitRange
        let atTop = await Self.call(ToolCatalog.tabsListName, ["limit": .int(tabs.upperBound)])
        #expect(!atTop.text.contains("is outside"))
        let overTabs = await Self.call(ToolCatalog.tabsListName, ["limit": .int(tabs.upperBound + 1)])
        #expect(overTabs.text.hasPrefix(Notice.adjusted(
            argument: "limit", asked: tabs.upperBound + 1, range: tabs, used: tabs.upperBound)))

        let windows = ToolCatalog.windowLimitRange
        let underWindows = await Self.call(ToolCatalog.windowsListName, ["limit": .int(windows.lowerBound - 1)])
        #expect(underWindows.text.hasPrefix(Notice.adjusted(
            argument: "limit", asked: windows.lowerBound - 1, range: windows, used: windows.lowerBound)))

        let offsets = ToolCatalog.offsetRange
        for tool in [ToolCatalog.tabsListName, ToolCatalog.windowsListName] {
            let past = await Self.call(tool, ["offset": .int(offsets.upperBound + 1)])
            #expect(past.text.hasPrefix(Notice.adjusted(
                argument: "offset", asked: offsets.upperBound + 1, range: offsets, used: offsets.upperBound)), "\(tool)")
        }

        let pages = ToolCatalog.printNumberRange
        let copies = await Self.call(
            ToolCatalog.printDocumentName, ["window": .int(101), "expected_name": "Tide tables", "copies": .int(pages.upperBound + 1)])
        #expect(copies.text.hasPrefix(Notice.adjusted(
            argument: "copies", asked: pages.upperBound + 1, range: pages, used: pages.upperBound)))

        let store = FakeSafariStore()
        let characters = ToolCatalog.maxCharactersRange
        let script = await Self.call(
            ToolCatalog.doJavaScriptName,
            [
                "tab": .string(Fixtures.articleID.text), "expected_name": .string(Fixtures.articleName),
                "script": .string("1"), "confirm": .bool(true),
                "max_characters": .int(characters.upperBound + 1),
            ], store: store)
        #expect(script.text.hasPrefix(Notice.adjusted(
            argument: "max_characters", asked: characters.upperBound + 1, range: characters,
            used: characters.upperBound)))
        #expect(script.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("A page source is read in windows that chain, like the text")
    func sourceWindows() async {
        let store = FakeSafariStore()
        let whole = String(repeating: "<p>invented</p>\n", count: 1_000)
        store.pageSource[Fixtures.articleURL] = whole
        var offset = 0
        while offset < whole.count {
            let result = await Self.call(
                ToolCatalog.tabSourceName,
                ["tab": .string(Fixtures.articleID.text), "character_offset": .int(offset), "max_characters": .int(6_000)],
                store: store)
            let last = min(offset + 6_000, whole.count)
            let next = last < whole.count ? "Pass character_offset=\(last) for the rest." : "That is all."
            #expect(result.text.contains("Characters \(offset + 1)–\(last) of \(whole.count). \(next)"))
            offset = last
        }
        #expect(offset == whole.count)
    }

    @Test("A window filter with an id that does not exist is refused")
    func unknownWindowFilter() async {
        let result = await Self.call(ToolCatalog.tabsListName, ["window": .int(999)])
        #expect(result.isError && result.text.contains("no browser window with id 999"))
    }

    @Test("A very long name and URL in a tab read are cut and announced")
    func contentHeaderIsCut() async {
        let store = FakeSafariStore()
        let url = "https://example.com/" + String(repeating: "u", count: 5_000)
        let name = String(repeating: "n", count: 3_000)
        store.windowList = [
            WindowRecord(
                id: 1, name: "w", index: 1, bounds: Fixtures.bounds, currentTabIndex: 1,
                tabs: [Fixtures.tab(windowID: 1, index: 1, name: name, url: url, visible: true)])
        ]
        store.pageText[url] = "body"
        let result = await Self.call(ToolCatalog.tabTextName, ["tab": .string(TabID(windowID: 1, index: 1, url: url).text)], store: store)
        #expect(result.text.contains(Notice.cutForGood(limit: ToolCatalog.contentNameWidth, total: name.count)))
        #expect(result.text.contains(Notice.cutForGood(limit: ToolCatalog.contentURLWidth, total: url.count)))
    }

    @Test("A print quantity outside its range is moved and announced")
    func printQuantities() async {
        let result = await Self.call(ToolCatalog.printDocumentName, ["window": .int(101), "expected_name": "Tide tables", "copies": .int(0)])
        #expect(!result.isError)
        #expect(result.text.hasPrefix(Notice.adjusted(argument: "copies", asked: 0, range: ToolCatalog.printNumberRange, used: 1)))
    }
}
