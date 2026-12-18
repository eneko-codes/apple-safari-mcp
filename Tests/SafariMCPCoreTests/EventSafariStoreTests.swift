import Foundation
import Testing

@testable import SafariMCPCore

@Suite("The Safari store over Apple events")
struct EventSafariStoreTests {

    private func fixture(_ windows: [InventedWindow] = [Invented.first, Invented.second])
        -> (connection: FakeSafariConnection, store: EventSafariStore)
    {
        let connection = FakeSafariConnection()
        Invented.prepare(connection, windows)
        return (connection, Invented.store(connection))
    }

    private func read(_ connection: FakeSafariConnection) -> [String] {
        connection.events.filter { $0.eventID == "getd" || $0.eventID == "cnte" }.map { connection.key($0) }
    }

    private func toolError(_ body: () async throws -> Void) async -> ToolError? {
        do {
            try await body()
            return nil
        } catch let error as ToolError {
            return error
        } catch {
            return .storeFailure("\(error)")
        }
    }

    @Test("The windows come back with every property, their tabs and the current tab")
    func windowsAreRead() async throws {
        let (connection, store) = fixture()
        let windows = try await store.windows()
        #expect(windows.map(\.id) == [101, 102])
        let first = try #require(windows.first)
        #expect(first.name == "Tide tables" && first.bounds.rectangle == [10, 20, 810, 620])
        #expect(first.tabs.map(\.name) == ["Tide tables for August", "Quarterly reports"])
        #expect(first.tabs.map(\.visible) == [true, false])
        #expect(first.tabs[1].id == Invented.id(Invented.first, 2))
        #expect(first.currentTab?.name == "Tide tables for August")
        #expect(!connection.events.isEmpty)
    }

    @Test("The tabs of a window are read with one event per property for all of them, not one per tab")
    func tabsAreReadAsColumns() async throws {
        let (connection, store) = fixture([Invented.first])
        _ = try await store.windows()
        let elements = describe(SafariTerms.tabs(inWindow: 101))
        for code in ["pnam", "pURL", "pvis"] {
            #expect(connection.sent("get \(elements).\(code)").count == 1, "\(code)")
        }
    }

    @Test("The current tab is resolved with get and then read, never as a property of a property")
    func currentTabIsResolvedFirst() async throws {
        let (connection, store) = fixture([Invented.first])
        _ = try await store.windows()
        let path = describe(SafariTerms.window(101))
        let resolve = try #require(read(connection).firstIndex(of: "get \(path).cTab"))
        let current = describe(SafariTerms.tab(1, inWindow: 101))
        let index = try #require(read(connection).firstIndex(of: "get \(current).pidx"))
        #expect(resolve < index)
        for event in connection.events {
            if case .specifier(let target) = event.directObject, case .property(_, let container) = target {
                if case .property = container { Issue.record("a property of a property was sent") }
            }
        }
    }

    @Test("No event is a range of elements or a chained property: the fake refuses both")
    func fakeRefusesRangesAndChains() throws {
        let tabs = SafariTerms.tabs(inWindow: 7)
        let chained = Specifier.property("pidx", .property("cTab", SafariTerms.window(7)))
        #expect(Wire.refusal(of: SafariTerms.Commands.get.event(direct: .specifier(chained)))?.number == -1728)
        let boundary = NSAppleEventDescriptor.record()
        boundary.setDescriptor(NSAppleEventDescriptor(typeCode: SafariTerms.tab.raw), forKeyword: OSType(keyAEDesiredClass))
        boundary.setDescriptor(NSAppleEventDescriptor(enumCode: Code("indx").raw), forKeyword: OSType(keyAEKeyForm))
        let range = NSAppleEventDescriptor.record()
        range.setDescriptor(NSAppleEventDescriptor(typeCode: SafariTerms.tab.raw), forKeyword: OSType(keyAEDesiredClass))
        range.setDescriptor(Descriptors.descriptor(for: SafariTerms.window(7)), forKeyword: OSType(keyAEContainer))
        range.setDescriptor(NSAppleEventDescriptor(enumCode: UInt32(formRange)), forKeyword: OSType(keyAEKeyForm))
        range.setDescriptor(boundary, forKeyword: OSType(keyAEKeyData))
        let specifier = try #require(range.coerce(toDescriptorType: DescType(typeObjectSpecifier)))
        #expect(Wire.refusal(of: specifier)?.number == -1708)
        #expect(Wire.refusal(of: SafariTerms.Commands.get.event(direct: .specifier(tabs.property("pnam")))) == nil)
    }

