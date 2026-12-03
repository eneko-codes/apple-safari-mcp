import Foundation
import Testing

@testable import SafariMCPCore

/// Drives the tool layer end to end against `FakeSafariStore`. No test here sends an
/// Apple event, so the suite runs with Safari closed, no Automation consent and no tab
/// on the owner's screen touched.
@Suite("Tool dispatch")
struct SafariToolsTests {

    private func call(
        _ name: String, _ arguments: [String: Value] = [:],
        store: FakeSafariStore = FakeSafariStore(),
        configuration: Configuration = Configuration()
    ) async -> (text: String, isError: Bool) {
        let tools = SafariTools(
            store: store, calendar: Fixtures.calendar, configuration: configuration)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else {
            return ("(no text content)", true)
        }
        return (text, result.isError)
    }

    private static let articleID = TabID(windowID: 101, index: 1, url: Fixtures.articleURL)

    /// The id of the first tab of the first fixture window.
    private var articleTabID: String { Self.articleID.encoded }

    private static var javascriptOn: Configuration {
        var configuration = Configuration()
        configuration.allowsJavaScript = true
        return configuration
    }

    /// The line of a status block whose label is `label`, without its padding.
    private func statusValue(_ label: String, in text: String) -> String? {
        text.split(separator: "\n").first { $0.hasPrefix("  \(label) ") }
            .map { $0.dropFirst(label.count + 2).trimmingCharacters(in: .whitespaces) }
    }

