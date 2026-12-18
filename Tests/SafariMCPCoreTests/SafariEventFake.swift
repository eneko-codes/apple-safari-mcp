import CoreServices
import Foundation
import Synchronization

@testable import SafariMCPCore

func describe(_ value: EventValue) -> String {
    switch value {
    case .text(let text): return "\"\(text)\""
    case .integer(let number): return "\(number)"
    case .real(let number): return "\(number)"
    case .boolean(let flag): return "\(flag)"
    case .enumerated(let code): return "\(code)"
    case .date(let moment): return "date \(Int(moment.timeIntervalSince1970))"
    case .specifier(let specifier): return describe(specifier)
    case .type(let code): return "type \(code)"
    case .list(let items): return "{" + items.map(describe).joined(separator: ", ") + "}"
    case .missing: return "missing"
    default: return "?"
    }
}

func describe(_ specifier: Specifier) -> String {
    switch specifier {
    case .application:
        return "app"
    case .property(let code, let container):
        return "\(describe(container)).\(code)"
    case .element(let kind, let selector, let container):
        let chosen: String
        switch selector {
        case .index(let position): chosen = "[\(position)]"
        case .all: chosen = "[*]"
        case .name(let name): chosen = "[\"\(name)\"]"
        case .identifier(let value): chosen = "[id \(describe(value))]"
        }
        return "\(describe(container)).\(kind)\(chosen)"
    }
}

enum Wire {
    static let formKey = AEKeyword(keyAEKeyForm)
    static let containerKey = AEKeyword(keyAEContainer)

    static func refusal(of event: ScriptEvent) -> EventFailure? {
        let values = [event.directObject].compactMap { $0 } + event.parameters.map(\.value)
        for value in values {
            if let refused = refusal(of: Descriptors.descriptor(for: value)) { return refused }
        }
        return nil
    }

    static func refusal(of descriptor: NSAppleEventDescriptor) -> EventFailure? {
        switch descriptor.descriptorType {
        case DescType(typeObjectSpecifier):
            var current: NSAppleEventDescriptor? = descriptor
            while let specifier = current, specifier.descriptorType == DescType(typeObjectSpecifier) {
                let form = specifier.forKeyword(formKey)?.enumCodeValue
                if form == UInt32(formRange) { return EventFailure(number: -1708, message: nil) }
                let container = specifier.forKeyword(containerKey)
                if let container, container.descriptorType == DescType(typeObjectSpecifier),
                    container.forKeyword(formKey)?.enumCodeValue == UInt32(formPropertyID)
                {
                    return EventFailure(number: EventFailure.noSuchObject, message: nil)
                }
                current = container
            }
            return nil
        case DescType(typeAEList), DescType(typeAERecord), DescType(typeInsertionLoc):
            for position in 0..<descriptor.numberOfItems {
                if let item = descriptor.atIndex(position + 1), let refused = refusal(of: item) {
                    return refused
                }
            }
            return nil
        default:
            return nil
        }
    }
}

final class FakeSafariConnection: SafariConnection, @unchecked Sendable {
    typealias Reply = Result<EventValue, EventFailure>

    private let state = Mutex<State>(State())

    struct State {
        var events: [ScriptEvent] = []
        var scripts: [String: [Reply]] = [:]
        var availability = SafariAvailability.ready
        var availabilityAfterFirstEvent: SafariAvailability?
    }

    var events: [ScriptEvent] { state.withLock { $0.events } }

    func availability() -> SafariAvailability { state.withLock { $0.availability } }

    func setAvailability(_ value: SafariAvailability) { state.withLock { $0.availability = value } }

    func setAvailabilityAfterFirstEvent(_ value: SafariAvailability) {
        state.withLock { $0.availabilityAfterFirstEvent = value }
    }

    func answer(_ key: String, _ value: EventValue) { state.withLock { $0.scripts[key] = [.success(value)] } }

    func answers(_ key: String, _ values: [EventValue]) {
        state.withLock { $0.scripts[key] = values.map { .success($0) } }
    }

    func fail(_ key: String, _ number: Int, message: String? = nil) {
        state.withLock { $0.scripts[key] = [.failure(EventFailure(number: number, message: message))] }
    }

    func key(_ event: ScriptEvent) -> String {
        let verb =
            event.eventID == "getd" ? "get" : event.eventID == "cnte" ? "count" : "\(event.eventClass)\(event.eventID)"
        guard let direct = event.directObject else { return verb }
        return "\(verb) \(describe(direct))"
    }

