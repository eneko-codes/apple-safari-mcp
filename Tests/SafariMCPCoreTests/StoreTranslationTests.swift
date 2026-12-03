import Foundation
import SQLite3
import SafariBridge
import Testing

@testable import SafariMCPCore

/// The pure parts below the `SafariStore` seam: how a script's value is rendered, how a
/// bridge error becomes a tool error, how a bookmarks property list is walked and how the
/// history database is queried. Every value, property list and database here is made up
/// for the test; nothing reads Safari or `~/Library/Safari`.
@Suite("Store translation")
struct StoreTranslationTests {

    // MARK: A script's value

    @Test("A script's value is rendered as text: JSON for objects and arrays, true or false for a boolean")
    func scriptValuesRender() {
        #expect(BridgeSafariStore.render(nil) == "(no value)")
        #expect(BridgeSafariStore.render(NSNull()) == "(no value)")
        #expect(BridgeSafariStore.render("plain text") == "plain text")
        #expect(BridgeSafariStore.render(NSNumber(value: 42)) == "42")
        #expect(BridgeSafariStore.render(NSNumber(value: 2.5)) == "2.5")
        #expect(BridgeSafariStore.render(NSNumber(value: true)) == "true")
        #expect(BridgeSafariStore.render(NSNumber(value: false)) == "false")
        #expect(BridgeSafariStore.render(NSArray(array: [1, "two", NSNull()])) == #"[1,"two",null]"#)
        #expect(
            BridgeSafariStore.render(NSDictionary(dictionary: ["b": 2, "a": "https://example.com/x"]))
                == #"{"a":"https://example.com/x","b":2}"#)
    }

    // MARK: Bridge errors

    private func bridgeError(_ code: SafariBridgeError.Code, _ userInfo: [String: Any] = [:]) -> NSError {
        NSError(
            domain: SafariBridgeErrorDomain, code: code.rawValue,
            userInfo: userInfo.merging([NSLocalizedDescriptionKey: "Invented detail."]) { old, _ in old })
    }