    @Test("A window is addressed by its identifier and a tab by its position inside it")
    func addressing() async throws {
        let (connection, store) = fixture([Invented.first])
        _ = try await store.tabContent(Invented.id(Invented.first, 2), kind: .text)
        let target = describe(SafariTerms.tab(2, inWindow: 101))
        #expect(target == "app.cwin[id 101].bTab[2]")
        #expect(connection.sent("get \(target).ctxt").count == 1)
    }

    @Test("A failed read is an error that names the property and the number, never an empty window")
    func failedReadIsAnError() async {
        for (code, property) in [("pbnd", "bounds"), ("pnam", "name"), ("pzum", "zoomed")] {
            let (connection, store) = fixture([Invented.first])
            connection.fail("get \(describe(SafariTerms.window(101))).\(code)", -1708)
            let error = await toolError { _ = try await store.windows() }
            guard case .readFailed(let named, let number, _)? = error else {
                Issue.record("\(property): \(String(describing: error))")
                continue
            }
            #expect(named == property && number == -1708)
            #expect(error?.message.contains("-1708") == true && error?.message.contains("failed read") == true)
        }
    }

    @Test("A failed read of the application is an error naming the property")
    func applicationFailure() async throws {
        let connection = FakeSafariConnection()
        let store = Invented.store(connection)
        connection.answer("get app.pnam", .text("Safari"))
        connection.answer("get app.vers", .text("27.0"))
        connection.fail("get app.pisf", -10000, message: "Invented refusal")
        let error = await toolError { _ = try await store.application() }
        #expect(error == .readFailed(property: "frontmost", number: -10000, detail: "Invented refusal"))
        connection.answer("get app.pisf", .boolean(true))
        let record = try await store.application()
        #expect(record == ApplicationRecord(name: "Safari", version: "27.0", frontmost: true))
    }

    @Test("Only the missing value is empty: a tab with no title keeps its place in the column")
    func missingValueKeepsItsPlace() async throws {
        let connection = FakeSafariConnection()
        let window = InventedWindow(
            id: 5,
            tabs: [
                InventedTab(name: "One", url: "https://example.com/1"), InventedTab(name: "Two", url: "https://example.com/2"),
                InventedTab(name: "Three", url: "https://example.com/3"),
            ])
        Invented.prepare(connection, [window])
        connection.answer(
            "get \(describe(SafariTerms.tabs(inWindow: 5))).pnam", .list([.text("One"), .missing, .text("Three")]))
        let record = try #require(try await Invented.store(connection).windows().first)
        #expect(record.tabs.map(\.name) == ["One", "", "Three"])
        #expect(record.tabs.map(\.url.count) == [21, 21, 21])
    }

    @Test("A value of the wrong type is an error that gives its type, not an empty string")
    func wrongTypeIsAnError() async {
        let connection = FakeSafariConnection()
        Invented.prepare(connection, [Invented.first])
        connection.answer("get \(describe(SafariTerms.tabs(inWindow: 101))).pnam", .list([.integer(1), .integer(2)]))
        let error = await toolError { _ = try await Invented.store(connection).windows() }
        guard case .storeFailure(let detail)? = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(detail.contains("'name'") && detail.contains("an integer"))
    }

    @Test("A column that does not hold one value per tab is an error")
    func columnLengthIsChecked() async {
        let connection = FakeSafariConnection()
        Invented.prepare(connection, [Invented.first])
        connection.answer("get \(describe(SafariTerms.tabs(inWindow: 101))).pURL", .list([.text("https://example.com/1")]))
        let error = await toolError { _ = try await Invented.store(connection).windows() }
        #expect(error == .storeFailure("The tabs of a window changed while they were being read."))
    }

    @Test("A window with no tabs is listed with none and its tabs are not read")
    func windowWithoutTabs() async throws {
        let connection = FakeSafariConnection()
        let settings = InventedWindow(id: 9, name: "Settings", index: 3, tabs: [], currentTab: 0)
        Invented.prepare(connection, [settings])
        connection.fail("count \(describe(SafariTerms.window(9)))", -1728)
        let record = try #require(try await Invented.store(connection).windows().first)
        #expect(record.tabs.isEmpty && record.currentTabIndex == 0)
        #expect(connection.events.allSatisfy { !describe($0.directObject ?? .missing).contains("bTab[*]") })
    }

