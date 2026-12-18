import Foundation

public enum SafariMCPServer {

    public static let name = "apple-safari-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Reads and controls the person's own Safari through its scripting dictionary: windows, tabs, their rendered text and HTML, JavaScript in a tab, web search, emailing a page, the Reading List and printing. Safari must already be running; this server never launches it.

        A window is named by the title of its current tab, a tab by its page title and address. A tab id reads \(TabID.form): window id, position, host. It is refused when the page there is on another host. Closing, running a script, navigating, emailing and printing take expected_name, the name the caller believes the object has, and are refused with both names when it differs. Closing, running a script and emailing also need confirm=true.

        Lists come in pages (limit, offset) and long text in windows (character_offset, max_characters); the first lines of a result say what it left out. Every call is bounded to \(ToolCatalog.callDeadline.components.seconds) seconds; for a tool that changes something, the error says the change may still have been made.
        """

    public static func run(store: any SafariStore = EventSafariStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(handler: handler(tools: SafariTools(store: store)))
    }

    public static func handler(
        tools: SafariTools, log: @escaping @Sendable (String) -> Void = CallLog(server: name).append
    ) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
