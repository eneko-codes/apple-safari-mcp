import Foundation
import Testing

@testable import SafariMCPCore

@Suite("Tools over the Apple event store")
struct EventToolsTests {

    private func call(
        _ name: String, _ arguments: [String: Value], connection: FakeSafariConnection
    ) async -> (text: String, isError: Bool) {
        let tools = SafariTools(
            store: Invented.store(connection), calendar: Fixtures.calendar, deadline: .seconds(20))
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else { return ("(no text content)", true) }
        return (text, result.isError)
    }

    private var id: String { Invented.id(Invented.first, 1).text }

    @Test("A script that returns nothing succeeds with no value, and a refused script is an error")
    func scriptNothingAndRefusal() async {
        let connection = FakeSafariConnection()
        Invented.prepare(connection, [Invented.first])
        connection.answer("sfridojs \"undefined\"", .missing)
        let nothing = await call(
            ToolCatalog.doJavaScriptName,
            [
                "tab": .string(id), "expected_name": "Tide tables for August", "script": .string("undefined"),
                "confirm": .bool(true),
            ], connection: connection)
        #expect(!nothing.isError && nothing.text.contains("(no value)"))

        connection.fail("sfridojs \"1\"", -1708, message: "Invented refusal")
        let refused = await call(
            ToolCatalog.doJavaScriptName,
            [
                "tab": .string(id), "expected_name": "Tide tables for August", "script": .string("1"),
                "confirm": .bool(true),
            ], connection: connection)
        #expect(refused.isError && refused.text.contains("Allow JavaScript from Apple Events"))
        #expect(refused.text.contains("-1708") && !refused.text.contains("(no value)"))
    }

    @Test("A javascript: URL is refused before any event is sent")
    func javascriptURLSendsNothing() async {
        let connection = FakeSafariConnection()
        Invented.prepare(connection, [Invented.first])
        for name in [ToolCatalog.tabCreateName, ToolCatalog.documentCreateName] {
            let result = await call(name, ["URL": .string("javascript:alert(1)")], connection: connection)
            #expect(result.isError && result.text.contains("javascript: URL"), "\(name)")
        }
        let update = await call(
            ToolCatalog.tabUpdateName,
            ["tab": .string(id), "expected_name": "Tide tables for August", "URL": .string(" JaVaScRiPt:alert(1)")],
            connection: connection)
        #expect(update.isError && update.text.contains("javascript: URL"))
        #expect(connection.commands.isEmpty)
    }

    @Test("A failed read reaches the person as an error, not as an empty list")
    func failedReadIsReported() async {
        let connection = FakeSafariConnection()
        Invented.prepare(connection, [Invented.first])
        connection.fail("get \(describe(SafariTerms.tabs(inWindow: 101))).pURL", -1708)
        let result = await call(ToolCatalog.tabsListName, [:], connection: connection)
        #expect(result.isError && result.text.contains("'URL'") && result.text.contains("-1708"))
    }

    @Test("Without confirm nothing is read or sent, and a stale tab is refused only after it")
    func unconfirmedScript() async {
        let connection = FakeSafariConnection()
        Invented.prepare(connection, [Invented.first])
        let stale = TabID(windowID: 101, index: 1, url: "https://elsewhere.example.invalid/").text
        let result = await call(
            ToolCatalog.doJavaScriptName,
            ["tab": .string(stale), "expected_name": "Tide tables for August", "script": .string("1")],
            connection: connection)
        #expect(result.isError && result.text.contains("confirm=true"))
        #expect(connection.commands.isEmpty && connection.events.isEmpty)
        let confirmed = await call(
            ToolCatalog.doJavaScriptName,
            [
                "tab": .string(stale), "expected_name": "Tide tables for August", "script": .string("1"),
                "confirm": .bool(true),
            ], connection: connection)
        #expect(confirmed.isError && confirmed.text.contains("no longer points at the page"))
        #expect(connection.commands.isEmpty)
    }

    @Test("An email that is still waiting at the deadline is reported as possibly sent, with where to check")
    func emailDeadline() async {
        let store = FakeSafariStore()
        store.gate.close()
        defer { store.gate.release() }
        let tools = SafariTools(store: store, calendar: Fixtures.calendar, deadline: .milliseconds(100))
        let result = await tools.handle(
            .init(
                name: ToolCatalog.sendTabContentsName,
                arguments: [
                    "tab": .string(Fixtures.articleID.text), "expected_name": .string(Fixtures.articleName),
                    "confirm": .bool(true),
                ]))
        guard case .text(let text) = result.content.first else {
            Issue.record("no text")
            return
        }
        #expect(result.isError && text.contains("may nevertheless have been handed to Mail") && text.contains("Sent mailboxes"))
    }

}
