import Foundation
import SafariBridge

/// The catalogue is the authorisation surface: a tool that is not listed here cannot
/// be called, and the name it is listed under is the label on the permission switch in
/// Claude Desktop.
///
/// Names follow one rule across the owner's servers: the app, then the verb, then the
/// object when it is not the app's own thing, so a write is never spelled like a read. The
/// two tools marked destructive, `safari_close_tab` and `safari_run_javascript`, are the ones
/// that require `confirm=true`.
///
/// **`safari_run_javascript` carries no domain restriction** — see the README. Safari's own `do
/// JavaScript` runs in whatever tab it targets, and this server does not narrow that: the
/// tool is off by default, gated by `allowsJavaScript` the same way `safari_get_tab_source` is
/// gated, and its description says plainly what it can do once it is on.
public enum ToolCatalog {

    /// Names are constants rather than being read back off a `Tool`, because a tool whose
    /// schema depends on the configuration has to be built as a function and its name
    /// would then have nowhere stable to live.
    public static let statusName = "safari_status"
    public static let tabsListName = "safari_list_tabs"
    public static let tabTextName = "safari_get_tab_text"
    public static let tabSourceName = "safari_get_tab_source"
    public static let openURLName = "safari_open_url"
    public static let closeTabName = "safari_close_tab"
    public static let readingListAddName = "safari_add_to_reading_list"
    public static let bookmarksListName = "safari_list_bookmarks"
    public static let historySearchName = "safari_search_history"
    public static let runJavaScriptName = "safari_run_javascript"

    // Pages. Each maximum is a number of rows of ordinary width that fits
    // `ToolStandard.longestResult` with room to spare, and each default makes a call with no
    // argument about `ToolStandard.usualPage` or less. `BoundsTests` renders a full page of
    // the widest ordinary rows of every listing to hold both to that.
    public static let offsetRange = 0...10_000_000
    public static let tabLimitRange = 1...50
    public static let defaultTabLimit = 15
    public static let bookmarkLimitRange = 1...100
    public static let defaultBookmarkLimit = 25
    public static let historyLimitRange = 1...100
    public static let defaultHistoryLimit = 25

    /// A tab's title and URL are clipped to these widths in `safari_list_tabs`, where
    /// `tabLimitRange.upperBound` rows have to fit one result; `safari_get_tab_text` and
    /// `safari_get_tab_source` show both in full. The receipts of `safari_open_url` and
    /// `safari_add_to_reading_list` use them too.
    public static let titleWidth = 150
    public static let urlWidth = 300

    /// A bookmark's or a visit's title, its URL and a bookmark's folder path are clipped to
    /// these widths, narrower than a tab's because `bookmarkLimitRange.upperBound` and
    /// `historyLimitRange.upperBound` rows have to fit one result. No tool reads one of
    /// those rows in full.
    public static let libraryTitleWidth = 100
    public static let libraryURLWidth = 200
    public static let libraryFolderWidth = 60

    /// The window on one long text. The maximum is half the longest result, so a window of
    /// ordinary text leaves room for the rest of the answer, and `ToolStandard.fitting`
    /// shrinks one whose characters take more UTF-16 units than that.
    public static let characterOffsetRange = 0...100_000_000
    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage

    /// How long one call may take before it is abandoned. Safari's own wait for a reply to
    /// one Apple event is `SafariBridgeEventTimeoutSeconds`, shorter by a margin, so a call
    /// that is stuck on Safari ends with Safari's answer and not with ours. Both sit well
    /// inside `ToolStandard.timeLimit`.
    public static let eventTimeoutSeconds = Int(SafariBridgeEventTimeoutSeconds)
    public static let callDeadline = Duration.seconds(eventTimeoutSeconds + 10)

    /// The longest piece of a failure's own wording that an error repeats.
    public static let failureDetailWidth = 1_000

