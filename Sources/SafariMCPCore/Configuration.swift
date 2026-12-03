import Foundation

/// Settings the person installing the extension can change.
///
/// This arrives as command-line arguments because that is how a Claude extension passes
/// `user_config`: the manifest substitutes `${user_config.key}` into `mcp_config.args`.
/// Parsing is hand-rolled rather than pulling in an argument-parsing package — the whole
/// surface is two on/off settings, and every dependency in this repo has to earn its place.
public struct Configuration: Sendable, Equatable {
    /// Whether `safari_get_tab_source` may return raw HTML. Off unless deliberately switched on.
    ///
    /// Not a preference — a boundary. Rendered text is what a question about a page
    /// actually needs; raw source additionally carries inline scripts, tracking markup
    /// and any token the page embedded in itself. Defaulting that to "on" would hand it
    /// over without anyone having decided to.
    public var allowsPageSource: Bool = false

    /// Whether `safari_run_javascript` may run at all. Off unless deliberately switched on.
    ///
    /// Not scoped by site — there is no allowlist here, by design: once this is on,
    /// `safari_run_javascript` runs in whatever tab it is given, the same as Safari's own `do
    /// JavaScript` does for a person driving it by hand. The boundary this flag draws is
    /// coarser than `allowsPageSource`'s — on or off for the whole capability — because
    /// there is no narrower boundary a whitelist here would actually enforce: the tab is
    /// chosen per call, not fixed at configuration time.
    public var allowsJavaScript: Bool = false

    public init() {}

    /// True when an argument is an unsubstituted manifest placeholder.
    ///
    /// Claude Desktop leaves `${user_config.key}` untouched when the person left that
    /// setting empty, so the literal text arrives as an argument. Taking it at face value
    /// is worse than ignoring it: `--allow-page-source ${user_config.allow_page_source}`
    /// would otherwise parse as neither yes nor no, which is harmless only because that
    /// flag falls back to its safer default either way. A future flag parsed as a number
    /// would have no such safe fallback and could stop the server from starting.
    static func isPlaceholder(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("${") && trimmed.hasSuffix("}")
    }

    /// Unknown flags are ignored rather than fatal. A server that will not launch is much
    /// harder to diagnose than one running on a default.
    public static func parse(_ arguments: [String]) -> Configuration {
        var configuration = Configuration()
        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            let value = index + 1 < arguments.count ? arguments[index + 1] : nil

            switch flag {
            case "--allow-page-source":
                // Only an explicit yes turns it on. A placeholder, a typo or an absent
                // value all leave the safer default in place.
                if let value, !isPlaceholder(value) {
                    configuration.allowsPageSource = ["true", "yes", "1"].contains(
                        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                }
                index += 2

            case "--allow-javascript":
                if let value, !isPlaceholder(value) {
                    configuration.allowsJavaScript = ["true", "yes", "1"].contains(
                        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                }
                index += 2

            default:
                index += 1
            }
        }
        return configuration
    }
}