    @Test("A window that closes while the list is read is left out; one asked for by id is reported gone")
    func vanishingWindow() async throws {
        let (connection, store) = fixture()
        connection.fail("get \(describe(SafariTerms.window(102))).pnam", -1728)
        #expect(try await store.windows().map(\.id) == [101])
        connection.fail("get \(describe(SafariTerms.window(102))).ID  ", -1728)
        let error = await toolError { _ = try await store.closeWindow(102) }
        #expect(error == .windowGone(id: 102))
    }

    @Test("A tab id whose page has changed is refused and nothing is read from or done to the tab")
    func fingerprintIsChecked() async {
        let (connection, store) = fixture()
        let stale = TabID(windowID: 101, index: 1, url: "https://elsewhere.example.invalid/another-page")
        let latest = Invented.first.tabs[0].url
        let error = await toolError { _ = try await store.tabContent(stale, kind: .text) }
        #expect(error == .tabChanged(id: stale.text, url: latest))
        for attempt in [
            { _ = try await store.closeTab(stale) }, { _ = try await store.doJavaScript(stale, script: "1+1") },
            { _ = try await store.updateTab(stale, url: "https://example.com/x") },
            { try await store.emailContents(of: stale) }, { try await store.searchTheWeb(query: "q", in: stale) },
        ] as [() async throws -> Void] {
            let failure = await toolError(attempt)
            #expect(failure == .tabChanged(id: stale.text, url: latest))
        }
        #expect(connection.commands.isEmpty)
        #expect(connection.sent(prefix: "get app.cwin[id 101].bTab[1].ctxt").isEmpty)
    }

