import Foundation
import SQLite3

/// The two Safari stores that are files rather than Apple events.
///
/// Below the `SafariStore` seam, like the Objective-C bridge, and for the same reason: no
/// test can reach it. Nothing here writes. The database is opened read-only and the plist
/// is read through `PropertyListSerialization`; Safari keeps both open while it runs and
/// this process must never be the reason one of them changes.
///
/// Everything under `~/Library/Safari` is behind **Full Disk Access**, which has no
/// usage-description key and cannot be requested from code. So the only honest thing this
/// type can do is tell the three cases apart — readable, blocked, absent — and report
/// which one it is in. Returning an empty list for "blocked" would be a lie the caller
/// could not detect.
enum SafariLibrary {

    static var bookmarksPath: String {
        NSHomeDirectory() + "/Library/Safari/Bookmarks.plist"
    }

    static var historyPath: String {
        NSHomeDirectory() + "/Library/Safari/History.db"
    }

    /// `stat` succeeds under TCC but `open` does not, which is what makes the three cases
    /// distinguishable at all: a file that exists and cannot be read is a missing grant,
    /// and a file that is not there is something else entirely.
    static func access(_ path: String) -> LibraryAccess {
        let manager = FileManager.default
        guard manager.fileExists(atPath: path) else { return .missing }
        return manager.isReadableFile(atPath: path) ? .readable : .blocked
    }

    static func status() -> LibraryStatus {
        LibraryStatus(bookmarks: access(bookmarksPath), history: access(historyPath))
    }

    // MARK: Bookmarks

