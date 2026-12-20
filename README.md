# apple-safari-mcp

A local MCP server, written in Swift, that lets Claude read and control the windows and tabs open in the macOS **Safari** app through its scripting dictionary. It builds and sends Apple events itself, with no Scripting Bridge and no Objective-C, and it ships as a Claude extension.

It uses only what Safari's dictionary offers, with the dictionary's own names: windows (`id`, `name`, `index`, `bounds`, `currentTab` and the rest), tabs (`name`, `URL`, `index`, `visible`, `text`, `source`) and the commands `do JavaScript`, `search the web`, `email contents`, `show bookmarks`, `add reading list item`, `print`, `make` and `close`. It reads no file of Safari's: bookmarks and history have no interface, so they are not here.

Not affiliated with or endorsed by Apple Inc.

## Names

A window is named by the title of its current tab, and a tab by its page title and its address. A tab id reads `window-1234/tab-3/example.com`: the window id, the tab's position in that window and the host of its page, and a call is refused when the page at that position is on another host. Closing, running a script, navigating, emailing and printing take `expected_name`, the name the caller believes the object has: the page title, or the address when the page has none, and for a window the name of its current tab. The call reads the present name first, and when it differs it changes nothing and answers with both names; letter case and surrounding spaces are ignored. Every receipt names the tab or the window it concerns.

## Tools

What may be used is decided by the permission switch of each tool in Claude's settings.

| Tool | What it does |
|---|---|
| `safari_status` | Reports whether Safari is installed and running, whether this server may control it, and the application's name, version and frontmost. Opens no page and raises no dialog. |
| `safari_list_windows` | Lists the browser windows, frontmost first, with name, bounds, state and the tab each shows, a page at a time. |
| `safari_update_window` | Sets a window's bounds, position, minimized, visible or zoomed state, or the tab it shows. |
| `safari_close_window` | Closes a window and every tab in it. Requires `expected_name` and `confirm=true`. |
| `safari_list_tabs` | Lists the open tabs a page at a time with window, position, page title, address, visible and the tab id. |
| `safari_get_tab_text` | Returns the rendered text of a tab already open, as the person sees it, one window of characters per call. |
| `safari_get_tab_source` | Returns the raw HTML of a tab already open, one window of characters per call. |
| `safari_create_tab` | Makes a new tab in a window, optionally loading an http or https address. |
| `safari_create_document` | Makes a new window, optionally loading an http or https address. |
| `safari_update_tab` | Navigates an open tab to an http or https address and names the page it leaves. Requires `expected_name`. |
| `safari_close_tab` | Closes one open tab. Requires `expected_name` and `confirm=true`. |
| `safari_run_javascript` | Runs JavaScript inside a tab already open and returns what it evaluated to, with the tab it ran in. Requires `expected_name` and `confirm=true`. |
| `safari_search_the_web` | Searches the web with Safari's search provider. With a tab, the results replace that tab's page and `expected_name` is required. |
| `safari_send_tab_contents` | Hands the contents of an open tab to Mail, which may send them as an email. Requires `expected_name` and `confirm=true`. |
| `safari_show_bookmarks` | Opens Safari's bookmarks view on the person's screen. Returns no data. |
| `safari_add_reading_list_item` | Saves an http or https address to the Reading List, optionally with a title and preview text. |
| `safari_print_document` | Prints the page a window shows, with Safari's print dialog by default. Requires `expected_name`; printing without the dialog or to a fax number also requires `confirm=true`. |

A tab or window made with an address, or navigated to one, reports the title and address Safari shows at that moment and says the page may still be loading, so the caller reads the tab again to check it is the page intended.

Opening an address, in a new tab, a new window, a navigation, a search or the Reading List, sends a request to it and can carry data in the address. That is ordinary browsing and asks for no `confirm`: the tools declare themselves open-world, name the address in the receipt, and every call is logged. Every tool that takes an address accepts only `http` and `https` and refuses anything else, `javascript:` (which would be `do JavaScript` by another route) and `file:` included; write `http://localhost:3000`, not `localhost:3000`. `safari_run_javascript` is not bound by this limit.

## What it reaches

The server runs inside the App Sandbox with the entitlements in `Resources/entitlements.plist`: it may send Apple events to Safari and to no other app, and it may write its log folder. It reads and writes no other file and has no network access.

macOS asks once, the first time a tool sends Safari an Apple event, whether the server may control Safari. The answer is under System Settings → Privacy & Security → Automation → `apple-safari-mcp` → Safari. `safari_status` never raises the dialog.

`safari_run_javascript` also needs Safari's own setting "Allow JavaScript from Apple Events", which Safari shows in its Develop menu (Safari → Settings → Advanced → "Show features for web developers"). This server cannot read or change that setting.

## Log

Every call of every tool is logged, reads included, to `~/Library/Logs/codes.eneko.mcp/apple-safari-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the tool, its effect and the kind of object, the name and identifier of each tab or window it touched (the page title and, in the tab id, the host), how many there were, the outcome, the kind of error and the duration. A call that closes, runs a script, emails or prints is written once before it acts and once after. A line never holds a script, a search text, an address with its path and query, a page's text or a result.

## Install

### Requirements

- macOS 27 or later
- Swift 6.0 or later
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission again.

### Build and install

Releases carry the source only, so you build the package yourself. Run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it (set `MCPB_SIGN_IDENTITY` to a certificate of your own to keep permissions across rebuilds), checks that it runs inside its sandbox and that every tool is described and declared, takes Safari's icon from the app installed on this Mac and writes `dist/apple-safari-mcp.mcpb`. Open it with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

```bash
swift build
swift test
```

The tests run against in-memory fakes with Safari closed and no permission granted.

## Known limits

- **Bookmarks, history and the Reading List cannot be read.** Safari's dictionary has no command for them. `safari_add_reading_list_item` cannot tell a duplicate from a new item, and `safari_show_bookmarks` only opens the view.
- **Safari must already be running.** This server never launches it.
- **A tab has no identifier of its own.** Its id is its window, its position and the host of its page, so two pages on one host cannot be told apart by the id alone: `expected_name` is what names the page. A tab that is still loading can change its host, which makes its id stale.
- **Run against Safari 27.3**, in a window made for it with example pages: making a window and tabs, reading text and source, navigating, a web search, JavaScript that returns a value, nothing or fails, closing a tab and the window, and the refusal of a stale tab id and of a `javascript:` address.
- **Not run against Safari:** the tab id made of the host, `expected_name` and the receipts that name the page, which are tested only against a fake; `safari_send_tab_contents` (whether Mail sends or leaves a draft); `safari_print_document`; `safari_add_reading_list_item`; `safari_show_bookmarks`; `safari_search_the_web` without a tab (which page the results replace); the error Safari gives when "Allow JavaScript from Apple Events" is off; and the log written by the signed extension that Claude launches.
- **A script that stops on an error looks like one that returns nothing.** Safari answers both with no value and no error number. To tell them apart, catch the error inside the script and return it.
- **A window can refuse a change without an error.** Setting `zoomed` to false was accepted and read back unchanged; the result names the property.
- **State read right after a command can be the previous one.** After making a tab or a window, navigating a tab or changing a window, Safari is read again for up to three seconds until it shows the expected state. When it never does, the result says that Safari still reported the earlier state and claims none.
- **When the hand-off of a page to Mail fails** the error says that the page may nevertheless have been sent and where to check, because a failed event does not prove that nothing was sent.

## Licence

MIT.
