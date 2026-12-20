import Foundation
import Synchronization
import Testing

@testable import SafariMCPCore

@Suite("What every tool declares, names and refuses")
struct ToolContractTests {

    private func required(_ tool: Tool) -> Set<String> {
        Set((tool.inputSchema.objectValue?["required"]?.arrayValue ?? []).compactMap(\.stringValue))
    }

    private static let articleTab = Fixtures.articleID.text

    @Test("Every tool declares an effect and the kind of object, and a tool that closes says so")
    func declarations() {
        for tool in ToolCatalog.all() {
            #expect(!tool.objectKind.isEmpty, "\(tool.name)")
            #expect((tool.effect == .read) == (tool.annotations.readOnlyHint == true), "\(tool.name)")
            #expect((tool.effect == .delete) == tool.name.contains("close"), "\(tool.name)")
        }
        #expect(ToolCatalog.doJavaScript.effect == .run)
        #expect(ToolCatalog.sendTabContents.effect == .send && ToolCatalog.printDocument.effect == .run)
        #expect(ToolCatalog.sendTabContentsName.split(separator: "_").contains("send"))
    }

    @Test("Closing, running, emailing, printing and navigating require the name the caller believes the object has")
    func namesAndConfirmation() {
        let named: Set = [
            ToolCatalog.windowCloseName, ToolCatalog.tabCloseName, ToolCatalog.doJavaScriptName,
            ToolCatalog.sendTabContentsName, ToolCatalog.printDocumentName, ToolCatalog.tabUpdateName,
        ]
        let confirmed: Set = [
            ToolCatalog.windowCloseName, ToolCatalog.tabCloseName, ToolCatalog.doJavaScriptName,
            ToolCatalog.sendTabContentsName,
        ]
        for tool in ToolCatalog.all() {
            #expect(required(tool).contains("expected_name") == named.contains(tool.name), "\(tool.name)")
            #expect(required(tool).contains("confirm") == confirmed.contains(tool.name), "\(tool.name)")
        }
        #expect(
            ToolCatalog.searchTheWeb.inputSchema.objectValue?["dependentRequired"] == ["tab": ["expected_name"]])
    }

    @Test("The tools that open an address, search or print without confirm declare the reason, and no other does")
    func unconfirmedReasons() {
        let reasons = ToolCatalog.all().filter { $0.unconfirmedBecause != nil }.map(\.name)
        #expect(
            Set(reasons) == [
                ToolCatalog.tabCreateName, ToolCatalog.documentCreateName, ToolCatalog.tabUpdateName,
                ToolCatalog.searchTheWebName, ToolCatalog.readingListAddName, ToolCatalog.printDocumentName,
            ])
        for tool in ToolCatalog.all() where reasons.contains(tool.name) {
            #expect(tool.unconfirmedBecause?.isEmpty == false && tool.annotations.openWorldHint == true, "\(tool.name)")
        }
    }

    fileprivate struct Refusal: Sendable, CustomTestStringConvertible {
        var tool: String
        var arguments: [String: Value]
        var present: String
        var testDescription: String { tool }
    }

    private static let mismatches = [
        Refusal(
            tool: ToolCatalog.tabCloseName,
            arguments: ["tab": .string(articleTab), "expected_name": "Other", "confirm": true],
            present: "Tide tables for August"),
        Refusal(
            tool: ToolCatalog.windowCloseName,
            arguments: ["window": 102, "expected_name": "Other", "confirm": true], present: "Manual"),
        Refusal(
            tool: ToolCatalog.doJavaScriptName,
            arguments: ["tab": .string(articleTab), "expected_name": "Other", "script": "1", "confirm": true],
            present: "Tide tables for August"),
        Refusal(
            tool: ToolCatalog.sendTabContentsName,
            arguments: ["tab": .string(articleTab), "expected_name": "Other", "confirm": true],
            present: "Tide tables for August"),
        Refusal(
            tool: ToolCatalog.tabUpdateName,
            arguments: ["tab": .string(articleTab), "expected_name": "Other", "URL": "https://example.com/next"],
            present: "Tide tables for August"),
        Refusal(
            tool: ToolCatalog.printDocumentName,
            arguments: ["window": 101, "expected_name": "Other", "printDialog": false, "confirm": true],
            present: "Tide tables"),
        Refusal(
            tool: ToolCatalog.searchTheWebName,
            arguments: ["query": "tides", "tab": .string(articleTab), "expected_name": "Other"],
            present: "Tide tables for August"),
    ]

    @Test("A name that is not the present one is refused with both names and nothing is changed", arguments: mismatches)
    fileprivate func mismatch(_ refusal: Refusal) async {
        let store = FakeSafariStore()
        let result = await SafariToolsTests.call(refusal.tool, refusal.arguments, store: store)
        #expect(result.isError)
        #expect(result.failure == "ToolError.nameMismatch")
        #expect(result.text.contains("'Other'") && result.text.contains("'\(refusal.present)'"))
        #expect(!store.anythingSent)
        #expect(result.objects.map(\.name) == [refusal.present])
    }

    @Test("A name differing only in letter case and surrounding spaces is the same name, and an accent is not")
    func sameNameIgnoringCaseAndSpaces() async {
        let store = FakeSafariStore()
        let same = await SafariToolsTests.call(
            ToolCatalog.tabCloseName,
            ["tab": .string(Self.articleTab), "expected_name": "  TIDE TABLES for august \n", "confirm": true], store: store)
        #expect(!same.isError && store.closedTabs == [Fixtures.articleID])
        let accent = await SafariToolsTests.call(
            ToolCatalog.windowCloseName,
            ["window": 102, "expected_name": "Mánual", "confirm": true], store: store)
        #expect(accent.failure == "ToolError.nameMismatch" && store.closedWindows.isEmpty)
    }

    @Test("A tab with no title is named by its address, and a window by the address of its current tab")
    func untitledPages() async {
        let url = "https://example.com/untitled"
        let store = FakeSafariStore(windows: [
            WindowRecord(
                id: 7, name: "", index: 1, bounds: Fixtures.bounds, currentTabIndex: 1,
                tabs: [Fixtures.tab(windowID: 7, index: 1, name: "", url: url, visible: true)])
        ])
        let tab = TabID(windowID: 7, index: 1, url: url).text
        let wrong = await SafariToolsTests.call(
            ToolCatalog.tabCloseName, ["tab": .string(tab), "expected_name": "", "confirm": true], store: store)
        #expect(wrong.failure == "ToolError.nameMismatch" && wrong.text.contains("'\(url)'"))
        #expect(wrong.objects == [TouchedObject(name: "example.com", identifier: tab)])
        let closed = await SafariToolsTests.call(
            ToolCatalog.windowCloseName, ["window": 7, "expected_name": .string(url), "confirm": true], store: store)
        #expect(!closed.isError && store.closedWindows == [7])
        #expect(closed.objects == [TouchedObject(name: "example.com", identifier: "7")])
    }

    @Test("A refusal before anything is read names no object, and one after the tab was read names it")
    func objectsOfRefusals() async {
        let store = FakeSafariStore()
        let unconfirmed = await SafariToolsTests.call(
            ToolCatalog.tabCloseName, ["tab": .string(Self.articleTab), "expected_name": "x"], store: store)
        #expect(unconfirmed.failure == "ToolError.confirmationRequired" && unconfirmed.objects.isEmpty)
        let moved = await SafariToolsTests.call(
            ToolCatalog.doJavaScriptName,
            [
                "tab": .string(Fixtures.staleTab.text), "expected_name": "x", "script": "1", "confirm": true,
            ], store: store)
        #expect(moved.failure == "ToolError.tabChanged")
        #expect(moved.objects == [TouchedObject(name: Fixtures.articleName, identifier: Self.articleTab)])
    }

    @Test("The log holds the tab's name and host and the expected name, and never the script, the query or a result")
    func logHoldsNoScript() async throws {
        let lines = Mutex<[String]>([])
        let store = FakeSafariStore()
        store.scriptResults["SECRET-SCRIPT"] = "SECRET-RESULT"
        let tools = SafariTools(store: store, calendar: Fixtures.calendar)
        let handler = SafariMCPServer.handler(tools: tools) { line in lines.withLock { $0.append(line) } }
        let ran = """
            {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"safari_run_javascript","arguments":{"tab":"\(Self.articleTab)","expected_name":"Tide tables for August","script":"SECRET-SCRIPT","confirm":true}}}
            """
        let searched = """
            {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"safari_search_the_web","arguments":{"query":"SECRET-QUERY"}}}
            """
        _ = await handler.respond(to: ran)
        _ = await handler.respond(to: searched)
        let written = lines.withLock { $0 }.joined(separator: "\n")
        #expect(written.contains("\"tool\":\"safari_run_javascript\"") && written.contains("\"phase\":\"begin\""))
        #expect(written.contains("Tide tables for August") && written.contains("window-101/tab-1/example.com"))
        #expect(written.contains("\"effect\":\"run\"") && written.contains("\"object\":\"tab\""))
        #expect(!written.contains("SECRET-SCRIPT") && !written.contains("SECRET-RESULT") && !written.contains("SECRET-QUERY"))
        #expect(!written.contains("/articles/tide-tables"))
    }
}