    @Test("A tab that is not there is gone, a read the app refuses is an error with its number")
    func tabGoneAndRefused() async throws {
        let (connection, store) = fixture()
        let id = Invented.id(Invented.first, 2)
        let path = describe(SafariTerms.tab(2, inWindow: 101))
        connection.fail("get \(path).pURL", -1728)
        #expect(await toolError { _ = try await store.tabContent(id, kind: .text) } == .tabGone(id: id.text))
        Invented.prepareTab(connection, windowID: 101, index: 2, tab: Invented.first.tabs[1])
        connection.fail("get \(path).ctxt", -1708, message: "Invented refusal")
        #expect(
            await toolError { _ = try await store.tabContent(id, kind: .text) }
                == .readFailed(property: "text", number: -1708, detail: "Invented refusal"))
        connection.answer("get \(path).ctxt", .missing)
        let empty = try await store.tabContent(id, kind: .text)
        #expect(empty.content.isEmpty)
        connection.answer("get \(path).ctxt", .integer(4))
        let wrong = await toolError { _ = try await store.tabContent(id, kind: .text) }
        #expect(wrong == .storeFailure("Safari answered 'text' with an integer where a different type was expected."))
    }

    @Test("The text and the source are read from the tab the id names")
    func textAndSource() async throws {
        let (connection, store) = fixture()
        Invented.prepareTab(
            connection, windowID: 101, index: 1, tab: Invented.first.tabs[0], text: "Invented text.",
            source: "<p>Invented</p>")
        let id = Invented.id(Invented.first, 1)
        let text = try await store.tabContent(id, kind: .text)
        let source = try await store.tabContent(id, kind: .source)
        #expect(text.content == "Invented text." && source.content == "<p>Invented</p>")
        #expect(text.name == "Tide tables for August" && text.url == Invented.first.tabs[0].url)
    }

    @Test("Without Safari running nothing is sent")
    func notRunning() async {
        let (connection, store) = fixture()
        connection.setAvailability(.notRunning)
        let error = await toolError { _ = try await store.windows() }
        #expect(error == .notAvailable(.notRunning))
        #expect(connection.events.isEmpty)
    }

    @Test("A refused permission in the middle of a call becomes the denied state")
    func permissionRefused() async {
        let (connection, store) = fixture()
        connection.fail("get app.cwin[*].ID  ", EventFailure.permissionRefused)
        connection.setAvailabilityAfterFirstEvent(.automationDenied)
        let error = await toolError { _ = try await store.windows() }
        #expect(error == .notAvailable(.automationDenied))
    }

    @Test("An event that times out is a time-out that says whether anything may have changed")
    func eventTimesOut() async {
        let (connection, store) = fixture()
        connection.fail("get app.cwin[*].ID  ", EventFailure.timedOut)
        #expect(await toolError { _ = try await store.windows() } == .eventTimedOut(seconds: 2, changes: false))
        let path = describe(SafariTerms.window(101))
        connection.fail("get \(path).pnam", EventFailure.timedOut)
        #expect(await toolError { _ = try await store.closeWindow(101) } == .eventTimedOut(seconds: 2, changes: true))
    }

    @Test("A new tab is made at the end of the window's tabs, with its URL, and the subject is the application")
    func createTabShape() async throws {
        let (connection, store) = fixture([Invented.first])
        let path = describe(SafariTerms.window(101))
        connection.answers("count \(path)", [.integer(2), .integer(2), .integer(3)])
        let url = "https://example.com/new"
        Invented.prepareTab(connection, windowID: 101, index: 3, tab: InventedTab(name: "New", url: url))
        let created = try await store.createTab(windowID: 101, url: url)
        #expect(created.id == TabID(windowID: 101, index: 3, url: url) && created.name == "New")
        let make = try #require(connection.sent("corecrel").first)
        #expect(make.subject == .application)
        #expect(make.parameter("kocl") == .type(SafariTerms.tab))
        #expect(
            make.parameter("insh")
                == .insertion(position: SafariTerms.endOfContainer, of: SafariTerms.tabs(inWindow: 101)))
        #expect(make.parameter("prdt") == .record([RecordField("pURL", .text(url))]))
    }

    @Test("A tab made without a window goes into the first window that has tabs")
    func createTabInFrontBrowserWindow() async throws {
        let connection = FakeSafariConnection()
        let settings = InventedWindow(id: 9, name: "Settings", index: 1, tabs: [], currentTab: 0)
        Invented.prepare(connection, [settings, Invented.second])
        connection.fail("count \(describe(SafariTerms.window(9)))", -1728)
        connection.answers("count \(describe(SafariTerms.window(102)))", [.integer(1), .integer(1), .integer(2)])
        Invented.prepareTab(connection, windowID: 102, index: 2, tab: InventedTab(name: "", url: ""))
        let created = try await Invented.store(connection).createTab(windowID: nil, url: nil)
        #expect(created.id.windowID == 102 && created.id.index == 2)
        let make = try #require(connection.sent("corecrel").first)
        #expect(make.parameter("prdt") == nil)
    }

    @Test("The count of tabs is read until it is the new one, and when it never is, no tab is claimed")
    func createTabSettles() async throws {
        let (connection, store) = fixture([Invented.first])
        let path = describe(SafariTerms.window(101))
        connection.answers("count \(path)", [.integer(2), .integer(2), .integer(2), .integer(3)])
        Invented.prepareTab(connection, windowID: 101, index: 3, tab: InventedTab(name: "New", url: "https://example.com/n"))
        #expect(try await store.createTab(windowID: 101, url: nil).id.index == 3)

        connection.answer("count \(path)", .integer(2))
        let error = await toolError { _ = try await store.createTab(windowID: 101, url: nil) }
        #expect(error == .didNotSettle(action: "A new tab was requested.", seconds: 3))
        #expect(error?.message.contains("no state is claimed") == true)
    }

    @Test("A new window is found by the identifier that was not there before, once Safari lists it")
    func createDocument() async throws {
        let connection = FakeSafariConnection()
        let created = InventedWindow(id: 900, name: "", index: 1, tabs: [InventedTab(name: "", url: "https://example.com/d")])
        Invented.prepare(connection, [Invented.first, created])
        let all = "get app.cwin[*].ID  "
        connection.answers(all, [.list([.integer(101)]), .list([.integer(101)]), .list([.integer(900), .integer(101)])])
        let window = try await Invented.store(connection).createDocument(url: "https://example.com/d")
        #expect(window.id == 900)
        let make = try #require(connection.sent("corecrel").first)
        #expect(make.subject == .application && make.parameter("kocl") == .type(SafariTerms.document))
        #expect(make.parameter("prdt") == .record([RecordField("pURL", .text("https://example.com/d"))]))
        #expect(
            make.parameter("insh")
                == .insertion(position: SafariTerms.endOfContainer, of: Specifier.application.every(SafariTerms.document)))

        connection.answer(all, .list([.integer(101)]))
        let error = await toolError { _ = try await Invented.store(connection).createDocument(url: nil) }
        #expect(error == .didNotSettle(action: "A new window was requested.", seconds: 3))
    }

    @Test("Navigation sets the tab's URL, and is reported only once Safari shows the new one")
    func navigation() async throws {
        let (connection, store) = fixture([Invented.first])
        let id = Invented.id(Invented.first, 1)
        let path = describe(SafariTerms.tab(1, inWindow: 101))
        let target = "https://example.com/destination"
        connection.answers("get \(path).pURL", [.text(Invented.first.tabs[0].url), .text(Invented.first.tabs[0].url), .text(target)])
        let navigated = try await store.updateTab(id, url: target)
        #expect(navigated.url == target && navigated.id == TabID(windowID: 101, index: 1, url: target))
        let set = try #require(connection.sent("coresetd app.cwin[id 101].bTab[1].pURL").first)
        #expect(set.parameter("data") == .text(target))

        connection.answer("get \(path).pURL", .text(Invented.first.tabs[0].url))
        let error = await toolError { _ = try await store.updateTab(id, url: "https://example.com/slow") }
        #expect(error == .didNotSettle(action: "Navigation was requested.", seconds: 3))
    }

    @Test("Closing a tab names it first, closes without saving and sends nothing else")
    func closeTab() async throws {
        let (connection, store) = fixture([Invented.first])
        let id = Invented.id(Invented.first, 2)
        let closed = try await store.closeTab(id)
        #expect(closed.name == "Quarterly reports")
        let close = try #require(connection.commands.first)
        #expect(connection.commands.count == 1)
        #expect(close.directObject == .specifier(SafariTerms.tab(2, inWindow: 101)))
        #expect(close.parameter("savo") == .enumerated("no  "))
    }

    @Test("A window change is reported once Safari shows it, and as it is when Safari never does")
    func windowChangeSettles() async throws {
        let (connection, store) = fixture([Invented.first])
        let path = describe(SafariTerms.window(101))
        connection.answers("get \(path).pzum", [.boolean(false), .boolean(false), .boolean(true)])
        var changes = WindowChanges()
        changes.zoomed = true
        let window = try await store.updateWindow(101, changes: changes)
        #expect(window.zoomed)

        connection.answer("get \(path).pzum", .boolean(false))
        let stuck = try await store.updateWindow(101, changes: changes)
        #expect(changes.notApplied(in: stuck) == ["zoomed"])
    }

    @Test("A window change is sent one property at a time, the bounds as four integers")
    func windowChangeShape() async throws {
        let (connection, store) = fixture([Invented.first])
        let path = describe(SafariTerms.window(101))
        var changes = WindowChanges()
        changes.bounds = WindowBounds(left: 1, top: 2, right: 3, bottom: 4)
        changes.zoomed = true
        changes.miniaturized = false
        changes.visible = true
        changes.index = 1
        _ = try await store.updateWindow(101, changes: changes)
        #expect(
            connection.commands.map { connection.key($0) }
                == ["coresetd \(path).pbnd", "coresetd \(path).pzum", "coresetd \(path).pmnd", "coresetd \(path).pvis", "coresetd \(path).pidx"])
        #expect(
            connection.sent("coresetd \(path).pbnd").first?.parameter("data")
                == .list([.integer(1), .integer(2), .integer(3), .integer(4)]))
    }

    @Test("The current tab of a window is set to the tab the verified id names")
    func currentTabChange() async throws {
        let (connection, store) = fixture([Invented.first])
        var changes = WindowChanges()
        changes.currentTab = Invented.id(Invented.first, 2)
        connection.answers("get \(describe(SafariTerms.window(101))).cTab", [.specifier(SafariTerms.tab(2, inWindow: 101))])
        connection.answer("get \(describe(SafariTerms.tab(2, inWindow: 101))).pidx", .integer(2))
        let window = try await store.updateWindow(101, changes: changes)
        #expect(window.currentTabIndex == 2)
        let set = try #require(connection.commands.first)
        #expect(set.parameter("data") == .specifier(SafariTerms.tab(2, inWindow: 101)))
    }

    @Test("Closing a window reads it, then closes it without saving")
    func closeWindow() async throws {
        let (connection, store) = fixture([Invented.first])
        let record = try await store.closeWindow(101)
        #expect(record.tabs.count == 2)
        #expect(connection.commands.count == 1)
        #expect(connection.commands[0].directObject == .specifier(SafariTerms.window(101)))
        #expect(connection.commands[0].parameter("savo") == .enumerated("no  "))
    }

    @Test("A script that returns nothing is an empty result, and each other type has its text")
    func scriptValues() async throws {
        let (connection, store) = fixture([Invented.first])
        let id = Invented.id(Invented.first, 1)
        let key = "sfridojs \"1\""
        let cases: [(EventValue, String)] = [
            (.missing, "(no value)"), (.text("plain"), "plain"), (.integer(42), "42"), (.real(2.5), "2.5"),
            (.real(3), "3"), (.boolean(true), "true"), (.boolean(false), "false"),
            (.list([.integer(1), .text("two"), .missing]), #"[1,"two",null]"#),
            (.record([RecordField("usrf", .list([.text("b"), .integer(2), .text("a"), .text("https://example.com/x")]))]),
                #"{"a":"https://example.com/x","b":2}"#),
        ]
        for (value, expected) in cases {
            connection.answer(key, value)
            let result = try await store.doJavaScript(id, script: "1")
            #expect(result.result == expected, "\(value)")
        }
    }

    @Test("A script Safari refuses is an error with Safari's number and words, never an empty result")
    func scriptFailureIsNotNothing() async throws {
        let (connection, store) = fixture([Invented.first])
        let id = Invented.id(Invented.first, 1)
        connection.fail("sfridojs \"1\"", -1708, message: "Allow JavaScript from Apple Events is off")
        let error = await toolError { _ = try await store.doJavaScript(id, script: "1") }
        #expect(error == .javascriptRefused("error -1708: Allow JavaScript from Apple Events is off"))
        connection.answer("sfridojs \"1\"", .missing)
        #expect(try await store.doJavaScript(id, script: "1").result == "(no value)")
        #expect(connection.sent("sfridojs \"1\"").count == 2)
    }

    @Test("A script runs once: Safari's refusal is not retried, and a type that cannot be read is an error")
    func scriptRunsOnce() async throws {
        let (connection, store) = fixture([Invented.first])
        let id = Invented.id(Invented.first, 1)
        connection.answer("sfridojs \"1\"", .data("TIFF", Data([1, 2, 3])))
        let error = await toolError { _ = try await store.doJavaScript(id, script: "1") }
        guard case .storeFailure(let detail)? = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(detail.contains("3 bytes of type 'TIFF'") && detail.contains("not run again"))
        #expect(connection.sent("sfridojs \"1\"").count == 1)
        let event = try #require(connection.sent("sfridojs \"1\"").first)
        #expect(event.parameter("dcnm") == .specifier(SafariTerms.tab(1, inWindow: 101)))
    }

    @Test("A script that cannot be sent because the permission went is the denied state")
    func scriptPermission() async {
        let (connection, store) = fixture([Invented.first])
        connection.fail("sfridojs \"1\"", EventFailure.permissionRefused)
        connection.setAvailabilityAfterFirstEvent(.automationDenied)
        let id = Invented.id(Invented.first, 1)
        let error = await toolError { _ = try await store.doJavaScript(id, script: "1") }
        #expect(error == .notAvailable(.automationDenied))
    }

    @Test("When the mail hand-off fails the error says the page may have been sent and how to check")
    func emailFailure() async throws {
        let (connection, store) = fixture([Invented.first])
        let id = Invented.id(Invented.first, 1)
        connection.fail("sfrimlct", -1708, message: "Invented refusal")
        let error = await toolError { try await store.emailContents(of: id) }
        #expect(error == .mailMayHaveBeenSent(number: -1708, detail: "Invented refusal"))
        let message = try #require(error?.message)
        #expect(message.contains("may nevertheless") && message.contains("Sent mailboxes"))
        #expect(!message.lowercased().contains("was not sent"))
    }

    @Test("A mail hand-off that times out says the page may have been sent, not that nothing happened")
    func emailTimeout() async throws {
        let (connection, store) = fixture([Invented.first])
        connection.fail("sfrimlct", EventFailure.timedOut)
        let error = await toolError { try await store.emailContents(of: Invented.id(Invented.first, 1)) }
        #expect(error == .mailMayHaveBeenSent(number: nil, detail: nil))
        let message = try #require(error?.message)
        #expect(message.contains("did not answer the email request") && message.contains("Sent mailboxes"))
    }

    @Test("A property that cannot be read on a tab or a window that exists is a failed read, not a closed tab")
    func missingPropertyIsNotGone() async throws {
        let (connection, store) = fixture([Invented.first])
        let id = Invented.id(Invented.first, 1)
        connection.fail("get \(describe(SafariTerms.tab(1, inWindow: 101))).ctxt", -1728)
        #expect(
            await toolError { _ = try await store.tabContent(id, kind: .text) }
                == .readFailed(property: "text", number: -1728, detail: nil))
        connection.fail("get \(describe(SafariTerms.window(101))).pzum", -1728)
        #expect(
            await toolError { _ = try await store.windows() }
                == .readFailed(property: "zoomed", number: -1728, detail: nil))
    }

    @Test("A failed read after a change was sent does not claim that nothing was changed")
    func readFailureAfterAWrite() async throws {
        let (connection, store) = fixture([Invented.first])
        let path = describe(SafariTerms.window(101))
        connection.answers("count \(path)", [.integer(2), .integer(3)])
        connection.fail("get \(describe(SafariTerms.tab(3, inWindow: 101))).pURL", -1708)
        let error = await toolError { _ = try await store.createTab(windowID: 101, url: nil) }
        guard case .readFailed(let property, let number, _)? = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(property == "URL" && number == -1708)
        #expect(error?.message.lowercased().contains("nothing was changed") == false)
        #expect(connection.sent("corecrel").count == 1)
    }

    @Test("Printing sends the window's document with the settings' record keys and the dialog choice")
    func printing() async throws {
        let (connection, store) = fixture([Invented.first])
        var settings = PrintSettings()
        settings.copies = 2
        settings.errorHandling = .detailed
        settings.targetPrinter = "Invented"
        try await store.printDocument(windowID: 101, settings: settings, printDialog: false)
        let event = try #require(connection.commands.first)
        #expect(event.eventClass == "aevt" && event.eventID == "pdoc")
        #expect(event.directObject == .specifier(.property("docu", SafariTerms.window(101))))
        #expect(
            event.parameter("prdt")
                == .record([
                    RecordField("lwcp", .integer(2)), RecordField("lweh", .enumerated("lwdt")),
                    RecordField("trpr", .text("Invented")),
                ]))
        #expect(event.parameter("pdlg") == .boolean(false))

        try await store.printDocument(windowID: 101, settings: PrintSettings(), printDialog: true)
        let plain = try #require(connection.commands.last)
        #expect(plain.parameter("prdt") == nil && plain.parameter("pdlg") == .boolean(true))
    }

    @Test("Search, the reading list and the bookmarks are single events with the dictionary's parameters")
    func simpleCommands() async throws {
        let (connection, store) = fixture([Invented.first])
        try await store.searchTheWeb(query: "tides", in: Invented.id(Invented.first, 1))
        try await store.searchTheWeb(query: "tides", in: nil)
        try await store.addReadingListItem(url: "https://example.com/a", title: "A", previewText: "About A")
        try await store.addReadingListItem(url: "https://example.com/b", title: nil, previewText: nil)
        try await store.showBookmarks()
        let search = connection.sent("sfrisrch")
        #expect(search[0].parameter("qury") == .text("tides"))
        #expect(search[0].parameter("dcnm") == .specifier(SafariTerms.tab(1, inWindow: 101)))
        #expect(search[1].parameter("dcnm") == nil)
        let items = connection.sent(prefix: "sfriarli")
        #expect(items[0].directObject == .text("https://example.com/a"))
        #expect(items[0].parameter("rlit") == .text("A") && items[0].parameter("rlip") == .text("About A"))
        #expect(items[1].parameter("rlit") == nil && items[1].parameter("rlip") == nil)
        #expect(connection.sent("sfriopbk").count == 1)
    }
}
