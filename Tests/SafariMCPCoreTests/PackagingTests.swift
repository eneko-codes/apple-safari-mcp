import Foundation
import Testing

@testable import SafariMCPCore

@Suite("Packaging")
struct PackagingTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appending(path: path), encoding: .utf8)
    }

    @Test("The manifest lists exactly the catalogue's tools and has no setting that switches one off")
    func manifestMatchesCatalogue() throws {
        let manifest = try #require(
            try JSONSerialization.jsonObject(with: Data(text("extension/manifest.json").utf8)) as? [String: Any])
        let listed = (manifest["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        #expect(listed == ToolCatalog.all().map(\.name))
        #expect(manifest["user_config"] == nil)
        let server = manifest["server"] as? [String: Any]
        let configuration = server?["mcp_config"] as? [String: Any]
        #expect((configuration?["args"] as? [Any])?.isEmpty == true)
    }

    @Test("The sandbox reaches Safari alone, and no folder but the log's")
    func entitlements() throws {
        let plist = try #require(
            try PropertyListSerialization.propertyList(
                from: Data(text("Resources/entitlements.plist").utf8), format: nil) as? [String: Any])
        #expect(Set(plist.keys) == [
            "com.apple.security.app-sandbox", "com.apple.security.automation.apple-events",
            "com.apple.security.temporary-exception.apple-events",
            "com.apple.security.temporary-exception.files.home-relative-path.read-write",
        ])
        #expect(
            plist["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
        #expect(plist["com.apple.security.temporary-exception.apple-events"] as? [String] == ["com.apple.Safari"])
    }

    @Test("Nothing reads Safari's files: no SQLite and no ~/Library/Safari in the sources")
    func noLibraryAccess() throws {
        let sources = Self.root.appending(path: "Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { ["swift", "m", "h"].contains($0.pathExtension) } ?? []
        #expect(!files.isEmpty)
        for file in files {
            let body = try String(contentsOf: file, encoding: .utf8)
            #expect(!body.contains("SQLite3") && !body.contains("Library/Safari"), "\(file.lastPathComponent)")
        }
    }
}
