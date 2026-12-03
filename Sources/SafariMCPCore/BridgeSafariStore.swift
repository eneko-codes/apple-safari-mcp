import AppKit
import Foundation
import SafariBridge

/// `SafariStore` backed by the real Safari, driven through Apple events, plus the two
/// files under `~/Library/Safari` that Apple events cannot reach.
///
/// Nothing here renders a page: every read is Safari handing back what it already has, so
/// `safari_get_tab_text` returns the page as the person is seeing it and makes no network request
/// of its own. That is also why Safari has to be running.
///
/// The Apple events themselves live in the `SafariBridge` Objective-C target; see its
/// header for why they cannot live in Swift. Bookmarks and history live in
/// `SafariLibrary`. What stays here is the translation between the two and the tool
/// layer's own types — no policy, because policy is what the tests can reach through
/// `SafariStore`.
public struct BridgeSafariStore: SafariStore {
    public static let bundleIdentifier = "com.apple.Safari"

    public init() {}

    // MARK: Availability

    public func availability() -> SafariAvailability {
        guard
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier)
                != nil
        else { return .notInstalled }

        // "Not running" is checked before consent, and the order matters. Consent is
        // reported as pending until the first Apple event, and that event would launch
        // Safari — starting a browser on the owner's behalf is exactly the side effect
        // this server refuses to have. Answering `.notRunning` first keeps the refusal
        // ahead of the launch.
        guard SafariBridge.isSafariRunning else { return .notRunning }

