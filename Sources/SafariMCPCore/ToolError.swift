import Foundation

public enum ConfirmedAction: Sendable, Equatable {
    case closeTab
    case closeWindow
    case doJavaScript
    case emailContents
    case print
}

public enum ToolError: Error, Equatable {
    case notAvailable(SafariAvailability)
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case badDate(argument: String, value: String)
    case badIdentifier(String)
    case tabGone(id: String)
    case tabChanged(id: String, url: String)
    case nameMismatch(kind: String, expected: String, present: String)
    case windowGone(id: Int)
    case javascriptURL(argument: String)
    case unsupportedScheme(argument: String, scheme: String)
    case nothingToChange(allowed: [String])
    case confirmationRequired(ConfirmedAction)
    case javascriptRefused(String)
    case storeFailure(String)
    case readFailed(property: String, number: Int, detail: String?)
    case didNotSettle(action: String, seconds: Int)
    case mailMayHaveBeenSent(number: Int?, detail: String?)
    case unknownArgument(name: String, others: Int, allowed: [String])
    case unknownTool(String)
    case timedOut(seconds: Int, changes: Bool)
    case eventTimedOut(seconds: Int, changes: Bool)

    static func effect(changes: Bool) -> String {
        changes
            ? """
                The change may still have been made: look before sending it again. \
                safari_list_windows and safari_list_tabs show what is open; the Reading \
                List, a printed page, a sent message and what a script did inside a page \
                cannot be read back from here.
                """
            : "This call only reads, so nothing was changed. Ask for less: safari_list_tabs takes window, and both lists take a smaller limit."
    }

    static let stuckHint = """
        Safari may be waiting on something that is not answering, such as a dialog or \
        a page that is still loading. safari_status says whether the server still \
        answers at all.
        """

    static func clipped(_ detail: String) -> String {
        detail.count > ToolCatalog.failureDetailWidth
            ? String(detail.prefix(ToolCatalog.failureDetailWidth)) + "…" : detail
    }

