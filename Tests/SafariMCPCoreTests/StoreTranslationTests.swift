import Foundation
import Testing

@testable import SafariMCPCore

@Suite("Store translation")
struct StoreTranslationTests {

    @Test("A refused permission is the denied state and any other failure is one with its number")
    func failures() {
        let session = SafariSession(connection: FakeSafariConnection(), eventTimeout: .seconds(50))
        #expect(
            session.failure(EventFailure(number: EventFailure.timedOut, message: nil), changes: false)
                == .eventTimedOut(seconds: 50, changes: false))
        #expect(
            session.failure(EventFailure(number: -1708, message: "Invented detail."), changes: true)
                == .storeFailure("Safari did not carry out an Apple event (error -1708): Invented detail."))
        #expect(EventFailure(number: -1743, message: nil).safariIsLost)
        #expect(!EventFailure(number: -1728, message: nil).safariIsLost)
    }

    @Test("Print settings become the dictionary's record keys, and only the ones given")
    func printRecord() {
        var settings = PrintSettings()
        #expect(EventSafariStore.printRecord(settings).isEmpty)
        settings.copies = 2
        settings.collating = false
        settings.startingPage = 1
        settings.endingPage = 4
        settings.pagesAcross = 2
        settings.pagesDown = 1
        settings.errorHandling = .detailed
        settings.faxNumber = "000"
        settings.targetPrinter = "Invented"
        settings.requestedPrintTime = Date(timeIntervalSince1970: 0)
        let fields = EventSafariStore.printRecord(settings)
        #expect(
            Set(fields.map(\.key.description)) == [
                "lwcp", "lwcl", "lwfp", "lwlp", "lwla", "lwld", "lweh", "faxn", "trpr", "lwqt",
            ])
        #expect(fields.first { $0.key == "lweh" }?.value == .enumerated("lwdt"))
    }

    @Test("A tab id reads as text that says where the tab is, and refuses a page on another host")
    func tabIDRoundTrip() {
        let id = TabID(windowID: 4, index: 3, url: "https://Example.com:8443/a?q=1")
        #expect(id.text == "window-4/tab-3/example.com")
        #expect(TabID.parse(id.text) == id)
        #expect(TabID.parse(" WINDOW-4/tab-3/example.com ") == nil)
        #expect(TabID.parse("window-4/tab-3/EXAMPLE.com") == id)
        #expect(id.matches(url: "https://example.com/b"))
        #expect(!id.matches(url: "https://elsewhere.example.invalid/a"))
        #expect(TabID.parse("not an id") == nil)
        #expect(TabID.parse("window-0/tab-1/example.com") == nil)
        #expect(TabID.parse("window-1/tab-x/example.com") == nil)
    }

    @Test("A page without a host is told by its scheme, and one without an address by nothing")
    func pagesWithoutAHost() {
        #expect(TabID(windowID: 1, index: 1, url: "file:///Users/user/notes.html").text == "window-1/tab-1/file:")
        #expect(TabID(windowID: 1, index: 1, url: "about:blank").text == "window-1/tab-1/about:")
        #expect(TabID(windowID: 1, index: 1, url: "").text == "window-1/tab-1/")
        #expect(TabID.parse("window-1/tab-1/") == TabID(windowID: 1, index: 1, url: ""))
        #expect(TabID.parse("window-1/tab-1") == TabID(windowID: 1, index: 1, url: ""))
        #expect(Address.host(of: "http://user:secret@[::1]:8080/x") == "::1")
        #expect(Address.host(of: "https://user:secret@Host.example/x") == "host.example")
        #expect(TabID.parse("window-2/tab-1/::1")?.page == "::1")
    }

    @Test("A window change names the properties Safari does not report as set")
    func notApplied() {
        var changes = WindowChanges()
        changes.zoomed = true
        changes.miniaturized = true
        let window = WindowRecord(
            id: 1, name: "", index: 1, bounds: Fixtures.bounds, miniaturized: true, zoomed: false,
            currentTabIndex: 1, tabs: [])
        #expect(changes.notApplied(in: window) == ["zoomed"])
        #expect(WindowChanges().isEmpty)
    }
}
