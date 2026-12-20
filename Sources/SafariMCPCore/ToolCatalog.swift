import Foundation

public enum ToolCatalog {

    public static let statusName = "safari_status"
    public static let windowsListName = "safari_list_windows"
    public static let windowUpdateName = "safari_update_window"
    public static let windowCloseName = "safari_close_window"
    public static let tabsListName = "safari_list_tabs"
    public static let tabTextName = "safari_get_tab_text"
    public static let tabSourceName = "safari_get_tab_source"
    public static let tabCreateName = "safari_create_tab"
    public static let documentCreateName = "safari_create_document"
    public static let tabUpdateName = "safari_update_tab"
    public static let tabCloseName = "safari_close_tab"
    public static let doJavaScriptName = "safari_run_javascript"
    public static let searchTheWebName = "safari_search_the_web"
    public static let emailContentsName = "safari_email_contents"
    public static let showBookmarksName = "safari_show_bookmarks"
    public static let readingListAddName = "safari_add_reading_list_item"
    public static let printDocumentName = "safari_print_document"

    public static let offsetRange = 0...10_000_000
    public static let windowLimitRange = 1...50
    public static let defaultWindowLimit = 20
    public static let tabLimitRange = 1...50
    public static let defaultTabLimit = 15

    public static let titleWidth = 150
    public static let urlWidth = 300
    public static let contentNameWidth = 1_000
    public static let contentURLWidth = 2_000
    public static let printNumberRange = 1...100_000

    public static let characterOffsetRange = 0...100_000_000
    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage

    public static let eventTimeoutSeconds = 50
    public static let callDeadline = Duration.seconds(eventTimeoutSeconds + 10)

    public static let failureDetailWidth = 1_000

