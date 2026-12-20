import Foundation

public enum SafariMCPServer {

    public static let name = "apple-safari-mcp"
    public static let version = "1.0.0"

    public static func run(store: any SafariStore = EventSafariStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(handler: handler(tools: SafariTools(store: store)))
    }

    public static func handler(
        tools: SafariTools, log: @escaping @Sendable (String) -> Void = CallLog(server: name).append
    ) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