        switch Self.automationPermission() {
        case OSStatus(errAEEventNotPermitted): return .automationDenied
        case OSStatus(errAEEventWouldRequireUserConsent): return .consentNotGranted
        case OSStatus(procNotFound): return .notRunning
        default: return .ready
        }
    }

    /// Asks TCC whether this process may drive Safari, **without sending a real event and
    /// without raising a dialog** (`askUserIfNeeded: false`). That is what lets
    /// `safari_status` be honest about permissions while reading no page at all.
    static func automationPermission() -> OSStatus {
        var target = AEAddressDesc()
        let identifier = Data(bundleIdentifier.utf8)
        let created = identifier.withUnsafeBytes { bytes in
            AECreateDesc(typeApplicationBundleID, bytes.baseAddress, bytes.count, &target)
        }
        guard created == noErr else { return OSStatus(created) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false)
    }

    public func libraryStatus() -> LibraryStatus { SafariLibrary.status() }

    /// The bridge's `NSError` as the tool layer's `ToolError`. `id` is the tab the call
    /// addressed, when it addressed one.
    ///
    /// A window or a tab that is no longer there is an ordinary outcome, not a fault: ids
    /// go stale every time a tab is closed. A refused Apple event is the Automation grant
    /// missing, reported as such rather than as an empty answer.
    static func toolError(for error: Error, id: TabID?) -> ToolError {
        let failure = error as NSError
        guard failure.domain == SafariBridgeErrorDomain else {
            return .storeFailure(failure.localizedDescription)
        }
        switch failure.code {
        case SafariBridgeError.windowNotFound.rawValue, SafariBridgeError.tabNotFound.rawValue:
            if let id { return .tabGone(id: id.encoded) }
        case SafariBridgeError.tabChanged.rawValue:
            if let id {
                return .tabChanged(
                    id: id.encoded, url: failure.userInfo[SafariBridgeCurrentURLKey] as? String ?? "")
            }
        case SafariBridgeError.safariNotRunning.rawValue:
            return .notAvailable(.notRunning)
        case SafariBridgeError.javaScriptRefused.rawValue:
            return .javascriptRefused(failure.localizedDescription)
        case SafariBridgeError.eventFailed.rawValue:
            let number = (failure.userInfo[SafariBridgeEventErrorNumberKey] as? NSNumber)?.intValue
            if number == Int(errAEEventNotPermitted) { return .notAvailable(.automationDenied) }
        default:
            break
        }
        return .storeFailure(failure.localizedDescription)
    }

    /// Runs one bridge call and maps what it throws.
    private func bridged<Result>(_ id: TabID? = nil, _ work: () throws -> Result) throws -> Result {
        do { return try work() } catch { throw Self.toolError(for: error, id: id) }
    }

    // MARK: Tabs

    public func windows() async throws -> [WindowInfo] {
        let raw = try bridged { try SafariBridge.windows() }
        return raw.compactMap { entry in
            guard let windowID = entry["id"] as? Int else { return nil }
            let currentIndex = entry["currentTabIndex"] as? Int ?? 0
            let tabs = (entry["tabs"] as? [[String: Any]] ?? []).compactMap {
                tab -> TabSummary? in
                guard let index = tab["index"] as? Int else { return nil }
                let url = tab["url"] as? String ?? ""
                return TabSummary(
                    id: TabID(windowID: windowID, index: index, url: url),
                    title: tab["name"] as? String ?? "",
                    url: url,
                    isCurrent: index == currentIndex)
            }
            return WindowInfo(
                id: windowID, title: entry["name"] as? String ?? "", tabs: tabs)
        }
    }

    public func tabSummary(_ id: TabID) async throws -> TabSummary {
        // Accepts whatever page is there: the caller compares the URL with the id itself.
        let raw = try read(id, includeText: false, includeSource: false) { _ in true }
        return TabSummary(
            id: id, title: raw["name"] as? String ?? "", url: raw["url"] as? String ?? "",
            // Which tab is frontmost is a property of the window listing, not of one tab,
            // and nothing that reads a single tab needs to know it.
            isCurrent: false)
    }

    public func tabContent(_ id: TabID, kind: TabContentKind) async throws -> TabContent {
        let raw = try read(id, includeText: kind == .text, includeSource: kind == .source) {
            id.matches(url: $0)
        }
        return TabContent(
            title: raw["name"] as? String ?? "",
            url: raw["url"] as? String ?? "",
            kind: kind,
            content: raw[kind.rawValue] as? String ?? "")
    }

    private func read(
        _ id: TabID, includeText: Bool, includeSource: Bool, matching: (String) -> Bool
    ) throws -> [String: Any] {
        try bridged(id) {
            try SafariBridge.tab(
                at: id.index, inWindow: id.windowID, includeText: includeText,
                includeSource: includeSource, matching: matching)
        }
    }

    public func openURL(_ url: String) async throws -> OpenedTab {
        let raw = try bridged { try SafariBridge.openURL(url) }
        let windowID = raw["windowId"] as? Int ?? 0
        let index = raw["index"] as? Int ?? 1
        let openedURL = raw["url"] as? String ?? url
        return OpenedTab(
            id: TabID(windowID: windowID, index: index, url: openedURL),
            title: raw["name"] as? String ?? "",
            url: openedURL)
    }

    public func closeTab(_ id: TabID) async throws -> TabSummary {
        let raw = try bridged(id) {
            try SafariBridge.closeTab(at: id.index, inWindow: id.windowID) { id.matches(url: $0) }
        }
        return TabSummary(
            id: id, title: raw["name"] as? String ?? "", url: raw["url"] as? String ?? "",
            isCurrent: false)
    }

    public func addReadingListItem(url: String, title: String?, previewText: String?)
        async throws
    {
        try bridged { try SafariBridge.addReadingListItem(url, title: title, previewText: previewText) }
    }

    public func runJavaScript(_ id: TabID, script: String) async throws -> JavaScriptResult {
        let raw = try bridged(id) {
            try SafariBridge.runJavaScript(
                script, inTabAt: id.index, inWindow: id.windowID) { id.matches(url: $0) }
        }
        return JavaScriptResult(id: id, result: Self.render(raw))
    }

    /// Safari coerces a script's return value to a Foundation type crossing the Apple
    /// event boundary — `NSString`, `NSNumber`, or an `NSArray`/`NSDictionary` of those for
    /// an object or array — and the bridge hands over `NSNull` when the script evaluated
    /// to nothing. Rendered as JSON where
    /// that is possible, because it is what the model already reads everywhere else in
    /// this response; `description` is the fallback for the rare value JSON cannot carry
    /// (Safari has never been observed to return one, but this must not crash if it did).
    static func render(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "(no value)" }
        if let string = value as? String { return string }
        // A JavaScript boolean arrives as an NSNumber; it reads as true or false, not 1 or 0.
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
            let data = try? JSONSerialization.data(
                withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]),
            let text = String(data: data, encoding: .utf8)
        {
            return text
        }
        return "\(value)"
    }

    // MARK: Library

    public func bookmarks() async throws -> [Bookmark] { try SafariLibrary.bookmarks() }

    public func history(query: String?, from: Date?, to: Date?, limit: Int, offset: Int)
        async throws -> HistoryPage
    {
        try SafariLibrary.history(query: query, from: from, to: to, limit: limit, offset: offset)
    }
}