    /// The argument names a tool's schema lists.
    static func argumentNames(of toolName: String, _ configuration: Configuration) -> [String] {
        guard let tool = all(configuration).first(where: { $0.name == toolName }),
            case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [] }
        return properties.keys.sorted()
    }

    /// `tabSource` and `runJavaScript` are built from the live configuration, because each
    /// description says whether its switch is on. Every other description states fixed
    /// constants, the same in every build.
    public static func all(_ configuration: Configuration = Configuration()) -> [Tool] {
        [
            status, tabsList, tabText, tabSource(configuration), openURL,
            closeTab, readingListAdd, bookmarksList, historySearch,
            runJavaScript(configuration),
        ]
    }

    // MARK: Schema helpers

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    /// `type` is always a single string, never `["string", "null"]`. Claude Desktop's
    /// schema sanitiser drops a property outright when its `type` is a union and hands
    /// the model a bare `{}` in its place; an array argument is then serialised to a
    /// string and rejected on arrival. Omit an optional field rather than passing null.
    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int)
        -> Value
    {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
            "default": .int(def),
        ])
    }

    private static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer("Maximum number of \(things) in one page.", range: range, default: def)
    }

    private static let offset = integer(
        """
        Number of rows to skip. A result that does not hold every row says, in its first \
        lines, the offset to pass for the next page.
        """, range: offsetRange, default: 0)

    private static let characterOffset = integer(
        """
        Number of characters to skip. A result that does not hold the whole text says, in \
        its first lines, the character_offset to pass for the rest.
        """, range: characterOffsetRange, default: 0)

    private static let maxCharacters = integer(
        "Most characters of the text to return in one call.", range: maxCharactersRange,
        default: defaultMaxCharacters)

    private static let dateHelp = """
        Accepts 2026-08-12 (whole day), 2026-08-12T09:00 (local time), or \
        2026-08-12T09:00:00+02:00 (explicit offset). A date that does not exist is refused.
        """

    private static let tabIDProperty = string(
        """
        Opaque tab id from safari_list_tabs. It names a position in a window and carries a \
        fingerprint of the page it was made for, so it stops being valid when tabs are \
        reordered or the tab navigates elsewhere.
        """)

    // MARK: Reads

    static let status = Tool(
        name: statusName,
        title: "Safari permission status",
        description: """
            Checks whether Safari is running, whether this server may control it, and \
            whether the bookmarks and history files on disk can be read. The last two are \
            unrelated permissions: controlling Safari can be allowed while bookmarks and \
            history stay blocked behind Full Disk Access. It opens no page and reads no tab.

            Returns each of those states.
            """,
        inputSchema: object(properties: [:]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let tabsList = Tool(
        name: tabsListName,
        title: "List open tabs",
        description: """
            Lists the tabs open in Safari. A tab's id goes stale as soon as tabs move.

            Returns \(defaultTabLimit) tabs to a page, grouped by window, ordered by window \
            id and then by position from the left, each with its page title, its URL and its \
            id, with the frontmost tab of each window marked. A title is cut to \
            \(titleWidth) characters and a URL to \(urlWidth).

            Refuses when Safari is not running: this server does not launch it.
            """,
        inputSchema: object(properties: [
            "limit": limit("tabs", range: tabLimitRange, default: defaultTabLimit),
            "offset": offset,
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let tabText = Tool(
        name: tabTextName,
        title: "Read an open tab's text",
        description: """
            Reads the rendered text of one tab that is open in Safari: what the tab \
            displays, not what a new request for its URL would return. No network request \
            is made, so a page behind a login or a paywall reads as the person sees it.

            Returns the title and the URL in full, and the first \(defaultMaxCharacters) \
            characters of the text.
            """,
        inputSchema: object(
            properties: [
                "id": tabIDProperty, "character_offset": characterOffset,
                "max_characters": maxCharacters,
            ], required: ["id"]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true,
            openWorldHint: false)
    )

    static func tabSource(_ configuration: Configuration) -> Tool {
        Tool(
            name: tabSourceName,
            title: "Read an open tab's HTML",
            description: """
                Reads the raw HTML of one tab that is open in Safari, with the inline \
                scripts, tracking markup and embedded tokens that the rendered text leaves \
                out. \
                \(configuration.allowsPageSource ? "Enabled in this extension's settings." : "SWITCHED OFF in this extension's settings — every call fails until it is turned on.")

                Returns the first \(defaultMaxCharacters) characters of the source.
                """,
            inputSchema: object(
                properties: [
                    "id": tabIDProperty, "character_offset": characterOffset,
                    "max_characters": maxCharacters,
                ], required: ["id"]),
            annotations: .init(
                readOnlyHint: true, destructiveHint: false, idempotentHint: true,
                openWorldHint: false)
        )
    }

    static let bookmarksList = Tool(
        name: bookmarksListName,
        title: "List bookmarks",
        description: """
            Lists the saved bookmarks, or those of one folder, from \
            ~/Library/Safari/Bookmarks.plist. The Reading List is a separate store and is \
            not read.

            Returns \(defaultBookmarkLimit) bookmarks to a page, in the order of Safari's \
            bookmark tree, each with its title, its URL and its folder path.

            Refuses, with instructions, when this server has no Full Disk Access.
            """,
        inputSchema: object(properties: [
            "folder": string(
                """
                Optional folder path to narrow to, matched case-insensitively as a \
                prefix — "News" matches "News" and "News/World". Omit for all of them.
                """),
            "limit": limit("bookmarks", range: bookmarkLimitRange, default: defaultBookmarkLimit),
            "offset": offset,
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true,
            openWorldHint: false)
    )

    static let historySearch = Tool(
        name: historySearchName,
        title: "Search browsing history",
        description: """
            Finds the pages Safari has visited, from ~/Library/Safari/History.db, by text \
            in the URL or the page title and within a date range. The history holds a \
            page's URL, its title and when it was seen, not its text.

            Returns \(defaultHistoryLimit) visits to a page, newest first.

            Refuses, with instructions, when this server has no Full Disk Access.
            """,
        inputSchema: object(properties: [
            "query": string(
                "Optional text to match against the URL and the page title."),
            "from_date": string("Oldest visit to include. \(dateHelp)"),
            "to_date": string(
                "Newest visit to include, inclusive at the precision written: a bare day covers that whole day. \(dateHelp)"),
            "limit": limit("visits", range: historyLimitRange, default: defaultHistoryLimit),
            "offset": offset,
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true,
            openWorldHint: false)
    )

    // MARK: Writes

    static let openURL = Tool(
        name: openURLName,
        title: "Open a URL",
        description: """
            Opens one http or https URL in a new tab of the frontmost Safari window.

            Returns the id of the new tab.

            Refuses any other scheme, a javascript: URL included, and refuses when Safari \
            is not running.
            """,
        inputSchema: object(
            properties: [
                "url": string("The page to open. A bare host is treated as https.")
            ],
            required: ["url"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true)
    )

    static let closeTab = Tool(
        name: closeTabName,
        title: "Close a tab",
        description: """
            Closes one open tab. It cannot be undone from here: the tab takes its scroll \
            position, its back history and anything typed into the page with it.

            Returns the title and the URL of the tab it closed.

            Refuses an id that no longer points at the page it was made for, and a call \
            without confirm=true, which states that the person agreed to close this tab.
            """,
        inputSchema: object(
            properties: [
                "id": tabIDProperty,
                "confirm": .object([
                    "type": .string("boolean"),
                    "description": .string("Must be true. Without it the call is refused."),
                ]),
            ],
            required: ["id", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)
    )

    static let readingListAdd = Tool(
        name: readingListAddName,
        title: "Add to the Reading List",
        description: """
            Saves one http or https URL to Safari's Reading List, optionally with a title \
            and a line of preview text. Safari cannot read the Reading List back, so a URL \
            added twice is saved twice.

            Refuses any other scheme.
            """,
        inputSchema: object(
            properties: [
                "url": string("The page to save. A bare host is treated as https."),
                "title": string("Optional title. Safari uses the page's own if omitted."),
                "preview_text": string(
                    "Optional preview line, usually the first sentences of the article."),
            ],
            required: ["url"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true)
    )

    static func runJavaScript(_ configuration: Configuration) -> Tool {
        Tool(
            name: runJavaScriptName,
            title: "Run JavaScript in an open tab",
            description: """
                Runs JavaScript inside one tab that is open in Safari, with the full access \
                of the page's own script and in the session that tab holds, signed in or \
                not: it can read whatever the page can read and do whatever a click on the \
                page could do, such as submitting a form or following a link, which closing \
                the tab does not undo. \
                \(configuration.allowsJavaScript ? "Enabled in this extension's settings." : "SWITCHED OFF in this extension's settings — every call fails until it is turned on.")

                Returns what the script evaluated to as text (a string as itself, an object \
                or an array as JSON, and "(no value)" when it returned nothing), up to \
                \(defaultMaxCharacters) characters; the rest of a longer result cannot be \
                read without running the script again.

                Refuses a call without confirm=true, and fails with an instruction until \
                Safari's own "Allow JavaScript from Apple Events" setting (Safari → Settings \
                → Advanced → Show features for web developers → Develop menu), which is off \
                by default, is turned on by hand.
                """,
            inputSchema: object(
                properties: [
                    "id": tabIDProperty,
                    "script": string("The JavaScript to run, evaluated as the body of a function."),
                    "max_characters": maxCharacters,
                    "confirm": .object([
                        "type": .string("boolean"),
                        "description": .string("Must be true. Without it the call is refused."),
                    ]),
                ],
                required: ["id", "script", "confirm"]),
            annotations: .init(
                readOnlyHint: false, destructiveHint: true, idempotentHint: false,
                openWorldHint: true)
        )
    }
}