    public var message: String {
        switch self {
        case .notAvailable(let state):
            return Self.availabilityMessage(state)

        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .badArgument(let name, let reason):
            return "Argument '\(ToolStandard.echo(name))' is not valid: \(reason)"

        case .unknownArgument(let name, let others, let allowed):
            let more = others > 0 ? " (and \(others) more)" : ""
            let list =
                allowed.isEmpty
                ? "This tool takes no arguments."
                : "The arguments it takes are: " + allowed.joined(separator: ", ") + "."
            return "'\(ToolStandard.echo(name))'\(more) is not an argument of this tool. \(list)"

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .timedOut(let seconds, let changes):
            return """
                The call did not finish within \(seconds) seconds and was abandoned. \(Self.effect(changes: changes))

                \(Self.stuckHint)
                """

        case .eventTimedOut(let seconds, let changes):
            return """
                Safari did not answer one Apple event within \(seconds) seconds. \(Self.effect(changes: changes))

                \(Self.stuckHint)
                """

        case .badDate(let argument, let value):
            return """
                Argument '\(argument)' is not a date this server accepts: '\(ToolStandard.echo(value))'

                Use 2026-08-12, 2026-08-12T09:00, or 2026-08-12T09:00:00+02:00.
                """

        case .badIdentifier(let raw):
            return """
                '\(ToolStandard.echo(raw))' is not a tab id.

                A tab id reads \(TabID.form): the window id, the tab's position in that window \
                and the host of its page, as safari_list_tabs gives it.
                """

        case .tabGone(let id):
            return """
                No open tab answers to id '\(ToolStandard.echo(id))'.

                The window was closed, or the tab was: a tab id names a position in a window, \
                and there is nothing at that position any more. Run safari_list_tabs again to \
                see what is open.
                """

        case .tabChanged(let id, let url):
            return """
                The tab id '\(ToolStandard.echo(id))' no longer points at the page it was made for.

                What is at that position now:
                  \(ToolStandard.echo(url))

                Either the tabs were reordered, or that tab navigated to another host. Nothing \
                was read, changed or closed. Run safari_list_tabs again and use the id it \
                gives now.
                """

        case .windowGone(let id):
            return """
                Safari has no browser window with id \(id).

                It was closed, or it is not a browser window. Run safari_list_windows again to \
                see the windows that exist.
                """

        case .javascriptURL(let argument):
            return """
                Argument '\(argument)' is a javascript: URL, which this server never passes to Safari.

                A javascript: URL is the do JavaScript command reached by another route: it \
                runs inside whatever page is loaded. safari_run_javascript is the one tool that \
                runs a script, in a tab it names and with confirm=true. Only http and https URLs \
                are accepted.
                """

        case .unsupportedScheme(let argument, let scheme):
            return """
                Argument '\(argument)' has the scheme '\(ToolStandard.echo(scheme))', and this server only passes http and https URLs to Safari.

                A file: page read back with safari_get_tab_text would go around the folder limits of \
                the Files server, and data:, about: and custom schemes are not pages anybody asked to \
                visit. A host and port such as localhost:3000 is read as a scheme: write \
                http://localhost:3000.
                """

        case .nameMismatch(let kind, let expected, let present):
            return """
                The \(kind) is named '\(Self.clipped(present))', not '\(ToolStandard.echo(expected))'. Nothing was changed.

                expected_name is compared ignoring letter case and surrounding spaces. It is the page title, or the address when the page has no title. If the id is the one meant, pass the name shown here; if not, look for the right one again with safari_list_tabs or safari_list_windows.
                """

        case .nothingToChange(let allowed):
            return "Nothing to change: pass at least one of " + allowed.joined(separator: ", ") + "."

        case .confirmationRequired(.closeTab):
            return """
                Closing a tab requires confirm=true.

                A closed tab cannot be reopened from here: it takes its scroll position, its \
                form state and its back history with it. Show the person which tab you mean, \
                then call again with confirm=true.
                """

        case .confirmationRequired(.closeWindow):
            return """
                Closing a window requires confirm=true.

                A closed window takes every tab in it, with their scroll positions, form state \
                and back history, and cannot be reopened from here. Show the person which \
                window you mean, then call again with confirm=true.
                """

        case .confirmationRequired(.doJavaScript):
            return """
                Running a script requires confirm=true.

                The script runs with the page's own access, in the session that tab holds, and \
                what it does there, such as submitting a form, cannot be undone from here. Show \
                the person the script and the tab it will run in, then call again with \
                confirm=true.
                """

        case .confirmationRequired(.emailContents):
            return """
                Sending a tab's contents requires confirm=true.

                Safari hands the page to Mail, which may send it as an email in the person's name, and nothing here can recall it. Show \
                the person which tab you mean, then call again with confirm=true.
                """

        case .confirmationRequired(.print):
            return """
                Printing without the print dialog, or to a fax number, requires confirm=true.

                Safari prints at once and nothing here can stop the paper. Show the person the \
                window and the settings, then call again with confirm=true, or leave printDialog \
                at its default of true so that the person decides in Safari's dialog.
                """

        case .javascriptRefused(let detail):
            return """
                Safari did not run the script: \(Self.clipped(detail))

                Safari answered the event with an error, and the cause was not identified. do JavaScript needs Safari's setting "Allow JavaScript from Apple Events" (Develop menu, which Safari → Settings → Advanced → "Show features for web developers" shows); this server cannot read that setting. A script that throws is reported by Safari as a script that returned nothing, not as this error.
                """

        case .storeFailure(let detail):
            return "Safari returned an error: \(Self.clipped(detail))"

        case .readFailed(let property, let number, let detail):
            let reason = detail.map { ": \(Self.clipped($0))" } ?? ""
            return """
                Safari did not give '\(ToolStandard.echo(property))' (Apple event error \(number))\(reason)

                This is a failed read, not an empty value.
                """

        case .didNotSettle(let action, let seconds):
            return """
                \(action) Safari did not show the expected state within \(seconds) seconds, so no state is claimed here.

                The action may still complete: look with safari_list_windows or safari_list_tabs before repeating it.
                """

        case .mailMayHaveBeenSent(let number, let detail):
            let reason = detail.map { ": \(Self.clipped($0))" } ?? ""
            let answer =
                number.map { "Safari answered the email request with error \($0)\(reason)" }
                ?? "Safari did not answer the email request in time."
            return """
                \(answer)

                The page may nevertheless have been handed to Mail, and may have been sent. Check Mail's Drafts, Outbox and Sent mailboxes before trying again, and never send it twice.
                """
        }
    }

    static func availabilityMessage(_ state: SafariAvailability) -> String {
        switch state {
        case .ready:
            return "Safari is running and automation is permitted."

        case .notInstalled:
            return "Safari is not installed on this Mac, so there is nothing to control."

        case .notRunning:
            return """
                Safari is not running.

                This server never launches it. If the tool workspace_open_application is available, call it with bundleIdentifier com.apple.Safari and repeat this call; otherwise ask the person to open Safari.
                """

        case .automationDenied:
            return """
                Permission to control Safari is denied.

                Turn on "Safari" under "apple-safari-mcp" in System Settings → Privacy & Security → Automation, then repeat the call.
                """

        case .consentNotGranted:
            return """
                macOS has not asked yet whether this server may control Safari.

                It asks the first time this server sends Safari an Apple event. Call a tool other than safari_status and answer the dialog "apple-safari-mcp wants to control Safari".
                """
        }
    }
}