    @Test("A bridge error becomes the tool error that says what to do about it")
    func bridgeErrorsMap() {
        let id = TabID(windowID: 3, index: 2, url: "https://example.com/meant")
        #expect(BridgeSafariStore.toolError(for: bridgeError(.tabNotFound), id: id) == .tabGone(id: id.encoded))
        #expect(BridgeSafariStore.toolError(for: bridgeError(.windowNotFound), id: id) == .tabGone(id: id.encoded))
        #expect(
            BridgeSafariStore.toolError(
                for: bridgeError(.tabChanged, [SafariBridgeCurrentURLKey: "https://example.com/other"]), id: id)
                == .tabChanged(id: id.encoded, url: "https://example.com/other"))
        #expect(BridgeSafariStore.toolError(for: bridgeError(.safariNotRunning), id: nil) == .notAvailable(.notRunning))
        #expect(
            BridgeSafariStore.toolError(for: bridgeError(.javaScriptRefused), id: id)
                == .javascriptRefused("Invented detail."))
        #expect(BridgeSafariStore.toolError(for: bridgeError(.openRefused), id: nil) == .storeFailure("Invented detail."))
        #expect(
            BridgeSafariStore.toolError(for: NSError(domain: "Elsewhere", code: 9, userInfo: [NSLocalizedDescriptionKey: "x"]), id: id)
                == .storeFailure("x"))
    }

    /// The Automation dialog refused, or the grant switched off, fails the first event
    /// with errAEEventNotPermitted. That must say so, never read as Safari having no tabs.
    @Test("A refused Apple event is reported as automation denied, any other failed event as a failure")
    func refusedEventIsAutomationDenied() {
        let refused = bridgeError(.eventFailed, [SafariBridgeEventErrorNumberKey: NSNumber(value: -1743)])
        #expect(BridgeSafariStore.toolError(for: refused, id: nil) == .notAvailable(.automationDenied))
        let other = bridgeError(.eventFailed, [SafariBridgeEventErrorNumberKey: NSNumber(value: -1728)])
        #expect(BridgeSafariStore.toolError(for: other, id: nil) == .storeFailure("Invented detail."))
    }

    // MARK: Bookmarks.plist

    @Test("Bookmarks are collected in tree order with their folder paths, without the Reading List")
    func bookmarksAreCollected() {
        func leaf(_ title: String, _ url: String) -> [String: Any] {
            ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": url, "URIDictionary": ["title": title]]
        }
        func folder(_ title: String, _ children: [[String: Any]], identifier: String? = nil) -> [String: Any] {
            var node: [String: Any] = ["WebBookmarkType": "WebBookmarkTypeList", "Title": title, "Children": children]
            if let identifier { node["WebBookmarkIdentifier"] = identifier }
            return node
        }
        let root: [String: Any] = [
            "Children": [
                ["WebBookmarkType": "WebBookmarkTypeProxy", "Title": "History"],
                folder(
                    "BookmarksBar",
                    [
                        leaf("Tide tables", "https://example.com/tides"),
                        folder("Reference", [leaf("The manual", "https://docs.example.invalid/manual")]),
                    ]),
                folder(
                    "com.apple.ReadingList", [leaf("Saved for later", "https://example.com/later")],
                    identifier: "com.apple.ReadingList"),
                ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://example.com/untitled"],
            ]
        ]
        #expect(
            SafariLibrary.bookmarks(in: root) == [
                Bookmark(folderPath: "BookmarksBar", title: "Tide tables", url: "https://example.com/tides"),
                Bookmark(
                    folderPath: "BookmarksBar/Reference", title: "The manual",
                    url: "https://docs.example.invalid/manual"),
                Bookmark(folderPath: "", title: "https://example.com/untitled", url: "https://example.com/untitled"),
            ])
    }

    // MARK: History.db

    /// A database with Safari's two history tables and the columns the query reads.
    private final class HistoryDatabase {
        let directory: URL
        let path: String

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appending(path: "apple-safari-mcp-history-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            path = directory.appending(path: "History.db").path
            var database: OpaquePointer?
            guard sqlite3_open(path, &database) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
            defer { sqlite3_close(database) }
            let statements = """
                CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT NOT NULL, visit_count INTEGER);
                CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT);
                INSERT INTO history_items VALUES (1, 'https://example.com/alpha', 5);
                INSERT INTO history_items VALUES (2, 'https://example.com/100%_off', 1);
                INSERT INTO history_visits VALUES (1, 1, 1000, 'Alpha');
                INSERT INTO history_visits VALUES (2, 1, 2000, 'Alpha again');
                INSERT INTO history_visits VALUES (3, 2, 1500, 'Sale');
                INSERT INTO history_visits VALUES (4, 1, 2000, 'Tie');
                """
            guard sqlite3_exec(database, statements, nil, nil, nil) == SQLITE_OK else {
                throw CocoaError(.fileWriteUnknown)
            }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func titles(query: String? = nil, from: Double? = nil, to: Double? = nil, limit: Int = 10, offset: Int = 0)
            throws -> (titles: [String], total: Int)
        {
            let page = try SafariLibrary.history(
                at: path, query: query, from: from.map { Date(timeIntervalSinceReferenceDate: $0) },
                to: to.map { Date(timeIntervalSinceReferenceDate: $0) }, limit: limit, offset: offset)
            return (page.results.map(\.title), page.total)
        }
    }

    @Test("History comes newest first, a tie broken by the later visit, with every column read")
    func historyOrderAndColumns() throws {
        let database = try HistoryDatabase()
        let page = try SafariLibrary.history(at: database.path, query: nil, from: nil, to: nil, limit: 10, offset: 0)
        #expect(page.total == 4)
        #expect(page.results.map(\.title) == ["Tie", "Alpha again", "Sale", "Alpha"])
        #expect(page.results.first?.url == "https://example.com/alpha")
        #expect(page.results.first?.visitCount == 5)
        #expect(page.results.first?.visitedAt == Date(timeIntervalSinceReferenceDate: 2000))
    }

    @Test("History pages with limit and offset and counts every match")
    func historyPages() throws {
        let database = try HistoryDatabase()
        let page = try database.titles(limit: 2, offset: 1)
        #expect(page.titles == ["Alpha again", "Sale"])
        #expect(page.total == 4)
    }

    @Test("A history query matches URL or title, and its % and _ are matched as written")
    func historyQueryIsLiteral() throws {
        let database = try HistoryDatabase()
        #expect(try database.titles(query: "%_").titles == ["Sale"])
        #expect(try database.titles(query: "again").titles == ["Alpha again"])
        #expect(try database.titles(query: "alpha") == (["Tie", "Alpha again", "Alpha"], 3))
        #expect(try database.titles(query: "a_p").titles.isEmpty)
    }

    @Test("A history range includes its start and excludes its end")
    func historyRange() throws {
        let database = try HistoryDatabase()
        #expect(try database.titles(from: 1500, to: 2000) == (["Sale"], 1))
        #expect(try database.titles(from: 1500).total == 3)
        #expect(try database.titles(to: 1500) == (["Alpha"], 1))
    }

    @Test("A history file that is not there is reported as missing, not as an empty history")
    func historyFileMissing() throws {
        let database = try HistoryDatabase()
        let path = database.directory.appending(path: "absent.db").path
        #expect(throws: ToolError.libraryFileMissing(what: "history", path: path)) {
            try SafariLibrary.history(at: path, query: nil, from: nil, to: nil, limit: 1, offset: 0)
        }
    }
}
