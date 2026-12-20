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
    public static let sendTabContentsName = "safari_send_tab_contents"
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
            sendTabContents, showBookmarks, readingListAdd, printDocument,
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

    private static func boolean(_ description: String, default def: Bool? = nil) -> Value {
        var schema: [String: Value] = ["type": .string("boolean"), "description": .string(description)]
        if let def { schema["default"] = .bool(def) }
        return .object(schema)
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
        integer("Most \(things) to return.", range: range, default: def)
    }

    private static let offset = integer("Number of rows to skip.", range: offsetRange, default: 0)

    private static let characterOffset = integer(
        "Number of characters to skip.", range: characterOffsetRange, default: 0)

    private static let maxCharacters = integer(
        "Most characters to return.", range: maxCharactersRange, default: defaultMaxCharacters)

    private static let tabProperty = string("ID of an open tab.")

    private static let windowProperty = integer("ID of a window.", minimum: 1)

    private static let expectedTabName = string(
        "Name the tab has now: its page title, or its address when the title is empty.")

    private static let expectedWindowName = string(
        "Name the window has now: the title of its current tab, or that tab's address when the title is empty.")

    private static func confirm(_ what: String) -> Value {
        boolean("True once the person agreed to \(what).")
    }

    private static let address = "Address of the page, http or https."

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Safari status",
        description: "Checks whether Safari is installed, running and controllable, and reports its name and version.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let windowsList = Tool(
        name: windowsListName,
        title: "List windows",
        description: "Lists Safari's browser windows.",
        inputSchema: object(properties: [
            "limit": limit("windows", range: windowLimitRange, default: defaultWindowLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "window")

    static let windowUpdate = Tool(
        name: windowUpdateName,
        title: "Change a window",
        description: "Sets the bounds, front-to-back position, minimized, visible or zoomed state, or shown tab of one window.",
        inputSchema: object(
            properties: [
                "window": windowProperty,
                "bounds": .object([
                    "type": .string("array"),
                    "description": .string("Rectangle [left, top, right, bottom] in screen coordinates."),
                    "items": .object(["type": .string("integer")]),
                    "minItems": .int(4), "maxItems": .int(4),
                ]),
                "index": integer("Position in front-to-back order; 1 is the front.", minimum: 1),
                "miniaturized": boolean("Whether the window is minimized into the Dock."),
                "visible": boolean("Whether the window is visible."),
                "zoomed": boolean("Whether the window is zoomed."),
                "currentTab": string("ID of a tab of this window, to make it the tab the window shows."),
            ], required: ["window"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "window")

    static let windowClose = Tool(
        name: windowCloseName,
        title: "Close a window",
        description: "Closes one window and every tab in it.",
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
        description: "Lists the tabs open in Safari.",
        inputSchema: object(properties: [
            "window": integer("Only the tabs of this window.", minimum: 1),
            "limit": limit("tabs", range: tabLimitRange, default: defaultTabLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "tab")

    static let tabText = Tool(
        name: tabTextName,
        title: "Read an open tab's text",
        description: "Reads the rendered text of one open tab, as the person sees it.",
        inputSchema: object(
            properties: [
                "tab": tabProperty, "character_offset": characterOffset,
                "max_characters": maxCharacters,
            ], required: ["tab"]),
        annotations: readOnly, effect: .read, on: "tab")

    static let tabSource = Tool(
        name: tabSourceName,
        title: "Read an open tab's HTML",
        description: "Reads the raw HTML of one open tab.",
        inputSchema: object(
            properties: [
                "tab": tabProperty, "character_offset": characterOffset,
                "max_characters": maxCharacters,
            ], required: ["tab"]),
        annotations: readOnly, effect: .read, on: "tab")

    static let tabCreate = Tool(
        name: tabCreateName,
        title: "Create a tab",
        description: "Makes a new tab at the end of a window, optionally loading an address.",
        inputSchema: object(properties: [
            "window": integer("Window to add the tab to; omitted, the frontmost browser window.", minimum: 1),
            "URL": string("Address of the page to load; without it the tab is empty."),
        ]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
        effect: .create, on: "tab",
        unconfirmedBecause:
            "Opening an address in a new tab is ordinary browsing: the tab can be closed again, and the receipt names the address that was requested.")

    static let documentCreate = Tool(
        name: documentCreateName,
        title: "Create a window",
        description: "Makes a new Safari window with one tab, optionally loading an address.",
        inputSchema: object(properties: [
            "URL": string("Address of the page to load; without it the window is empty.")
        ]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: true),
        effect: .create, on: "window",
        unconfirmedBecause:
            "Opening an address in a new window is ordinary browsing: the window can be closed again, and the receipt names the address that was requested.")

    static let tabUpdate = Tool(
        name: tabUpdateName,
        title: "Navigate a tab",
        description: "Sets the address of one open tab, making it navigate there and leave the page it showed.",
        inputSchema: object(
            properties: [
                "tab": tabProperty,
                "expected_name": expectedTabName,
                "URL": string(address),
            ], required: ["tab", "expected_name", "URL"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .update, on: "tab",
        unconfirmedBecause:
            "Navigating a tab is ordinary browsing: expected_name makes the caller name the page that is left, and the receipt names it.")

    static let tabClose = Tool(
        name: tabCloseName,
        title: "Close a tab",
        description: "Closes one open tab.",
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
        description: "Runs JavaScript inside one open tab, in the session that tab holds.",
        inputSchema: object(
            properties: [
                "tab": tabProperty,
                "expected_name": expectedTabName,
                "script": string("JavaScript to evaluate as a whole script; its last expression is the result."),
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
        description: "Searches the web with Safari's search provider, optionally in a named tab.",
        inputSchema: object(
            properties: [
                "query": string("The text to search for."),
                "tab": string("ID of the tab that should show the results."),
                "expected_name": expectedTabName,
            ], required: ["query"], dependentRequired: ["tab": ["expected_name"]]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .update, on: "tab",
        unconfirmedBecause:
            "A web search is ordinary browsing: when it replaces a tab's page the tab must be named with expected_name, and the receipt names it.")

    static let sendTabContents = Tool(
        name: sendTabContentsName,
        title: "Send a tab's contents by email",
        description: "Hands the contents of one open tab to Mail, which may send them as an email.",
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
        description: "Opens Safari's bookmarks view on the person's screen.",
        inputSchema: object(properties: [:]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
        effect: .update, on: "bookmarks view")

    static let readingListAdd = Tool(
        name: readingListAddName,
        title: "Add to the Reading List",
        description: "Saves an address to Safari's Reading List, optionally with a title and preview text.",
        inputSchema: object(
            properties: [
                "URL": string(address),
                "withTitle": string("Title of the item; omitted, the page's own."),
                "andPreviewText": string("A line of preview text, usually the first sentences of the article."),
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
        description: "Prints the page one window shows, through the print dialog or straight to a printer.",
        inputSchema: object(
            properties: [
                "window": windowProperty,
                "expected_name": expectedWindowName,
                "printDialog": boolean("Whether Safari shows its print dialog for the person to decide.", default: true),
                "copies": printNumber("Number of copies."),
                "collating": boolean("Whether printed copies are collated."),
                "startingPage": printNumber("First page to print, counted from 1."),
                "endingPage": printNumber("Last page to print, counted from 1."),
                "pagesAcross": printNumber("Logical pages laid across a physical page."),
                "pagesDown": printNumber("Logical pages laid down a physical page."),
                "requestedPrintTime": string("When the printer should print it, as a date and time."),
                "errorHandling": .object([
                    "type": .string("string"),
                    "description": .string("How PostScript errors are reported."),
                    "enum": .array(PrintErrorHandling.allCases.map { .string($0.rawValue) }),
                ]),
                "faxNumber": string("A fax number to send the page to."),
                "targetPrinter": string("The name of the printer."),
                "confirm": confirm("print without the print dialog, or to a fax number"),
            ], required: ["window", "expected_name"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
        effect: .run, on: "window",
        unconfirmedBecause:
            "With the print dialog, which is the default, the person decides in Safari's own dialog; printing without it or to a fax number is refused unless confirm=true.")
}