    static func argumentNames(of toolName: String) -> [String] {
        guard let tool = all().first(where: { $0.name == toolName }),
            case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [] }
        return properties.keys.sorted()
    }

    public static func all() -> [Tool] {
        [
            status, windowsList, windowUpdate, windowClose, tabsList, tabText, tabSource,
            tabCreate, documentCreate, tabUpdate, tabClose, doJavaScript, searchTheWeb,
            emailContents, showBookmarks, readingListAdd, printDocument,
        ]
    }

    private static func object(
        properties: [String: Value], required: [String] = [], dependentRequired: [String: [String]] = [:]
    ) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        if !dependentRequired.isEmpty {
            schema["dependentRequired"] = .object(dependentRequired.mapValues { .array($0.map { .string($0) }) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func boolean(_ description: String) -> Value {
        .object(["type": .string("boolean"), "description": .string(description)])
    }

    private static func integer(_ description: String, minimum: Int) -> Value {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(minimum),
        ])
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

    private static func printNumber(_ description: String) -> Value {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(printNumberRange.lowerBound), "maximum": .int(printNumberRange.upperBound),
        ])
    }

    private static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer("Maximum number of \(things) in one page.", range: range, default: def)
    }

    private static let offset = integer(
        "Number of rows to skip. A result that does not hold every row says, in its first lines, the offset to pass for the next page.",
        range: offsetRange, default: 0)

    private static let characterOffset = integer(
        "Number of characters to skip. A result that does not hold the whole text says, in its first lines, the character_offset to pass for the rest.",
        range: characterOffsetRange, default: 0)

    private static let maxCharacters = integer(
        "Most characters of the text to return in one call.", range: maxCharactersRange,
        default: defaultMaxCharacters)

    private static let tabProperty = string(
        "The tab's id, as safari_list_tabs gives it in the field tab. It reads \(TabID.form): the window id, the tab's position in that window counted from 1, and the host of the page shown there. The call is refused when the page at that position is on another host.")

    private static let windowProperty = integer(
        "The window's id, as safari_list_windows gives it in the field id.", minimum: 1)

    private static let expectedTabName = string(
        "The name of the tab you believe this is: its page title (the field name of safari_list_tabs, which a listing cuts to \(titleWidth) characters), or its address (the field URL) when the title is empty. The call is refused and nothing is changed when the present name differs, and the refusal gives the present name up to \(failureDetailWidth) characters; letter case and surrounding spaces are ignored.")

    private static let expectedWindowName = string(
        "The name of the window you believe this is: the title of its current tab (the field name of safari_list_windows), or that tab's address when the title is empty. The call is refused and nothing is changed when the present name differs, and the refusal gives the present name; letter case and surrounding spaces are ignored.")

    private static func confirm(_ what: String) -> Value {
        boolean("Must be true: it states that the person agreed to \(what). The call is refused without it.")
    }

    private static let addressHelp =
        "An http or https address, as in https://example.com. Any other scheme is refused."

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let tabRow =
        "window (the window id), index (the position in that window, from 1), name (the page title, cut to \(titleWidth) characters), URL (cut to \(urlWidth) characters), visible and tab (the id)"

    private static let windowRow =
        "id, name (the title of its current tab, cut to \(titleWidth) characters), index (1 is the frontmost), bounds ([left, top, right, bottom] in screen coordinates), closeable, miniaturizable, miniaturized, resizable, visible, zoomable, zoomed, currentTab (index, name and tab id of the tab it shows, or null for a window with no tabs) and tabCount"

    static let status = Tool(
        name: statusName,
        title: "Safari status",
        description: """
            Checks whether Safari is installed and running and whether macOS lets this server control it, and reads the application's name, version and frontmost properties. Opens no page, reads no tab and never raises a permission dialog.

            Returns availability (ready, notInstalled, notRunning, automationDenied or consentNotGranted), target (the bundle identifier), binary (this server's path), process (its process id), timeLimitSeconds, and application with name, version and frontmost when Safari is ready, else null. When Safari is not ready the first lines say what to do.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let windowsList = Tool(
        name: windowsListName,
        title: "List windows",
        description: """
            Lists Safari's browser windows with the window properties of its scripting dictionary. A window with no tabs, such as a downloads panel, has no current tab.

            Returns \(defaultWindowLimit) windows to a page, frontmost first, each with \(windowRow).
            """,
        inputSchema: object(properties: [
            "limit": limit("windows", range: windowLimitRange, default: defaultWindowLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "window")

    static let windowUpdate = Tool(
        name: windowUpdateName,
        title: "Change a window",
        description: """
            Sets properties of one window: its bounds, its position in front-to-back order, whether it is minimized, visible or zoomed, and which of its tabs it shows.

            Returns done and result: the window as Safari reports it after the change, with \(windowRow). When Safari still reports a different value for a property than the one set, the first lines name it.

            Refuses a window that does not exist, a currentTab that belongs to another window or no longer points at a page on the host it was made for, and a call that sets nothing.
            """,
        inputSchema: object(
            properties: [
                "window": windowProperty,
                "bounds": .object([
                    "type": .string("array"),
                    "description": .string(
                        "The window's rectangle: [left, top, right, bottom], whole numbers in screen coordinates; right must exceed left and bottom must exceed top."),
                    "items": .object(["type": .string("integer")]),
                    "minItems": .int(4), "maxItems": .int(4),
                ]),
                "index": integer(
                    "Position in front-to-back order; 1 brings the window to the front.",
                    minimum: 1),
                "miniaturized": boolean("Whether the window is minimized into the Dock."),
                "visible": boolean("Whether the window is visible."),
                "zoomed": boolean("Whether the window is zoomed."),
                "currentTab": string(
                    "The id of a tab of this window, as safari_list_tabs gives it in the field tab, to make it the tab the window shows."),
            ], required: ["window"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "window")

    static let windowClose = Tool(
        name: windowCloseName,
        title: "Close a window",
        description: """
            Closes one window and every tab in it, without saving. This server cannot reopen it: the tabs take their scroll positions, form state and back history with them.

            Returns done and result: the window as it was just before it closed, with \(windowRow).

            Refuses a window that does not exist, a call without confirm=true and a call whose expected_name differs from the window's present name.
            """,
        inputSchema: object(
            properties: [
                "window": windowProperty,
                "expected_name": expectedWindowName,
                "confirm": confirm("close this window and every tab in it"),
            ], required: ["window", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false),
        effect: .delete, on: "window")

    static let tabsList = Tool(
        name: tabsListName,
        title: "List open tabs",
        description: """
            Lists the tabs open in Safari with the tab properties of its scripting dictionary. A tab id goes stale as soon as the page at that position is on another host.

            Returns \(defaultTabLimit) tabs to a page, ordered by window id and then by position from the left, each with \(tabRow).
            """,
        inputSchema: object(properties: [
            "window": integer(
                "Only the tabs of this window, as safari_list_windows gives its id in the field id.",
                minimum: 1),
            "limit": limit("tabs", range: tabLimitRange, default: defaultTabLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "tab")

    static let tabText = Tool(
        name: tabTextName,
        title: "Read an open tab's text",
        description: """
            Reads the rendered text of one tab that is open in Safari: what the tab displays, not what a new request for its address would return. No network request is made, so a page behind a login or a paywall reads as the person sees it.

            Returns tab, name (cut to \(contentNameWidth) characters), URL (cut to \(contentURLWidth) characters), length (the characters of the whole text) and text: the \(defaultMaxCharacters) characters from character_offset (at most \(maxCharactersRange.upperBound)).

            Refuses a tab that is gone and a tab whose page is now on another host.
            """,
        inputSchema: object(
            properties: [
                "tab": tabProperty, "character_offset": characterOffset,
                "max_characters": maxCharacters,
            ], required: ["tab"]),
        annotations: readOnly, effect: .read, on: "tab")

    static let tabSource = Tool(
        name: tabSourceName,
        title: "Read an open tab's HTML",
        description: """
            Reads the raw HTML of one tab that is open in Safari, with the inline scripts, tracking markup and embedded tokens that the rendered text leaves out.

            Returns tab, name (cut to \(contentNameWidth) characters), URL (cut to \(contentURLWidth) characters), length (the characters of the whole source) and source: the \(defaultMaxCharacters) characters from character_offset (at most \(maxCharactersRange.upperBound)).

            Refuses a tab that is gone and a tab whose page is now on another host.
            """,
        inputSchema: object(
            properties: [
                "tab": tabProperty, "character_offset": characterOffset,
                "max_characters": maxCharacters,
            ], required: ["tab"]),
        annotations: readOnly, effect: .read, on: "tab")

    static let tabCreate = Tool(
        name: tabCreateName,
        title: "Create a tab",
        description: """
            Makes a new tab at the end of a window, optionally loading an address. Loading it sends a request to that address, which carries whatever the address holds.

            Returns done and result: the new tab with \(tabRow). The page may still be loading, so the name can be empty and the host can change when it finishes, which makes the id stale.

            Refuses an address that is not http or https, a window that does not exist and Safari having no browser window.
            """,
        inputSchema: object(properties: [
            "window": integer(
                "The window to add the tab to, as safari_list_windows gives its id in the field id. Default: the frontmost browser window.",
                minimum: 1),
            "URL": string("The page to load. \(addressHelp) Without it the tab is empty."),
        ]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
        effect: .create, on: "tab",
        unconfirmedBecause:
            "Opening an address in a new tab is ordinary browsing: the tab can be closed again, and the receipt names the address that was requested.")

    static let documentCreate = Tool(
        name: documentCreateName,
        title: "Create a window",
        description: """
            Makes a new document, which is a new Safari window with one tab, optionally loading an address. Loading it sends a request to that address, which carries whatever the address holds.

            Returns done and result: the new window with \(windowRow). The page may still be loading.

            Refuses an address that is not http or https.
            """,
        inputSchema: object(properties: [
            "URL": string("The page to load. \(addressHelp) Without it the window is empty.")
        ]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
        effect: .create, on: "window",
        unconfirmedBecause:
            "Opening an address in a new window is ordinary browsing: the window can be closed again, and the receipt names the address that was requested.")

    static let tabUpdate = Tool(
        name: tabUpdateName,
        title: "Navigate a tab",
        description: """
            Sets the address of one open tab, which makes it navigate there and leave the page it showed, with its scroll position and anything typed into it. Navigating sends a request to the new address, which carries whatever the address holds.

            Returns done and result: the tab after the change with \(tabRow). The page may still be loading, so the host can change when it finishes, which makes the id stale. The first lines name the page that was left.

            Refuses an address that is not http or https, a tab that is gone, a tab whose page is now on another host and a call whose expected_name differs from the tab's present name.
            """,
        inputSchema: object(
            properties: [
                "tab": tabProperty,
                "expected_name": expectedTabName,
                "URL": string("The page to load. \(addressHelp)"),
            ], required: ["tab", "expected_name", "URL"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .update, on: "tab",
        unconfirmedBecause:
            "Navigating a tab is ordinary browsing: expected_name makes the caller name the page that is left, and the receipt names it.")

    static let tabClose = Tool(
        name: tabCloseName,
        title: "Close a tab",
        description: """
            Closes one open tab. This server cannot reopen it: the tab takes its scroll position, its back history and anything typed into the page with it.

            Returns done and result: the tab as it was, with \(tabRow).

            Refuses a tab that is gone, a tab whose page is now on another host, a call without confirm=true and a call whose expected_name differs from the tab's present name.
            """,
        inputSchema: object(
            properties: [
                "tab": tabProperty,
                "expected_name": expectedTabName,
                "confirm": confirm("close this tab"),
            ], required: ["tab", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false),
        effect: .delete, on: "tab")

    static let doJavaScript = Tool(
        name: doJavaScriptName,
        title: "Run JavaScript in an open tab",
        description: """
            Runs JavaScript inside one tab that is open in Safari, with the full access of the page's own script and in the session that tab holds, signed in or not: it can read whatever the page can read and do whatever a click on the page could do, such as submitting a form or following a link, which closing the tab does not undo. It is not bound by the http and https limit of the tools that take an address. Safari's setting "Allow JavaScript from Apple Events" must be on.

            Returns done, tab (tab id, name and URL of the page it ran in) and result: what the script evaluated to as text (a string as itself, an object or an array as JSON, and "(no value)" when it returned nothing or stopped on an error of its own, which Safari does not report), by default \(defaultMaxCharacters) characters and at most \(maxCharactersRange.upperBound); the rest cannot be read again.

            Refuses a tab that is gone, a tab whose page is now on another host, a call without confirm=true, a call whose expected_name differs from the tab's present name, and fails when Safari refuses the event.
            """,
        inputSchema: object(
            properties: [
                "tab": tabProperty,
                "expected_name": expectedTabName,
                "script": string(
                    "The JavaScript to run, evaluated as a whole script: the result is the value of its last expression. To use `return`, wrap the script as (function(){ … })(); outside a function it stops the whole script from running, and Safari reports no error."),
                "max_characters": maxCharacters,
                "confirm": confirm("run this script in this tab"),
            ],
            required: ["tab", "expected_name", "script", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .run, on: "tab")

    static let searchTheWeb = Tool(
        name: searchTheWebName,
        title: "Search the web",
        description: """
            Searches the web with Safari's current search provider and shows the results in a tab. With tab, the results replace the page that tab showed; without it Safari chooses where they show, and which page they replace was not observed. The query is sent to the search provider.

            Returns done and result: query and tab (the tab's id, name and URL as they were before the search, or null when none was given). Safari reports nothing else.

            Refuses a tab that is gone, a tab whose page is now on another host, and a tab without expected_name or with one that differs from the tab's present name.
            """,
        inputSchema: object(
            properties: [
                "query": string("The text to search for."),
                "tab": string(
                    "The id of the tab that should show the results, as safari_list_tabs gives it in the field tab. It reads \(TabID.form). Requires expected_name."),
                "expected_name": expectedTabName,
            ], required: ["query"], dependentRequired: ["tab": ["expected_name"]]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .update, on: "tab",
        unconfirmedBecause:
            "A web search is ordinary browsing: when it replaces a tab's page the tab must be named with expected_name, and the receipt names it.")

    static let emailContents = Tool(
        name: emailContentsName,
        title: "Email a tab's contents",
        description: """
            Hands the contents of one open tab to Mail (email contents). The command takes no recipient, subject or text: whether Mail sends the message, to whom, or leaves it as a draft is Mail's own behaviour, which was not observed, and this server cannot recall it.

            Returns done and result: the tab with \(tabRow).

            Refuses a tab that is gone, a tab whose page is now on another host, a call without confirm=true and a call whose expected_name differs from the tab's present name.
            """,
        inputSchema: object(
            properties: [
                "tab": tabProperty,
                "expected_name": expectedTabName,
                "confirm": confirm("email the contents of this tab"),
            ], required: ["tab", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .send, on: "tab")

    static let showBookmarks = Tool(
        name: showBookmarksName,
        title: "Show the bookmarks",
        description: """
            Opens Safari's bookmarks view (show bookmarks) on the person's screen. Safari's scripting dictionary has no way to read bookmarks, so nothing comes back but a receipt.

            Returns done.
            """,
        inputSchema: object(properties: [:]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "bookmarks view")

    static let readingListAdd = Tool(
        name: readingListAddName,
        title: "Add to the Reading List",
        description: """
            Saves an address to Safari's Reading List, optionally with a title and a line of preview text. Safari cannot read the Reading List back, so an address added twice is saved twice, and this server cannot remove it.

            Returns done and result: URL, withTitle and andPreviewText as sent (null when not given).

            Refuses an address that is not http or https.
            """,
        inputSchema: object(
            properties: [
                "URL": string("The page to save. \(addressHelp)"),
                "withTitle": string("The item's title. Safari uses the page's own when this is omitted."),
                "andPreviewText": string(
                    "A line of preview text, usually the first sentences of the article."),
            ],
            required: ["URL"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
        effect: .create, on: "reading list item",
        unconfirmedBecause:
            "Saving a link to the Reading List is ordinary browsing: it changes nothing else, and the receipt names the address.")

    static let printDocument = Tool(
        name: printDocumentName,
        title: "Print a window's page",
        description: """
            Prints the page a window shows, with the print settings of the standard suite. With printDialog true, which is the default, Safari shows its print dialog on the person's screen and the person decides; with false it prints at once to the printer named, or the default one, and this server cannot stop the paper.

            Returns done and result: the window as it was (id and name) and the settings sent: printDialog, copies, collating, startingPage, endingPage, pagesAcross, pagesDown, requestedPrintTime, errorHandling, faxNumber and targetPrinter (null when not given). Safari reports nothing else.

            Refuses a window that does not exist, a call whose expected_name differs from the window's present name, and a call with printDialog false or a faxNumber but without confirm=true.
            """,
        inputSchema: object(
            properties: [
                "window": windowProperty,
                "expected_name": expectedWindowName,
                "printDialog": boolean(
                    "Whether Safari shows its print dialog for the person to decide. Default true. With false, confirm=true is required."),
                "copies": printNumber("Number of copies."),
                "collating": boolean("Whether printed copies are collated."),
                "startingPage": printNumber("The first page to print, counted from 1."),
                "endingPage": printNumber("The last page to print, counted from 1; not before startingPage."),
                "pagesAcross": printNumber("Logical pages laid across a physical page."),
                "pagesDown": printNumber("Logical pages laid down a physical page."),
                "requestedPrintTime": string(
                    "When the printer should print it. Accepts 2026-08-12T09:00 (this Mac's time zone) or 2026-08-12T09:00:00+02:00."),
                "errorHandling": .object([
                    "type": .string("string"),
                    "description": .string("How PostScript errors are reported."),
                    "enum": .array(PrintErrorHandling.allCases.map { .string($0.rawValue) }),
                ]),
                "faxNumber": string("A fax number. Requires confirm=true."),
                "targetPrinter": string("The name of the printer."),
                "confirm": confirm("print without the print dialog, or to a fax number"),
            ], required: ["window", "expected_name"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .send, on: "window",
        unconfirmedBecause:
            "With the print dialog, which is the default, the person decides in Safari's own dialog; printing without it or to a fax number is refused unless confirm=true.")
}
