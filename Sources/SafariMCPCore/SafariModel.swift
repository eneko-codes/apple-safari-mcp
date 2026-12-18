import Foundation

public enum Address {
    public static func host(of url: String) -> String {
        guard let separator = url.range(of: "://") else { return "" }
        let afterScheme = url[separator.upperBound...]
        let authority = afterScheme.prefix { !"/?#".contains($0) }
        let withoutUser = authority.split(separator: "@", omittingEmptySubsequences: false).last.map(Substring.init) ?? authority
        if withoutUser.hasPrefix("[") {
            return withoutUser.dropFirst().prefix { $0 != "]" }.lowercased()
        }
        let withoutPort: Substring
        if let colon = withoutUser.lastIndex(of: ":"), withoutUser[withoutUser.index(after: colon)...].allSatisfy(\.isNumber) {
            withoutPort = withoutUser[..<colon]
        } else {
            withoutPort = withoutUser
        }
        return withoutPort.lowercased()
    }

    public static func scheme(of url: String) -> String {
        guard let colon = url.firstIndex(of: ":") else { return "" }
        return url[..<colon].lowercased()
    }

    public static func page(of url: String) -> String {
        let host = host(of: url)
        if !host.isEmpty { return host }
        let scheme = scheme(of: url)
        return scheme.isEmpty ? "" : scheme + ":"
    }
}

public struct TabID: Sendable, Equatable, Hashable {
    public let windowID: Int
    public let index: Int
    public let page: String

    public init(windowID: Int, index: Int, page: String) {
        self.windowID = windowID
        self.index = index
        self.page = page
    }

    public init(windowID: Int, index: Int, url: String) {
        self.init(windowID: windowID, index: index, page: Address.page(of: url))
    }

    public var text: String { "window-\(windowID)/tab-\(index)/\(page)" }

    public static let form = "window-1234/tab-3/example.com"

    public static func parse(_ raw: String) -> TabID? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[0].hasPrefix("window-"), parts[1].hasPrefix("tab-"),
            let windowID = Int(parts[0].dropFirst("window-".count)),
            let index = Int(parts[1].dropFirst("tab-".count)), windowID >= 1, index >= 1
        else { return nil }
        return TabID(windowID: windowID, index: index, page: parts.count == 3 ? String(parts[2]).lowercased() : "")
    }

    public func matches(url: String) -> Bool {
        page == Address.page(of: url)
    }
}

public struct ApplicationRecord: Sendable, Equatable {
    public let name: String
    public let version: String
    public let frontmost: Bool

    public init(name: String, version: String, frontmost: Bool) {
        self.name = name
        self.version = version
        self.frontmost = frontmost
    }
}

public struct TabSummary: Sendable, Equatable {
    public let id: TabID
    public let name: String
    public let url: String
    public let visible: Bool

    public init(id: TabID, name: String, url: String, visible: Bool) {
        self.id = id
        self.name = name
        self.url = url
        self.visible = visible
    }

    public var presentName: String { name.isEmpty ? url : name }
}

public struct WindowBounds: Sendable, Equatable {
    public let left: Int
    public let top: Int
    public let right: Int
    public let bottom: Int

    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var rectangle: [Int] { [left, top, right, bottom] }
}

public struct WindowRecord: Sendable, Equatable {
    public let id: Int
    public let name: String
    public let index: Int
    public let bounds: WindowBounds
    public let closeable: Bool
    public let miniaturizable: Bool
    public let miniaturized: Bool
    public let resizable: Bool
    public let visible: Bool
    public let zoomable: Bool
    public let zoomed: Bool
    public let currentTabIndex: Int
    public let tabs: [TabSummary]

    public init(
        id: Int, name: String, index: Int, bounds: WindowBounds, closeable: Bool = true,
        miniaturizable: Bool = true, miniaturized: Bool = false, resizable: Bool = true,
        visible: Bool = true, zoomable: Bool = true, zoomed: Bool = false, currentTabIndex: Int,
        tabs: [TabSummary]
    ) {
        self.id = id
        self.name = name
        self.index = index
        self.bounds = bounds
        self.closeable = closeable
        self.miniaturizable = miniaturizable
        self.miniaturized = miniaturized
        self.resizable = resizable
        self.visible = visible
        self.zoomable = zoomable
        self.zoomed = zoomed
        self.currentTabIndex = currentTabIndex
        self.tabs = tabs
    }

    public var currentTab: TabSummary? { tabs.first { $0.id.index == currentTabIndex } }

    public var presentName: String { name.isEmpty ? (currentTab?.url ?? "") : name }
}

public struct WindowChanges: Sendable, Equatable {
    public var bounds: WindowBounds?
    public var index: Int?
    public var miniaturized: Bool?
    public var visible: Bool?
    public var zoomed: Bool?
    public var currentTab: TabID?

    public init() {}

    public var isEmpty: Bool {
        bounds == nil && index == nil && miniaturized == nil && visible == nil && zoomed == nil
            && currentTab == nil
    }

    public func notApplied(in window: WindowRecord) -> [String] {
        var names: [String] = []
        if let bounds, bounds != window.bounds { names.append("bounds") }
        if let miniaturized, miniaturized != window.miniaturized { names.append("miniaturized") }
        if let visible, visible != window.visible { names.append("visible") }
        if let zoomed, zoomed != window.zoomed { names.append("zoomed") }
        if let currentTab, currentTab.index != window.currentTabIndex { names.append("currentTab") }
        return names
    }
}

public enum TabContentKind: String, Sendable {
    case text
    case source
}

public struct TabContent: Sendable, Equatable {
    public let name: String
    public let url: String
    public let kind: TabContentKind
    public let content: String

    public init(name: String, url: String, kind: TabContentKind, content: String) {
        self.name = name
        self.url = url
        self.kind = kind
        self.content = content
    }
}

public struct JavaScriptResult: Sendable, Equatable {
    public let id: TabID
    public let result: String

    public init(id: TabID, result: String) {
        self.id = id
        self.result = result
    }
}

public enum PrintErrorHandling: String, Sendable, CaseIterable {
    case standard
    case detailed
}

public struct PrintSettings: Sendable, Equatable {
    public var copies: Int?
    public var collating: Bool?
    public var startingPage: Int?
    public var endingPage: Int?
    public var pagesAcross: Int?
    public var pagesDown: Int?
    public var requestedPrintTime: Date?
    public var errorHandling: PrintErrorHandling?
    public var faxNumber: String?
    public var targetPrinter: String?

    public init() {}
}
