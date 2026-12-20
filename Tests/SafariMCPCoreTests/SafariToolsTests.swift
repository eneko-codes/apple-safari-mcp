import Foundation
import Testing

@testable import SafariMCPCore

@Suite("Tool dispatch")
struct SafariToolsTests {

    typealias Called = (text: String, isError: Bool, failure: String?, objects: [TouchedObject])

    static func call(
        _ name: String, _ arguments: [String: Value] = [:], store: FakeSafariStore = FakeSafariStore(),
        deadline: Duration = ToolCatalog.callDeadline
    ) async -> Called {
        let tools = SafariTools(store: store, calendar: Fixtures.calendar, deadline: deadline)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else { return ("(no text content)", true, result.failure, result.objects) }
        return (text, result.isError, result.failure, result.objects)
    }

    private static func json(_ text: String) throws -> Any {
        let body = text.components(separatedBy: "\n\n").last ?? text
        return try JSONSerialization.jsonObject(with: Data(body.utf8))
    }

    private var articleTab: String { Fixtures.articleID.text }
    private var articleName: String { Fixtures.articleName }
    private var stale: String { Fixtures.staleTab.text }

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let tools = ToolCatalog.all()
        #expect(tools.map(\.name).count == Set(tools.map(\.name)).count)
        for tool in tools {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    @Test("No tool reads bookmarks or history, and no hidden command is exposed")
    func removedAndHiddenSurface() {
        let names = ToolCatalog.all().map(\.name)
        for removed in ["safari_list_bookmarks", "safari_search_history", "safari_open_url"] {
            #expect(!names.contains(removed))
        }
        let text = (names + ToolCatalog.all().compactMap(\.description)).joined(separator: " ")
        for hidden in ["sync all plist", "dispatch message", "privacy report", "credit card", "extensions preferences"] {
            #expect(!text.contains(hidden))
        }
    }

    @Test("No property declares a union type")
    func noUnionTypesInSchemas() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else { continue }
            for (property, definition) in properties {
                guard case .object(let fields) = definition else { continue }
                if case .array = fields["type"], fields["type"] != .array([.string("array")]) {
                    Issue.record("\(tool.name).\(property) declares a union type")
                }
            }
        }
    }

    @Test("Reads are marked read only, and each kind of effect has its own tool")
    func annotationsAreHonest() {
        let reads = [
            ToolCatalog.statusName, ToolCatalog.windowsListName, ToolCatalog.tabsListName,
            ToolCatalog.tabTextName, ToolCatalog.tabSourceName,
        ]
        let destructive = [
            ToolCatalog.windowCloseName, ToolCatalog.tabUpdateName, ToolCatalog.tabCloseName,
            ToolCatalog.doJavaScriptName, ToolCatalog.searchTheWebName, ToolCatalog.sendTabContentsName,
            ToolCatalog.printDocumentName,
        ]
        for tool in ToolCatalog.all() {
            #expect((tool.annotations.readOnlyHint == true) == reads.contains(tool.name), "\(tool.name)")
            #expect((tool.annotations.destructiveHint == true) == destructive.contains(tool.name), "\(tool.name)")
        }
    }

    @Test("A tool refuses an argument its schema does not list")
    func unknownArgumentIsRefused() async {
        let result = await Self.call(ToolCatalog.tabsListName, ["offest": .int(3)])
        #expect(result.isError)
        #expect(result.text.contains("'offest' is not an argument of this tool"))
        #expect(result.failure == "ToolError.unknownArgument")
    }

    @Test("An unknown tool is refused by name")
    func unknownTool() async {
        let result = await Self.call("safari_format_disk")
        #expect(result.isError && result.text.contains("safari_format_disk"))
    }

    @Test("A tool refuses when Safari is not running, and sends nothing")
    func refusesWhenSafariIsNotRunning() async {
        let store = FakeSafariStore(state: .notRunning)
        let result = await Self.call(ToolCatalog.tabCreateName, ["URL": .string("https://example.com")], store: store)
        #expect(result.isError)
        #expect(result.text.contains("Safari is not running"))
        #expect(!store.anythingSent)
    }

    @Test("A tab or window made with an address says the page may still be loading and how to check it")
    func loadingNotice() async {
        let address = "https://example.com/next"
        let notice = Notice.loading(requested: address)
        let tab = await Self.call(ToolCatalog.tabCreateName, ["URL": .string(address)])
        #expect(!tab.isError && tab.text.hasPrefix(notice) && notice.contains("safari_list_tabs"))
        let window = await Self.call(ToolCatalog.documentCreateName, ["URL": .string(address)])
        #expect(!window.isError && window.text.hasPrefix(notice))
        let empty = await Self.call(ToolCatalog.tabCreateName, [:])
        #expect(!empty.isError && !empty.text.contains("may still be loading"))
        let navigated = await Self.call(
            ToolCatalog.tabUpdateName,
            ["tab": .string(articleTab), "expected_name": .string(articleName), "URL": .string(address)])
        #expect(!navigated.isError && navigated.text.contains(notice))
    }

    @Test("A script that returned no value says why that can be, and how to return one")
    func noScriptValue() async {
        let store = FakeSafariStore()
        let ran = await Self.call(
            ToolCatalog.doJavaScriptName,
            [
                "tab": .string(articleTab), "expected_name": .string(articleName), "script": .string("return 1"),
                "confirm": .bool(true),
            ], store: store)
        #expect(!ran.isError && ran.text.hasPrefix(Notice.noScriptValue))
        #expect(Notice.noScriptValue.contains("return"))
    }

    @Test("Status reads the application when Safari is ready and only reports otherwise")
    func status() async throws {
        let ready = FakeSafariStore()
        let result = await Self.call(ToolCatalog.statusName, store: ready)
        #expect(!result.isError)
        let object = try #require(Self.json(result.text) as? [String: Any])
        #expect(object["availability"] as? String == "ready")
        #expect((object["application"] as? [String: Any])?["version"] as? String == "27.0")

        let closed = FakeSafariStore(state: .notRunning)
        let report = await Self.call(ToolCatalog.statusName, store: closed)
        #expect(report.text.contains("Safari is not running"))
        #expect(closed.applicationReads == 0)
    }

    @Test("Windows are listed frontmost first with the dictionary's properties")
    func windowsList() async throws {
        let result = await Self.call(ToolCatalog.windowsListName)
        let rows = try #require(Self.json(result.text) as? [[String: Any]])
        #expect(rows.map { $0["id"] as? Int } == [101, 102])
        #expect(rows[0]["bounds"] as? [Int] == [10, 20, 810, 620])
        #expect(rows[0]["tabCount"] as? Int == 3)
        #expect((rows[0]["currentTab"] as? [String: Any])?["tab"] as? String == Fixtures.articleID.text)
    }

    @Test("Tabs list with their window, index, name, URL and visibility, and filter by window")
    func tabsList() async throws {
        let all = try #require(Self.json(await Self.call(ToolCatalog.tabsListName).text) as? [[String: Any]])
        #expect(all.count == 4)
        #expect(all[0]["visible"] as? Bool == true)
        #expect(all[0]["URL"] as? String == Fixtures.articleURL)
        let one = try #require(
            Self.json(await Self.call(ToolCatalog.tabsListName, ["window": .int(102)]).text) as? [[String: Any]])
        #expect(one.count == 1)
    }

    @Test("Tab text and source are read, and a stale id is refused")
    func tabContent() async throws {
        let text = await Self.call(ToolCatalog.tabTextName, ["tab": .string(articleTab)])
        let object = try #require(Self.json(text.text) as? [String: Any])
        #expect((object["text"] as? String)?.hasPrefix("High water") == true)
        let source = await Self.call(ToolCatalog.tabSourceName, ["tab": .string(articleTab)])
        #expect(source.text.contains("<html>"))

        let refused = await Self.call(ToolCatalog.tabTextName, ["tab": .string(stale)])
        #expect(refused.isError)
        #expect(refused.text.contains("no longer points at the page it was made for"))
    }

    @Test("A tab id that was not made by this server is refused")
    func badTabID() async {
        let result = await Self.call(ToolCatalog.tabTextName, ["tab": .string("1")])
        #expect(result.isError)
        #expect(result.text.contains("is not a tab id"))
    }

    @Test("Closing a tab or a window needs confirm=true before anything is read, and a stale tab is reported after it")
    func closingNeedsConfirmation() async {
        let store = FakeSafariStore()
        let tab = await Self.call(
            ToolCatalog.tabCloseName, ["tab": .string(articleTab), "expected_name": .string(articleName)], store: store)
        #expect(tab.isError && tab.text.contains("confirm=true"))
        let window = await Self.call(
            ToolCatalog.windowCloseName, ["window": .int(102), "expected_name": "Manual"], store: store)
        #expect(window.isError && window.text.contains("confirm=true"))
        #expect(store.closedTabs.isEmpty && store.closedWindows.isEmpty)

        let refused = await Self.call(
            ToolCatalog.tabCloseName,
            ["tab": .string(stale), "expected_name": .string(articleName), "confirm": true], store: store)
        #expect(refused.text.contains("no longer points at the page"))
        #expect(refused.failure == "ToolError.tabChanged" && store.closedTabs.isEmpty)

        let closedTab = await Self.call(
            ToolCatalog.tabCloseName,
            ["tab": .string(articleTab), "expected_name": .string(articleName), "confirm": .bool(true)], store: store)
        #expect(!closedTab.isError && store.closedTabs == [Fixtures.articleID])
        #expect(closedTab.text.contains("Closed the tab 'Tide tables for August' (example.com)"))
        #expect(closedTab.objects == [TouchedObject(name: articleName, identifier: articleTab)])
        let closedWindow = await Self.call(
            ToolCatalog.windowCloseName,
            ["window": .int(102), "expected_name": "manual ", "confirm": .bool(true)], store: store)
        #expect(!closedWindow.isError && store.closedWindows == [102])
        #expect(closedWindow.text.contains("Closed the window 'Manual' (id 102) with its 1 tab"))
        #expect(closedWindow.objects == [TouchedObject(name: "Manual", identifier: "102")])
    }

    @Test("A script and an email need confirm=true, and name the tab they acted in")
    func scriptAndEmailNeedConfirmation() async {
        let store = FakeSafariStore()
        let name: Value = .string(articleName)
        let script = await Self.call(
            ToolCatalog.doJavaScriptName,
            ["tab": .string(articleTab), "expected_name": name, "script": .string("1+1")], store: store)
        #expect(script.isError && script.text.contains("confirm=true"))
        let email = await Self.call(
            ToolCatalog.sendTabContentsName, ["tab": .string(articleTab), "expected_name": name], store: store)
        #expect(email.isError && email.text.contains("confirm=true"))
        #expect(store.scriptsRun.isEmpty && store.emailed.isEmpty)

        store.scriptResults["1+1"] = "2"
        let ran = await Self.call(
            ToolCatalog.doJavaScriptName,
            ["tab": .string(articleTab), "expected_name": name, "script": .string("1+1"), "confirm": .bool(true)],
            store: store)
        #expect(!ran.isError && ran.text.contains("\"result\":\"2\""))
        #expect(ran.text.contains("Ran a script in the tab 'Tide tables for August' (example.com)"))
        #expect(ran.text.contains("\"name\":\"Tide tables for August\"") && ran.text.contains("\"URL\":\"\(Fixtures.articleURL)\""))
        #expect(!ran.text.contains("1+1"))
        #expect(ran.objects == [TouchedObject(name: articleName, identifier: articleTab)])
        let sent = await Self.call(
            ToolCatalog.sendTabContentsName,
            ["tab": .string(articleTab), "expected_name": name, "confirm": .bool(true)], store: store)
        #expect(!sent.isError && store.emailed == [Fixtures.articleID])
        #expect(sent.text.contains("Tide tables for August"))
        #expect(sent.objects == [TouchedObject(name: articleName, identifier: articleTab)])
    }

    @Test("A script is read before anything runs: it is required, and a stale tab is refused")
    func scriptArguments() async {
        let store = FakeSafariStore()
        let name: Value = .string(articleName)
        let missing = await Self.call(
            ToolCatalog.doJavaScriptName,
            ["tab": .string(articleTab), "expected_name": name, "confirm": .bool(true)], store: store)
        #expect(missing.isError && missing.text.contains("script"))
        let blank = await Self.call(
            ToolCatalog.doJavaScriptName,
            ["tab": .string(articleTab), "expected_name": name, "script": .string("  "), "confirm": .bool(true)],
            store: store)
        #expect(blank.isError && blank.text.contains("it is empty"))
        let refused = await Self.call(
            ToolCatalog.doJavaScriptName,
            ["tab": .string(stale), "expected_name": name, "script": .string("1"), "confirm": .bool(true)],
            store: store)
        #expect(refused.isError && refused.text.contains("no longer points at the page it was made for"))
        #expect(store.scriptsRun.isEmpty)
    }

    @Test("An email of a stale tab is refused even with confirm=true, and nothing is sent")
    func staleEmail() async {
        let store = FakeSafariStore()
        let result = await Self.call(
            ToolCatalog.sendTabContentsName,
            ["tab": .string(stale), "expected_name": .string(articleName), "confirm": .bool(true)], store: store)
        #expect(result.isError && result.text.contains("no longer points at the page it was made for"))
        #expect(store.emailed.isEmpty)
    }

    @Test("The source of a tab is windowed like its text, and a stale id is refused for both")
    func staleTabContent() async {
        for name in [ToolCatalog.tabTextName, ToolCatalog.tabSourceName] {
            let refused = await Self.call(name, ["tab": .string(stale)])
            #expect(refused.isError && refused.text.contains("no longer points"), "\(name)")
        }
        let source = await Self.call(
            ToolCatalog.tabSourceName, ["tab": .string(articleTab), "max_characters": .int(10)])
        #expect(source.text.hasPrefix("Characters 1–10 of "))
        #expect(source.text.contains("Pass character_offset=10 for the rest."))
    }

    @Test("A window or a tab that is not there is reported, and nothing is made or printed")
    func unknownTargets() async {
        let store = FakeSafariStore()
        let tab = await Self.call(
            ToolCatalog.tabCreateName, ["window": .int(999), "URL": .string("https://example.com")], store: store)
        #expect(tab.isError)
        let printed = await Self.call(
            ToolCatalog.printDocumentName, ["window": .int(999), "expected_name": "Manual"], store: store)
        #expect(printed.isError)
        let closed = await Self.call(
            ToolCatalog.windowCloseName,
            ["window": .int(999), "expected_name": "Manual", "confirm": .bool(true)], store: store)
        #expect(closed.isError)
        let zero = await Self.call(
            ToolCatalog.windowCloseName,
            ["window": .int(0), "expected_name": "Manual", "confirm": .bool(true)], store: store)
        #expect(zero.isError && zero.text.contains("at least 1"))
        #expect(store.printed.isEmpty && store.closedWindows.isEmpty)
    }

    @Test("A web search needs a query, and a tab given with it needs its name and must still be on its host")
    func searchArguments() async {
        let store = FakeSafariStore()
        let missing = await Self.call(ToolCatalog.searchTheWebName, store: store)
        #expect(missing.isError && missing.text.contains("query"))
        let refused = await Self.call(
            ToolCatalog.searchTheWebName,
            ["query": .string("tides"), "tab": .string(stale), "expected_name": .string(articleName)], store: store)
        #expect(refused.isError)
        let unnamed = await Self.call(
            ToolCatalog.searchTheWebName, ["query": .string("tides"), "tab": .string(articleTab)], store: store)
        #expect(unnamed.isError && unnamed.text.contains("expected_name"))
        let stray = await Self.call(
            ToolCatalog.searchTheWebName, ["query": .string("tides"), "expected_name": .string(articleName)], store: store)
        #expect(stray.isError && stray.text.contains("no tab was given"))
        #expect(store.searches.isEmpty)
    }

    @Test("A script that Safari refuses names the setting do JavaScript needs and says the cause is not known")
    func scriptRefused() async {
        let store = FakeSafariStore()
        store.javascriptFailure = .javascriptRefused("Invented detail.")
        let result = await Self.call(
            ToolCatalog.doJavaScriptName,
            ["tab": .string(articleTab), "expected_name": .string(articleName), "script": .string("1"), "confirm": .bool(true)],
            store: store)
        #expect(result.isError && result.text.contains("Allow JavaScript from Apple Events"))
        #expect(result.text.contains("the cause was not identified"))
        #expect(result.failure == "ToolError.javascriptRefused")
    }

    private static let javascriptURLs = [
        "javascript:alert(1)", "JavaScript:alert(1)", "  javascript:alert(1)", "java\tscript:alert(1)",
        "\njavascript:alert(1)", "\u{1}javascript:alert(1)",
    ]

    private func refusedEverywhere(_ name: String, _ argument: String, extra: [String: Value] = [:]) async {
        for address in Self.javascriptURLs {
            let store = FakeSafariStore()
            var arguments = extra
            arguments[argument] = .string(address)
            let result = await Self.call(name, arguments, store: store)
            #expect(result.isError, "\(name) accepted \(address.debugDescription)")
            #expect(result.text.contains("javascript: URL"), "\(name) \(address.debugDescription)")
            #expect(!store.anythingSent, "\(name) sent \(address.debugDescription)")
        }
    }

    @Test("safari_create_tab refuses a javascript: URL")
    func createTabRefusesJavaScript() async { await refusedEverywhere(ToolCatalog.tabCreateName, "URL") }

    @Test("safari_create_document refuses a javascript: URL")
    func createDocumentRefusesJavaScript() async { await refusedEverywhere(ToolCatalog.documentCreateName, "URL") }

    @Test("safari_update_tab refuses a javascript: URL")
    func updateTabRefusesJavaScript() async {
        await refusedEverywhere(
            ToolCatalog.tabUpdateName, "URL",
            extra: ["tab": .string(articleTab), "expected_name": .string(articleName)])
    }

    @Test("safari_add_reading_list_item refuses a javascript: URL")
    func readingListRefusesJavaScript() async { await refusedEverywhere(ToolCatalog.readingListAddName, "URL") }

    private static let refusedURLs = [
        "file:///etc/hosts", "FILE:///etc/hosts", "  file:///etc/hosts", "data:text/html,<p>x</p>",
        "about:blank", "javascript:alert(1)", "myapp://open?x=1", "ftp://example.com/a",
        "localhost:3000", "localhost:3000/app", "example.com", "Data:text/plain,x", "  \tjavascript:1",
    ]

    private static let acceptedURLs = [
        "http://example.com/a", "https://example.com/b?q=1", "HTTPS://Example.com",
        "  https://example.com/padded  ",
    ]

    private func urlTools(_ address: String, store: FakeSafariStore) -> [() async -> Called] {
        let tab = Fixtures.articleID.text
        return [
            { await Self.call(ToolCatalog.tabCreateName, ["URL": .string(address)], store: store) },
            { await Self.call(ToolCatalog.documentCreateName, ["URL": .string(address)], store: store) },
            {
                await Self.call(
                    ToolCatalog.tabUpdateName,
                    ["tab": .string(tab), "expected_name": .string(Fixtures.articleName), "URL": .string(address)],
                    store: store)
            },
            { await Self.call(ToolCatalog.readingListAddName, ["URL": .string(address)], store: store) },
        ]
    }

    @Test("Every tool that takes a URL refuses any scheme but http and https before Safari is touched")
    func onlyWebSchemes() async {
        for address in Self.refusedURLs {
            let store = FakeSafariStore()
            for call in urlTools(address, store: store) {
                let result = await call()
                #expect(result.isError, "accepted \(address.debugDescription)")
                #expect(result.text.contains("http"), "\(address.debugDescription): \(result.text)")
            }
            #expect(!store.anythingSent, "sent \(address.debugDescription)")
        }
    }

    @Test("The refusal of another scheme names http and https, and localhost:3000 is told to add one")
    func schemeError() async {
        let file = await Self.call(ToolCatalog.tabCreateName, ["URL": .string("file:///etc/hosts")])
        #expect(file.text.contains("only passes http and https URLs"))
        let host = await Self.call(ToolCatalog.tabCreateName, ["URL": .string("localhost:3000")])
        #expect(host.text.contains("http://localhost:3000"))
    }

    @Test("http and https URLs, in any case and with padding, are accepted by every tool that takes a URL")
    func webSchemesAccepted() async {
        for address in Self.acceptedURLs {
            let store = FakeSafariStore()
            for call in urlTools(address, store: store) {
                let result = await call()
                #expect(!result.isError, "refused \(address.debugDescription): \(result.text)")
            }
            #expect(store.createdTabs.first?.url == address.trimmingCharacters(in: .whitespaces))
        }
    }

    @Test("A tab is made in the named window, a document makes a window, a tab navigates and names the page it left")
    func creating() async throws {
        let store = FakeSafariStore()
        let tab = await Self.call(
            ToolCatalog.tabCreateName, ["window": .int(102), "URL": .string("https://example.com/new")], store: store)
        #expect(!tab.isError)
        #expect(store.createdTabs.first?.windowID == 102)
        let row = try #require((Self.json(tab.text) as? [String: Any])?["result"] as? [String: Any])
        #expect(row["index"] as? Int == 2)
        #expect(tab.text.contains("at position 2 of window 102, loading https://example.com/new"))
        #expect(tab.objects == [TouchedObject(name: "example.com", identifier: "window-102/tab-2/example.com")])

        let document = await Self.call(ToolCatalog.documentCreateName, ["URL": .string("https://example.com/w")], store: store)
        #expect(!document.isError && store.createdDocuments == ["https://example.com/w"])
        #expect(document.objects == [TouchedObject(name: "example.com", identifier: "900")])

        let moved = await Self.call(
            ToolCatalog.tabUpdateName,
            ["tab": .string(articleTab), "expected_name": .string(articleName), "URL": .string("https://example.com/next")],
            store: store)
        #expect(!moved.isError && store.navigations.first?.url == "https://example.com/next")
        #expect(moved.text.contains("Navigated the tab 'Tide tables for August' (example.com) to https://example.com/next"))
        let newTab = try #require(
            ((Self.json(moved.text) as? [String: Any])?["result"] as? [String: Any])?["tab"] as? String)
        #expect(TabID.parse(newTab)?.matches(url: "https://example.com/next") == true)

        let wrong = await Self.call(
            ToolCatalog.tabUpdateName,
            ["tab": .string(articleTab), "expected_name": "Other", "URL": .string("https://example.com/next")],
            store: store)
        #expect(wrong.isError && wrong.failure == "ToolError.nameMismatch" && store.navigations.count == 1)
    }

    @Test("A window is changed with its properties, and one that sets nothing is refused")
    func updatingAWindow() async throws {
        let store = FakeSafariStore()
        let empty = await Self.call(ToolCatalog.windowUpdateName, ["window": .int(101)], store: store)
        #expect(empty.isError && empty.text.contains("Nothing to change"))

        let result = await Self.call(
            ToolCatalog.windowUpdateName,
            [
                "window": .int(101), "bounds": .array([.int(0), .int(0), .int(400), .int(300)]),
                "zoomed": .bool(true), "currentTab": .string(Fixtures.dashboardID.text),
            ], store: store)
        #expect(!result.isError)
        let changes = try #require(store.windowUpdates.first?.changes)
        #expect(changes.bounds == WindowBounds(left: 0, top: 0, right: 400, bottom: 300))
        #expect(changes.zoomed == true && changes.currentTab == Fixtures.dashboardID)
        #expect(!result.text.contains("Safari reports a different value"))

        let elsewhere = await Self.call(
            ToolCatalog.windowUpdateName,
            ["window": .int(102), "currentTab": .string(Fixtures.dashboardID.text)], store: store)
        #expect(elsewhere.isError && elsewhere.text.contains("belongs to window 101"))

        let inverted = await Self.call(
            ToolCatalog.windowUpdateName,
            ["window": .int(101), "bounds": .array([.int(5), .int(5), .int(1), .int(1)])], store: store)
        #expect(inverted.isError)
        #expect((await Self.call(ToolCatalog.windowUpdateName, ["window": .int(999), "zoomed": .bool(true)], store: store)).isError)
    }

    @Test("Search, bookmarks, reading list and print reach the store with their arguments")
    func commands() async {
        let store = FakeSafariStore()
        let search = await Self.call(ToolCatalog.searchTheWebName, ["query": .string("tides")], store: store)
        #expect(!search.isError && store.searches.first?.query == "tides" && store.searches.first?.tab == nil)
        #expect(search.objects.isEmpty)
        #expect(search.text.contains("in a tab Safari chose"))
        let inTab = await Self.call(
            ToolCatalog.searchTheWebName,
            ["query": .string("tides"), "tab": .string(articleTab), "expected_name": .string(articleName)], store: store)
        #expect(!inTab.isError && store.searches.last?.tab == Fixtures.articleID)
        #expect(inTab.objects == [TouchedObject(name: articleName, identifier: articleTab)])
        #expect(inTab.text.contains("in the tab 'Tide tables for August' (example.com)"))

        let bookmarks = await Self.call(ToolCatalog.showBookmarksName, store: store)
        #expect(!bookmarks.isError && store.bookmarksShown == 1)
        #expect(bookmarks.objects == [TouchedObject(name: "Safari bookmarks")])

        let reading = await Self.call(
            ToolCatalog.readingListAddName,
            ["URL": .string("https://example.com/r"), "withTitle": .string("T"), "andPreviewText": .string("P")],
            store: store)
        #expect(!reading.isError)
        #expect(store.readingListItems.first?.title == "T" && store.readingListItems.first?.previewText == "P")
        #expect(reading.objects == [TouchedObject(name: "T", identifier: "example.com")])

        let printed = await Self.call(
            ToolCatalog.printDocumentName,
            [
                "window": .int(101), "expected_name": "Tide tables", "copies": .int(2), "startingPage": .int(1),
                "endingPage": .int(3), "errorHandling": .string("detailed"), "targetPrinter": .string("Invented"),
                "requestedPrintTime": .string("2026-08-12T09:00"),
            ], store: store)
        #expect(!printed.isError)
        #expect(printed.text.contains("Opened Safari's print dialog for the window 'Tide tables' (id 101)"))
        #expect(printed.objects == [TouchedObject(name: "Tide tables", identifier: "101")])
        #expect(store.printed.first?.printDialog == true)
        #expect(store.printed.first?.settings.copies == 2)
        #expect(store.printed.first?.settings.errorHandling == .detailed)
        #expect(store.printed.first?.settings.requestedPrintTime == Fixtures.calendar.date(from: DateComponents(year: 2026, month: 8, day: 12, hour: 9)))

        let backwards = await Self.call(
            ToolCatalog.printDocumentName,
            ["window": .int(101), "expected_name": "Tide tables", "startingPage": .int(4), "endingPage": .int(2)],
            store: store)
        #expect(backwards.isError)
        let unknown = await Self.call(
            ToolCatalog.printDocumentName,
            ["window": .int(101), "expected_name": "Tide tables", "errorHandling": .string("loud")], store: store)
        #expect(unknown.isError && unknown.text.contains("standard, detailed"))
        #expect(store.printed.count == 1)
    }

    @Test("Printing without the dialog, or to a fax number, needs confirm=true before the window is read")
    func printingNeedsConfirmation() async {
        let store = FakeSafariStore()
        let silent = await Self.call(
            ToolCatalog.printDocumentName,
            ["window": .int(101), "expected_name": "Tide tables", "printDialog": .bool(false)], store: store)
        #expect(silent.isError && silent.text.contains("confirm=true") && silent.objects.isEmpty)
        let fax = await Self.call(
            ToolCatalog.printDocumentName,
            ["window": .int(101), "expected_name": "Tide tables", "faxNumber": .string("000")], store: store)
        #expect(fax.isError)
        #expect(store.printed.isEmpty)
        let allowed = await Self.call(
            ToolCatalog.printDocumentName,
            ["window": .int(101), "expected_name": "Tide tables", "printDialog": .bool(false), "confirm": .bool(true)],
            store: store)
        #expect(!allowed.isError && store.printed.count == 1)
        #expect(allowed.text.contains("Sent to the printer the window 'Tide tables' (id 101)"))
    }

    @Test("A call that does not finish is abandoned, and a write says it may still have happened")
    func deadlines() async {
        let store = FakeSafariStore()
        store.gate.close()
        defer { store.gate.release() }
        let read = await Self.call(ToolCatalog.tabsListName, store: store, deadline: .milliseconds(100))
        #expect(read.isError && read.text.contains("only reads") && read.failure == "ToolError.timedOut")
        let write = await Self.call(
            ToolCatalog.tabCloseName,
            ["tab": .string(articleTab), "expected_name": .string(articleName), "confirm": .bool(true)], store: store,
            deadline: .milliseconds(100))
        #expect(write.isError && write.text.contains("may still have been made"))
    }

}