    /// Every bookmark, flattened, with the folder path each one sits in.
    ///
    /// The plist is a tree of nodes tagged `WebBookmarkType`: `…TypeList` is a folder with
    /// `Children`, `…TypeLeaf` is a bookmark with `URLString` and a title inside
    /// `URIDictionary`, and `…TypeProxy` is a placeholder for something stored elsewhere
    /// (History) that holds no bookmarks at all.
    static func bookmarks() throws -> [Bookmark] {
        switch access(bookmarksPath) {
        case .blocked:
            throw ToolError.fullDiskAccessRequired(what: "bookmarks", path: bookmarksPath)
        case .missing:
            throw ToolError.libraryFileMissing(what: "bookmarks", path: bookmarksPath)
        case .readable:
            break
        }

        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: bookmarksPath))
        } catch CocoaError.fileReadNoPermission {
            // The readability check passed and the open was refused: the grant was
            // revoked between the two.
            throw ToolError.fullDiskAccessRequired(what: "bookmarks", path: bookmarksPath)
        } catch {
            throw ToolError.storeFailure(
                "Bookmarks.plist could not be read: \(error.localizedDescription)")
        }

        let parsed: Any
        do {
            parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw ToolError.storeFailure(
                "Bookmarks.plist is not a property list: \(error.localizedDescription)")
        }
        guard let root = parsed as? [String: Any] else {
            throw ToolError.storeFailure(
                "Bookmarks.plist is not a property list this server understands.")
        }

        return bookmarks(in: root)
    }

    /// The bookmarks of a parsed Bookmarks.plist, in the order of its tree.
    static func bookmarks(in root: [String: Any]) -> [Bookmark] {
        var collected: [Bookmark] = []
        collect(children: root["Children"] as? [[String: Any]] ?? [], path: [], into: &collected)
        return collected
    }

    private static func collect(
        children: [[String: Any]], path: [String], into results: inout [Bookmark]
    ) {
        for node in children {
            let type = node["WebBookmarkType"] as? String
            switch type {
            case "WebBookmarkTypeLeaf":
                guard let url = node["URLString"] as? String else { continue }
                let uri = node["URIDictionary"] as? [String: Any]
                let title = uri?["title"] as? String ?? url
                results.append(
                    Bookmark(folderPath: path.joined(separator: "/"), title: title, url: url))

            case "WebBookmarkTypeList":
                // The Reading List is a folder in this file, but it is a different thing:
                // it is a queue of unread pages, not a bookmark tree, and listing it here
                // would present saved-for-later items as bookmarks.
                if node["WebBookmarkIdentifier"] as? String == "com.apple.ReadingList" { continue }
                let title = node["Title"] as? String ?? "(untitled folder)"
                collect(
                    children: node["Children"] as? [[String: Any]] ?? [],
                    path: path + [title], into: &results)

            default:
                // WebBookmarkTypeProxy and anything a future Safari adds. Skipped rather
                // than guessed at.
                continue
            }
        }
    }

    // MARK: History

    /// Newest first, bounded by a date range and a limit.
    ///
    /// Filtered in SQL rather than above the seam because a history database holds
    /// hundreds of thousands of rows — the one place in this server where the filter has
    /// to travel with the query.
    ///
    /// `path` is Safari's own `History.db` in use; the tests pass a database of their own.
    static func history(
        at path: String = historyPath, query: String?, from: Date?, to: Date?, limit: Int,
        offset: Int
    ) throws -> HistoryPage {
        switch access(path) {
        case .blocked:
            throw ToolError.fullDiskAccessRequired(what: "history", path: path)
        case .missing:
            throw ToolError.libraryFileMissing(what: "history", path: path)
        case .readable:
            break
        }

        var database: OpaquePointer?
        // `mode=ro` rather than a plain path: the flag is what guarantees SQLite will not
        // write to a database Safari has open, and the URI form is the only way to pass
        // it. Safari runs the database in WAL mode, so a read here sees everything
        // checkpointed plus whatever the write-ahead log still holds.
        let uri = "file:" + percentEncoded(path) + "?mode=ro"
        guard
            sqlite3_open_v2(uri, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
            let database
        else {
            let detail = database.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(database)
            throw ToolError.storeFailure("History.db could not be opened read-only: \(detail)")
        }
        defer { sqlite3_close(database) }

        var conditions: [String] = []
        if query != nil { conditions.append("(items.url LIKE ?1 ESCAPE '\\' OR visits.title LIKE ?1 ESCAPE '\\')") }
        if from != nil { conditions.append("visits.visit_time >= ?2") }
        if to != nil { conditions.append("visits.visit_time < ?3") }
        let whereClause = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")

        // Bound parameters throughout: the caller's text never becomes SQL. Numbered
        // rather than positional so an absent bound simply leaves its slot unbound.
        let source = """
            FROM history_visits AS visits
            JOIN history_items AS items ON items.id = visits.history_item
            \(whereClause)
            """
        // The visit's own row id breaks a tie between two visits at the same instant, so a
        // page boundary falls in the same place on the next call.
        let sql = """
            SELECT items.url, visits.title, visits.visit_time, items.visit_count
            \(source)
            ORDER BY visits.visit_time DESC, visits.id DESC
            LIMIT ?4 OFFSET ?5
            """
        let countSQL = "SELECT COUNT(*) \(source)"

        func prepare(_ text: String) throws -> OpaquePointer {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, text, -1, &statement, nil) == SQLITE_OK, let statement
            else {
                throw ToolError.storeFailure(
                    "History query was rejected: \(String(cString: sqlite3_errmsg(database)))")
            }
            return statement
        }
        func bindFilters(_ statement: OpaquePointer) {
            if let query {
                // SQLITE_TRANSIENT: SQLite copies the bytes rather than holding this pointer,
                // which it would otherwise outlive.
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                sqlite3_bind_text(statement, 1, "%" + likeEscaped(query) + "%", -1, transient)
            }
            if let from { sqlite3_bind_double(statement, 2, from.timeIntervalSinceReferenceDate) }
            if let to { sqlite3_bind_double(statement, 3, to.timeIntervalSinceReferenceDate) }
        }

        // A step that ends in anything but a row or the end is a read that failed part way;
        // it is reported, never taken for an empty or shorter result.
        func failure() -> ToolError {
            ToolError.storeFailure(
                "History.db could not be read: \(String(cString: sqlite3_errmsg(database)))")
        }

        let counting = try prepare(countSQL)
        defer { sqlite3_finalize(counting) }
        bindFilters(counting)
        guard sqlite3_step(counting) == SQLITE_ROW else { throw failure() }
        let total = Int(sqlite3_column_int64(counting, 0))

        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bindFilters(statement)
        sqlite3_bind_int64(statement, 4, Int64(limit))
        sqlite3_bind_int64(statement, 5, Int64(offset))

        var results: [HistoryEntry] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            // Kept even without a URL, so the page holds as many rows as the count says.
            let url = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
            let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            results.append(
                HistoryEntry(
                    url: url,
                    title: title,
                    // Safari stores Mac absolute time: seconds since 2001-01-01 UTC.
                    visitedAt: Date(
                        timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 2)),
                    visitCount: Int(sqlite3_column_int(statement, 3))))
        }
        guard step == SQLITE_DONE else { throw failure() }

        return HistoryPage(results: results, total: total)
    }

    /// `%` and `_` are wildcards in LIKE, so a query containing one would silently match
    /// more than it says. Escaped with `\`, which the query declares via ESCAPE.
    private static func likeEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    /// A file: URI needs its path percent-encoded, and a home directory can contain a
    /// space or a `#` that would otherwise truncate the path SQLite sees.
    private static func percentEncoded(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
    }
}
