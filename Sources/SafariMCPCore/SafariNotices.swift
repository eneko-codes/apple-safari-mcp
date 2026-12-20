import Foundation

extension Notice {
    public static func loading(requested url: String) -> String {
        "Requested \(ToolStandard.echo(url)). The title and address below are what Safari reports now; the page may still be loading or may redirect, and then both change and the tab id goes stale. Read the tab again with safari_list_tabs and check that its title and address are the page intended."
    }

    public static let noScriptValue =
        "No value came back: the script returned nothing, stopped on an error of its own, or used `return` outside a function, and Safari reports none of these. Wrap the script as (function(){ … })() to return a value."
}
