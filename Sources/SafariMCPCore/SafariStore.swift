import Foundation

public enum SafariAvailability: Sendable, Equatable {
    case ready
    case notInstalled
    case notRunning
    case automationDenied
    case consentNotGranted

    public var blocksCalls: Bool {
        switch self {
        case .ready, .consentNotGranted: return false
        case .notInstalled, .notRunning, .automationDenied: return true
        }
    }
}

public protocol SafariStore: Sendable {
    func availability() -> SafariAvailability

    func application() async throws -> ApplicationRecord

    func windows() async throws -> [WindowRecord]

    func window(_ windowID: Int) async throws -> WindowRecord

    func tabSummary(_ id: TabID) async throws -> TabSummary

    func tabContent(_ id: TabID, kind: TabContentKind) async throws -> TabContent

    func createTab(windowID: Int?, url: String?) async throws -> TabSummary

    func createDocument(url: String?) async throws -> WindowRecord

    func updateTab(_ id: TabID, url: String) async throws -> TabSummary

    func closeTab(_ id: TabID) async throws -> TabSummary

    func updateWindow(_ windowID: Int, changes: WindowChanges) async throws -> WindowRecord

    func closeWindow(_ windowID: Int) async throws -> WindowRecord

    func doJavaScript(_ id: TabID, script: String) async throws -> JavaScriptResult

    func searchTheWeb(query: String, in tab: TabID?) async throws

    func emailContents(of tab: TabID) async throws

    func showBookmarks() async throws

    func addReadingListItem(url: String, title: String?, previewText: String?) async throws

    func printDocument(windowID: Int, settings: PrintSettings, printDialog: Bool) async throws
}