    // MARK: Catalogue

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let tools = ToolCatalog.all()
        let names = tools.map(\.name)
        #expect(names.count == Set(names).count)
        for tool in tools {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    /// Claude Desktop's schema sanitiser drops a property whose `type` is a union and
    /// hands the model a bare `{}` instead. The fault stays invisible until a caller
    /// happens to use that field.
    @Test("No property declares a union type")
    func noUnionTypesInSchemas() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else { continue }
            for (property, definition) in properties {
                guard case .object(let fields) = definition else { continue }
                if case .array = fields["type"] {
                    Issue.record("\(tool.name).\(property) declares a union type")
                }
            }
        }
    }

    @Test("Only the tools that change something are marked as writes")
    func annotationsAreHonest() {
        let writes = [
            ToolCatalog.openURLName, ToolCatalog.closeTabName, ToolCatalog.readingListAddName,
            ToolCatalog.runJavaScriptName,
        ]
        for tool in ToolCatalog.all() {
            #expect(
                tool.annotations.readOnlyHint == !writes.contains(tool.name),
                "\(tool.name) is mis-annotated")
        }
    }

    @Test("The instructions name exactly the tools marked as writes for the timeout warning")
    func instructionsNameTheWrites() {
        #expect(
            SafariMCPServer.instructions.contains(
                "For safari_open_url, safari_close_tab, safari_add_to_reading_list and safari_run_javascript that error says the change may still have been made."
            ))
    }

    // MARK: Availability

    @Test("A tool call is refused when Safari is not running")
    func refusesWhenNotRunning() async {
        let store = FakeSafariStore()
        store.state = .notRunning
        let (text, isError) = await call(ToolCatalog.tabsListName, store: store)
        #expect(isError)
        #expect(text == ToolError.notAvailable(.notRunning).message)
    }

    /// macOS only raises the Automation dialog when a real Apple event is sent, so
    /// refusing this state would mean the dialog never appears and consent could never be
    /// granted at all.
    @Test("Ungranted consent does not block the call that would trigger the prompt")
    func consentNotGrantedStillProceeds() async {
        let store = FakeSafariStore()
        store.state = .consentNotGranted
        let (text, isError) = await call(ToolCatalog.tabsListName, store: store)
        #expect(!isError)
        #expect(text.contains("Tide tables for August"))
    }

    @Test("safari_status reports Safari, both library files and both switches")
    func statusReportsEachState() async {
        let ready = await call(ToolCatalog.statusName)
        #expect(!ready.isError)
        #expect(ready.text.hasPrefix("Safari: RUNNING, automation permitted.\n\n"))
        #expect(statusValue("bookmarks", in: ready.text) == "readable")
        #expect(statusValue("history", in: ready.text) == "readable")
        #expect(statusValue("raw page source", in: ready.text) == "off")
        #expect(statusValue("run javascript", in: ready.text) == "off")
        #expect(statusValue("target", in: ready.text) == BridgeSafariStore.bundleIdentifier)
        #expect(!ready.text.contains("Full Disk Access"))

        let store = FakeSafariStore(library: LibraryStatus(bookmarks: .blocked, history: .missing))
        var configuration = Self.javascriptOn
        configuration.allowsPageSource = true
        let blocked = await call(ToolCatalog.statusName, store: store, configuration: configuration)
        #expect(statusValue("bookmarks", in: blocked.text) == "BLOCKED — needs Full Disk Access, granted by hand")
        #expect(statusValue("history", in: blocked.text) == "file not present")
        #expect(statusValue("raw page source", in: blocked.text) == "allowed")
        #expect(statusValue("run javascript", in: blocked.text) == "allowed, in any tab")
        #expect(blocked.text.contains("System Settings → Privacy & Security → Full Disk"))
    }

    @Test("safari_status works while Safari is unreachable, and says why")
    func statusWorksWhenUnavailable() async {
        let store = FakeSafariStore()
        store.state = .automationDenied
        let (text, isError) = await call(ToolCatalog.statusName, store: store)
        #expect(!isError)
        #expect(text.hasPrefix("Safari automation: DENIED.\n\n"))
        #expect(text.hasSuffix(ToolError.availabilityMessage(.automationDenied)))
    }

    // MARK: Tabs

    @Test("safari_list_tabs reports every window and tab with its id, marking the frontmost")
    func tabsAreListed() async {
        let (text, isError) = await call(ToolCatalog.tabsListName)
        #expect(!isError)
        #expect(text.hasPrefix("4 tabs in 2 windows, ordered by window id, then by position from the left.\n"))
        #expect(text.contains("Window 101 · Tide tables\n  ▸ Tide tables for August\n    \(Fixtures.articleURL)\n    id: \(articleTabID)\n"))
        #expect(text.contains("\n    Quarterly reports\n    \(Fixtures.dashboardURL)\n"))
        #expect(text.contains("Window 102 · Manual\n  ▸ The manual\n"))
        for window in Fixtures.windows {
            for tab in window.tabs {
                #expect(text.contains("id: \(tab.id.encoded)"), "\(tab.title)")
            }
        }
    }

    @Test("safari_get_tab_text returns the rendered text of a tab, with its title and URL")
    func tabTextIsReturned() async throws {
        let (text, isError) = await call(
            ToolCatalog.tabTextName, ["id": .string(articleTabID)])
        #expect(!isError)
        let page = try #require(Fixtures.pageText[Fixtures.articleURL])
        #expect(text.hasSuffix("\n\n" + page))
        #expect(text.contains("url    \(Fixtures.articleURL)"))
        #expect(text.contains("kind   rendered page text"))
        #expect(text.contains("length \(page.count) characters"))
    }

    /// The guard the whole `TabID` design exists for. Safari addresses a tab by position,
    /// and positions shift when a tab is opened, closed or dragged — so an id also carries
    /// a fingerprint of the URL it was minted for, and a mismatch must refuse rather than
    /// quietly read whatever is sitting at that index now.
    @Test("A stale id refuses instead of reading whatever moved into that position")
    func staleTabIDIsRefused() async {
        let stale = TabID(
            windowID: 101, index: 1, url: "https://example.com/something-else").encoded
        let (text, isError) = await call(ToolCatalog.tabTextName, ["id": .string(stale)])
        #expect(isError)
        #expect(text == ToolError.tabChanged(id: stale, url: Fixtures.articleURL).message)
    }

    @Test("An id whose position holds no tab, or that is not an id at all, is refused")
    func goneAndMalformedIDsAreRefused() async {
        let gone = TabID(windowID: 101, index: 9, url: Fixtures.articleURL).encoded
        let missing = await call(ToolCatalog.tabTextName, ["id": .string(gone)])
        #expect(missing.isError)
        #expect(missing.text == ToolError.tabGone(id: gone).message)

        let malformed = await call(ToolCatalog.tabTextName, ["id": .string("101:1")])
        #expect(malformed.isError)
        #expect(malformed.text == ToolError.badIdentifier("101:1").message)
    }

    /// `safari_get_tab_source` is a second, separate opt-in from `safari_get_tab_text`: raw HTML carries
    /// inline scripts and embedded tokens that the rendered text does not, so it stays off
    /// until `allowsPageSource` is switched on, independently of every other gate.
    @Test("safari_get_tab_source fails while switched off, whatever the arguments")
    func tabSourceRefusedWhenDisabled() async {
        let (text, isError) = await call(
            ToolCatalog.tabSourceName, ["id": .string(articleTabID)])
        #expect(isError)
        #expect(text == ToolError.pageSourceDisabled.message)
    }

    @Test("safari_get_tab_source returns the raw HTML once switched on")
    func tabSourceIsReturnedWhenEnabled() async throws {
        var configuration = Configuration()
        configuration.allowsPageSource = true
        let (text, isError) = await call(
            ToolCatalog.tabSourceName, ["id": .string(articleTabID)], configuration: configuration)
        #expect(!isError)
        let source = try #require(Fixtures.pageSource[Fixtures.articleURL])
        #expect(text.hasSuffix("\n\n" + source))
        #expect(text.contains("kind   raw HTML source"))
    }

    /// The switch that turns the tool on is a user_config of the extension. Without the
    /// argument in `mcp_config.args`, no setting could ever reach the process.
    @Test("Each switch the descriptions mention is wired from the manifest to an argument the server reads")
    func switchesAreWired() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try #require(
            try JSONSerialization.jsonObject(
                with: Data(contentsOf: root.appending(path: "extension/manifest.json")))
                as? [String: Any])
        let server = try #require(manifest["server"] as? [String: Any])
        let configuration = try #require(server["mcp_config"] as? [String: Any])
        let arguments = try #require(configuration["args"] as? [String])
        let settings = try #require(manifest["user_config"] as? [String: Any])

        for (flag, key) in [("--allow-page-source", "allow_page_source"), ("--allow-javascript", "allow_javascript")] {
            let position = try #require(arguments.firstIndex(of: flag), "\(flag)")
            #expect(arguments[position + 1] == "${user_config.\(key)}")
            #expect(settings[key] != nil, "\(key)")
        }
        let parsed = Configuration.parse(["--allow-page-source", "true", "--allow-javascript", "true"])
        #expect(parsed.allowsPageSource && parsed.allowsJavaScript)
        let unset = Configuration.parse(arguments)
        #expect(!unset.allowsPageSource && !unset.allowsJavaScript)
    }

    // MARK: Writes

    @Test("safari_open_url opens the URL it was given and returns the id of the new tab")
    func openURLPassesThrough() async {
        let store = FakeSafariStore()
        let (text, isError) = await call(
            ToolCatalog.openURLName, ["url": .string("https://example.com/new")], store: store)
        #expect(!isError)
        #expect(store.openedURLs == ["https://example.com/new"])
        let id = TabID(windowID: 1, index: 4, url: "https://example.com/new").encoded
        #expect(text.contains("id    \(id)"))
    }

    @Test("A bare host is opened, and saved to the Reading List, as https")
    func bareHostIsHTTPS() async {
        let store = FakeSafariStore()
        _ = await call(ToolCatalog.openURLName, ["url": .string("example.com/a:b")], store: store)
        #expect(store.openedURLs == ["https://example.com/a:b"])
        let (text, isError) = await call(
            ToolCatalog.readingListAddName, ["url": .string("example.com/later")], store: store)
        #expect(!isError)
        #expect(store.readingListItems.map(\.url) == ["https://example.com/later"])
        #expect(text.contains("  url https://example.com/later\n"))
    }

    @Test("safari_open_url and safari_add_to_reading_list refuse every scheme but http and https")
    func otherSchemesAreRefused() async {
        for (url, scheme) in [
            ("javascript:alert(1)", "javascript"), ("file:///etc/hosts", "file"),
            ("data:text/html,hi", "data"), ("ftp://example.com/", "ftp"),
        ] {
            for tool in [ToolCatalog.openURLName, ToolCatalog.readingListAddName] {
                let store = FakeSafariStore()
                let (text, isError) = await call(tool, ["url": .string(url)], store: store)
                #expect(isError, "\(tool) \(url)")
                #expect(text == ToolError.unsupportedScheme(url: url, scheme: scheme).message)
                #expect(store.openedURLs.isEmpty && store.readingListItems.isEmpty)
            }
        }
    }

    @Test("safari_open_url is refused when Safari is not running")
    func openURLRefusedWhenNotRunning() async {
        let store = FakeSafariStore()
        store.state = .notRunning
        let (text, isError) = await call(
            ToolCatalog.openURLName, ["url": .string("https://example.com/new")], store: store)
        #expect(isError)
        #expect(text == ToolError.notAvailable(.notRunning).message)
        #expect(store.openedURLs.isEmpty)
    }

    /// A closed tab with unsaved state is not recoverable, so the confirmation is not
    /// ceremony.
    @Test("safari_close_tab without confirm=true closes nothing")
    func closeTabRequiresConfirmation() async {
        let store = FakeSafariStore()
        for arguments: [String: Value] in [
            ["id": .string(articleTabID)], ["id": .string(articleTabID), "confirm": .bool(false)],
        ] {
            let (text, isError) = await call(ToolCatalog.closeTabName, arguments, store: store)
            #expect(isError)
            #expect(text == ToolError.confirmationRequired(.closeTab).message)
        }
        #expect(store.closedTabs.isEmpty)
    }

    @Test("safari_close_tab with confirm=true closes exactly the tab addressed and names it")
    func closeTabClosesOne() async {
        let store = FakeSafariStore()
        let (text, isError) = await call(
            ToolCatalog.closeTabName,
            ["id": .string(articleTabID), "confirm": .bool(true)], store: store)
        #expect(!isError)
        #expect(store.closedTabs == [Self.articleID])
        #expect(text.contains("title Tide tables for August\n  url   \(Fixtures.articleURL)"))
        #expect(store.windowList.flatMap(\.tabs).map(\.url).contains(Fixtures.articleURL) == false)
    }

    @Test("safari_close_tab refuses a stale id even with confirm=true, and closes nothing")
    func closeTabRefusesStaleID() async {
        let store = FakeSafariStore()
        let stale = TabID(windowID: 101, index: 1, url: "https://example.com/moved-on").encoded
        let (text, isError) = await call(
            ToolCatalog.closeTabName, ["id": .string(stale), "confirm": .bool(true)], store: store)
        #expect(isError)
        #expect(text == ToolError.tabChanged(id: stale, url: Fixtures.articleURL).message)
        #expect(store.closedTabs.isEmpty)
    }

    @Test("safari_run_javascript fails while switched off, whatever the arguments")
    func runJavaScriptRefusedWhenDisabled() async {
        let store = FakeSafariStore()
        let (text, isError) = await call(
            ToolCatalog.runJavaScriptName,
            ["id": .string(articleTabID), "script": .string("1+1"), "confirm": .bool(true)],
            store: store, configuration: Configuration())
        #expect(isError)
        #expect(text == ToolError.javascriptDisabled.message)
        #expect(store.scriptsRun.isEmpty)
    }

    @Test("safari_run_javascript without confirm=true runs nothing")
    func runJavaScriptRequiresConfirmation() async {
        let store = FakeSafariStore()
        let (text, isError) = await call(
            ToolCatalog.runJavaScriptName,
            ["id": .string(articleTabID), "script": .string("1+1")],
            store: store, configuration: Self.javascriptOn)
        #expect(isError)
        #expect(store.scriptsRun.isEmpty)
        #expect(text == ToolError.confirmationRequired(.runScript).message)
    }

    @Test("safari_run_javascript with confirm=true runs the script in exactly the tab addressed")
    func runJavaScriptRunsOne() async {
        let store = FakeSafariStore()
        store.scriptResults["document.title"] = "Tide tables for August"
        let (text, isError) = await call(
            ToolCatalog.runJavaScriptName,
            [
                "id": .string(articleTabID), "script": .string("document.title"),
                "confirm": .bool(true),
            ],
            store: store, configuration: Self.javascriptOn)
        #expect(!isError)
        #expect(store.scriptsRun.count == 1)
        #expect(store.scriptsRun.first?.id == Self.articleID)
        #expect(store.scriptsRun.first?.script == "document.title")
        #expect(text.hasSuffix("\n\nResult: Tide tables for August"))
    }

    @Test("A script that evaluates to nothing says so")
    func scriptWithNoValue() async {
        let (text, isError) = await call(
            ToolCatalog.runJavaScriptName,
            ["id": .string(articleTabID), "script": .string("void 0"), "confirm": .bool(true)],
            configuration: Self.javascriptOn)
        #expect(!isError)
        #expect(text.hasSuffix("\n\nResult: (no value)"))
    }

    @Test("A script Safari refuses fails with the instruction for its developer setting")
    func scriptRefusedNamesTheSetting() async {
        let store = FakeSafariStore()
        store.javascriptFailure = .javascriptRefused("Invented refusal.")
        let (text, isError) = await call(
            ToolCatalog.runJavaScriptName,
            ["id": .string(articleTabID), "script": .string("1+1"), "confirm": .bool(true)],
            store: store, configuration: Self.javascriptOn)
        #expect(isError)
        #expect(text.hasPrefix("Safari refused to run the script: Invented refusal.\n"))
        #expect(text.contains("Develop menu → Allow JavaScript from Apple Events"))
    }

    @Test("safari_run_javascript refuses a tab id that no longer matches, before confirmation is even checked")
    func runJavaScriptRefusesStaleTab() async {
        let store = FakeSafariStore()
        let staleID = TabID(windowID: 101, index: 1, url: "https://example.com/moved-on")
        for arguments: [String: Value] in [
            ["id": .string(staleID.encoded), "script": .string("1+1"), "confirm": .bool(true)],
            ["id": .string(staleID.encoded), "script": .string("1+1")],
        ] {
            let (text, isError) = await call(
                ToolCatalog.runJavaScriptName, arguments, store: store,
                configuration: Self.javascriptOn)
            #expect(isError)
            #expect(text == ToolError.tabChanged(id: staleID.encoded, url: Fixtures.articleURL).message)
        }
        #expect(store.scriptsRun.isEmpty)
    }

    @Test("safari_add_to_reading_list saves the URL, title and preview, and repeats what it saved")
    func readingListAddPassesThrough() async {
        let store = FakeSafariStore()
        let (text, isError) = await call(
            ToolCatalog.readingListAddName,
            [
                "url": .string("https://example.com/later"), "title": .string("Later"),
                "preview_text": .string("The first sentence."),
            ], store: store)
        #expect(!isError)
        #expect(store.readingListItems.count == 1)
        #expect(store.readingListItems.first?.url == "https://example.com/later")
        #expect(store.readingListItems.first?.title == "Later")
        #expect(store.readingListItems.first?.previewText == "The first sentence.")
        #expect(text.hasPrefix("Added to the Reading List.\n\n  url   https://example.com/later\n  title Later\n"))
    }

    // MARK: The Full Disk Access surface

    /// Bookmarks and history live in protected files. Without Full Disk Access this must
    /// say so — there is no plist key that asks for it, so an unexplained empty result
    /// would look like an empty browser.
    @Test("Blocked bookmarks and history explain the permission rather than returning nothing")
    func blockedLibraryExplainsItself() async {
        let store = FakeSafariStore()
        store.state = .notRunning
        let bookmarks = ToolError.fullDiskAccessRequired(what: "bookmarks", path: "/invented/Bookmarks.plist")
        let history = ToolError.fullDiskAccessRequired(what: "history", path: "/invented/History.db")
        store.bookmarksFailure = bookmarks
        store.historyFailure = history

        for (tool, error) in [(ToolCatalog.bookmarksListName, bookmarks), (ToolCatalog.historySearchName, history)] {
            let (text, isError) = await call(tool, store: store)
            #expect(isError, "\(tool) should refuse when the library is blocked")
            #expect(text == error.message, "\(tool) should name the permission, not Safari")
        }
    }

    @Test("safari_list_bookmarks lists every bookmark with its folder, in the file's order")
    func bookmarksAreListed() async {
        let (text, isError) = await call(ToolCatalog.bookmarksListName)
        #expect(!isError)
        #expect(text.hasPrefix("4 bookmarks, in the order of Safari's bookmark tree.\n"))
        let positions = Fixtures.bookmarks.compactMap { text.range(of: "  \($0.title)\n    \($0.url)")?.lowerBound }
        #expect(positions.count == Fixtures.bookmarks.count && positions == positions.sorted())
        #expect(text.contains("    folder: BookmarksBar/Reference"))
    }

    @Test("A folder narrows bookmarks to the paths it starts, whatever the case")
    func bookmarksNarrowByFolder() async {
        let bar = await call(ToolCatalog.bookmarksListName, ["folder": .string("bookmarksbar")])
        #expect(bar.text.hasPrefix("2 bookmarks, in the order of Safari's bookmark tree.\nFolder filter: bookmarksbar\n"))
        #expect(bar.text.contains("  Tide tables\n") && bar.text.contains("  The manual\n"))
        #expect(!bar.text.contains("Local news") && !bar.text.contains("  Example\n"))

        let none = await call(ToolCatalog.bookmarksListName, ["folder": .string("Nowhere")])
        #expect(!none.isError)
        #expect(none.text.hasPrefix("No bookmarks under a folder matching 'Nowhere'."))
    }

    @Test("safari_search_history renders the store's visits in the order given, with their counts")
    func historyIsListed() async {
        let (text, isError) = await call(ToolCatalog.historySearchName)
        #expect(!isError)
        #expect(text.contains("matches   3, newest visit first"))
        let rows = [
            "2026-08-09 09:30 · Tide tables for August", "2026-08-08 18:05 · The manual",
            "2026-08-01 07:00 · Weather",
        ]
        let positions = rows.compactMap { text.range(of: $0)?.lowerBound }
        #expect(positions.count == 3 && positions == positions.sorted())
        #expect(text.contains("    visits: 12 in total"))
        #expect(!text.contains("    visits: 1 in total"))
    }

    @Test("safari_search_history pushes its filters down to the store")
    func historyPassesFilters() async {
        let store = FakeSafariStore()
        let (_, isError) = await call(
            ToolCatalog.historySearchName,
            ["query": .string("swift"), "from_date": .string("2026-08-01")], store: store)
        #expect(!isError)
        #expect(store.historyQueries.first?.query == "swift")
        #expect(store.historyQueries.first?.from == Fixtures.date(2026, 8, 1))
        #expect(store.historyQueries.first?.to == nil)
    }

    @Test("An explicit offset, positive or negative, moves the instant it names")
    func historyHonoursExplicitOffsets() async throws {
        let instant = try #require(ISO8601DateFormatter().date(from: "2026-08-12T14:00:00Z"))
        let spellings = [
            "2026-08-12T14:00:00Z", "2026-08-12T16:00:00+02:00", "2026-08-12T09:00:00-05:00",
        ]
        for spelling in spellings {
            let store = FakeSafariStore()
            let (_, isError) = await call(
                ToolCatalog.historySearchName, ["from_date": .string(spelling)], store: store)
            #expect(!isError, "\(spelling)")
            #expect(store.historyQueries.first?.from == instant, "\(spelling)")
        }
    }

    @Test("A negative offset without seconds is refused, never read as local time")
    func historyRefusesAmbiguousOffset() async {
        let store = FakeSafariStore()
        let (text, isError) = await call(
            ToolCatalog.historySearchName, ["from_date": .string("2026-08-12T09:00-05:00")],
            store: store)
        #expect(isError)
        #expect(text == ToolError.badDate(argument: "from_date", value: "2026-08-12T09:00-05:00").message)
        #expect(store.historyQueries.isEmpty)
    }

    // MARK: Failure

    @Test("An unknown tool name is refused")
    func unknownToolIsRefused() async {
        let (text, isError) = await call("safari_close_everything")
        #expect(isError)
        #expect(text == ToolError.unknownTool("safari_close_everything").message)
    }

    @Test("A store failure is reported rather than swallowed")
    func storeFailureIsReported() async {
        let store = FakeSafariStore()
        store.bookmarksFailure = .storeFailure("Invented failure in the store")
        let (text, isError) = await call(ToolCatalog.bookmarksListName, store: store)
        #expect(isError)
        #expect(text == "Safari returned an error: Invented failure in the store")
    }
}