    func send(_ event: ScriptEvent, timeout: Duration) async throws -> EventValue {
        let outcome: Reply = state.withLock { state in
            state.events.append(event)
            if let later = state.availabilityAfterFirstEvent {
                state.availability = later
                state.availabilityAfterFirstEvent = nil
            }
            if let refused = Wire.refusal(of: event) { return .failure(refused) }
            let name = key(event)
            guard var queue = state.scripts[name], !queue.isEmpty else {
                if event.eventID == "getd" || event.eventID == "cnte" {
                    return .failure(EventFailure(number: -1708, message: "not scripted in the fake: \(name)"))
                }
                return .success(.missing)
            }
            let next = queue.count > 1 ? queue.removeFirst() : queue[0]
            state.scripts[name] = queue
            return next
        }
        return try outcome.get()
    }

    func sent(_ name: String) -> [ScriptEvent] { events.filter { key($0) == name } }

    func sent(prefix: String) -> [ScriptEvent] { events.filter { key($0).hasPrefix(prefix) } }

    var commands: [ScriptEvent] { events.filter { $0.eventID != "getd" && $0.eventID != "cnte" } }
}

struct InventedTab {
    var name: String
    var url: String
    var visible = false
}

struct InventedWindow {
    var id: Int
    var name = "Invented window"
    var index = 1
    var bounds = [10, 20, 810, 620]
    var tabs: [InventedTab]
    var currentTab = 1
}

enum Invented {
    static let first = InventedWindow(
        id: 101, name: "Tide tables", index: 1,
        tabs: [
            InventedTab(name: "Tide tables for August", url: "https://example.com/articles/tide-tables", visible: true),
            InventedTab(name: "Quarterly reports", url: "https://dashboard.example.invalid/reports/2026"),
        ])

    static let second = InventedWindow(
        id: 102, name: "Manual", index: 2,
        tabs: [InventedTab(name: "The manual", url: "https://docs.example.invalid/manual", visible: true)])

    static func windowPath(_ id: Int) -> String { describe(SafariTerms.window(id)) }

    static func read(_ path: String, _ code: String) -> String { "get \(path).\(code)" }

    static func prepare(_ connection: FakeSafariConnection, _ windows: [InventedWindow]) {
        connection.answer(
            read(describe(Specifier.application.every(SafariTerms.window)), "ID  "),
            .list(windows.map { .integer($0.id) }))
        for window in windows { prepareWindow(connection, window) }
    }

    static func prepareWindow(_ connection: FakeSafariConnection, _ window: InventedWindow) {
        let path = windowPath(window.id)
        connection.answer(read(path, "pnam"), .text(window.name))
        connection.answer(read(path, "ID  "), .integer(window.id))
        connection.answer(read(path, "pidx"), .integer(window.index))
        connection.answer(read(path, "pbnd"), .list(window.bounds.map { .integer($0) }))
        for code in ["hclb", "ismn", "prsz", "pvis", "iszm"] { connection.answer(read(path, code), .boolean(true)) }
        for code in ["pmnd", "pzum"] { connection.answer(read(path, code), .boolean(false)) }
        connection.answer("count \(path)", .integer(window.tabs.count))
        guard !window.tabs.isEmpty else { return }
        let elements = describe(SafariTerms.tabs(inWindow: window.id))
        connection.answer(read(elements, "pnam"), .list(window.tabs.map { .text($0.name) }))
        connection.answer(read(elements, "pURL"), .list(window.tabs.map { .text($0.url) }))
        connection.answer(read(elements, "pvis"), .list(window.tabs.map { .boolean($0.visible) }))
        connection.answer(
            read(path, "cTab"), .specifier(SafariTerms.tab(window.currentTab, inWindow: window.id)))
        connection.answer(
            read(describe(SafariTerms.tab(window.currentTab, inWindow: window.id)), "pidx"),
            .integer(window.currentTab))
        for (position, tab) in window.tabs.enumerated() {
            prepareTab(connection, windowID: window.id, index: position + 1, tab: tab)
        }
    }

    static func prepareTab(
        _ connection: FakeSafariConnection, windowID: Int, index: Int, tab: InventedTab,
        text: String = "Invented page text.", source: String = "<html><body>Invented</body></html>"
    ) {
        let path = describe(SafariTerms.tab(index, inWindow: windowID))
        connection.answer(read(path, "pURL"), .text(tab.url))
        connection.answer(read(path, "pnam"), .text(tab.name))
        connection.answer(read(path, "pvis"), .boolean(tab.visible))
        connection.answer(read(path, "ctxt"), .text(text))
        connection.answer(read(path, "conT"), .text(source))
    }

    static func id(_ window: InventedWindow, _ index: Int) -> TabID {
        TabID(windowID: window.id, index: index, url: window.tabs[index - 1].url)
    }

    static func store(
        _ connection: FakeSafariConnection, settleLimit: Duration = .milliseconds(300)
    ) -> EventSafariStore {
        EventSafariStore(
            connection: connection, eventTimeout: .seconds(2), settleLimit: settleLimit,
            settlePoll: .milliseconds(10))
    }
}
