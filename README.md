<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-safari-mcp icon">
</p>

# apple-safari-mcp

A local MCP server, written in Swift, exposing the macOS **Safari** app to Claude through
Apple events. It ships as a Claude extension.

It gives Claude read access to the windows and tabs already open, the rendered text of a
page already on screen, and the bookmarks and history stored on disk — plus three narrow
writes: open a URL in a new tab, close a tab, and add a page to the Reading List. Two
more reach further and are off until switched on in the extension's settings: reading a
tab's raw HTML, and running JavaScript inside a tab.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `safari_status` | Checks whether Safari is running, whether this server may control it, and whether the bookmarks and history files on disk can be read. The last two are unrelated permissions: controlling Safari can be allowed while bookmarks and history stay blocked behind Full Disk Access. It opens no page and reads no tab. |
| `safari_list_tabs` | Lists the tabs open in Safari. A tab's id goes stale as soon as tabs move. |
| `safari_get_tab_text` | Reads the rendered text of one tab that is open in Safari: what the tab displays, not what a new request for its URL would return. No network request is made, so a page behind a login or a paywall reads as the person sees it. |
| `safari_get_tab_source` | Reads the raw HTML of one tab that is open in Safari, with the inline scripts, tracking markup and embedded tokens that the rendered text leaves out. SWITCHED OFF in this extension's settings — every call fails until it is turned on. |
| `safari_list_bookmarks` | Lists the saved bookmarks, or those of one folder, from ~/Library/Safari/Bookmarks.plist. The Reading List is a separate store and is not read. |
| `safari_search_history` | Finds the pages Safari has visited, from ~/Library/Safari/History.db, by text in the URL or the page title and within a date range. The history holds a page's URL, its title and when it was seen, not its text. |
| `safari_open_url` | Opens one http or https URL in a new tab of the frontmost Safari window. |
| `safari_close_tab` | Closes one open tab. It cannot be undone from here: the tab takes its scroll position, its back history and anything typed into the page with it. |
| `safari_add_to_reading_list` | Saves one http or https URL to Safari's Reading List, optionally with a title and a line of preview text. Safari cannot read the Reading List back, so a URL added twice is saved twice. |
| `safari_run_javascript` | Runs JavaScript inside one tab that is open in Safari, with the full access of the page's own script and in the session that tab holds, signed in or not: it can read whatever the page can read and do whatever a click on the page could do, such as submitting a form or following a link, which closing the tab does not undo. SWITCHED OFF in this extension's settings — every call fails until it is turned on. |

## Install

### Requirements

- macOS 15 or later
- Swift 6.0 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-safari-mcp.mcpb`. Then open `dist/apple-safari-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Grant the permissions

**Automation, first.** Open Safari — this server will not launch it for you. Call
`safari_status`, then a tab tool; macOS raises the Automation dialog on the first real
Apple event. Approve it, and the entry appears under:

```
System Settings → Privacy & Security → Automation → "apple-safari-mcp" → enable "Safari"
```

The binary is **its own privacy subject**: Claude Desktop launches MCP servers through
`Contents/Helpers/disclaimer`, which calls `responsibility_spawnattrs_setdisclaim`, so the
child cannot inherit Claude.app's permissions — and Claude.app declares no Apple-events
usage description anyway. Hence the `Info.plist` embedded at link time. If no dialog ever
appears:

```bash
otool -P extension/server/apple-safari-mcp | grep NSAppleEventsUsageDescription
```

**Full Disk Access, separately, only for `safari_list_bookmarks` and `safari_search_history`.** It has
no usage-description key and no dialog this server can raise — it is granted entirely by
hand:

```
System Settings → Privacy & Security → Full Disk Access → + →
~/Library/Application Support/Claude/Claude Extensions/
  <extension folder>/server/apple-safari-mcp
```

Restart Claude Desktop afterwards: the grant is resolved when the process starts.
Everything else — tabs, opening, closing, the Reading List — works without it.

**"Allow JavaScript from Apple Events", separately, only for `safari_run_javascript`.** This is
Safari's own developer setting, off by default on every Mac, and this server cannot flip
it — it is granted entirely by hand:

```
Safari → Settings → Advanced → turn on "Show features for web developers"
→ Develop menu → Allow JavaScript from Apple Events
```

Without it, `safari_run_javascript` fails and names this exact setting. Everything else works
without it — this is the one tool that needs it.

**"Allow remote automation and external agents" is not needed.** That checkbox, in the
same Developer settings, gates `safaridriver`: WebDriver testing and Safari's own MCP
server (`safaridriver --mcp`). This server uses Apple events instead, so leave it off
unless you want Apple's server for something else.

## Known limits

- **The Reading List cannot be read back.** Safari's scripting dictionary has no command
  for it, so `safari_add_to_reading_list` cannot report what is already saved and cannot tell a
  duplicate from a new item — the same URL added twice is accepted twice.
- **`safari_search_history` matches only the URL and the page title.** The text of a visited page
  is not stored anywhere in `History.db`; answering "what did that page say" needs the
  page open and `safari_get_tab_text`.
- **`safari_open_url` and `safari_add_to_reading_list` open only `http` and `https`.** `javascript:`,
  `file:` and `data:` are refused outright.
- **The exact wording `safari_run_javascript` reports when "Allow JavaScript from Apple Events"
  is off is unverified.** The bridge detects the refusal and surfaces whatever
  `SBApplication`'s `lastError` says, but the precise message has not been checked
  against a live Safari with that setting off. This is deliberate, not an oversight: the codebase must never touch the owner's own Safari
  during development.
- **Safari must already be running.** This server will not launch it — starting a browser
  is a visible side effect nobody asked for.
- **A long bookmark or history title or URL is shown clipped, and the rest cannot be read
  here.** Those listings clip each title, URL and folder path to a fixed width, with a
  notice before the rows, and no tool reads one of those rows in full. A tab's title and
  URL, by contrast, are read in full with `safari_get_tab_text`.

## Development

```bash
swift build
swift test
```

The tests run entirely against an in-memory fake (`FakeSafariStore`) with Safari
closed and no permission granted — see `CLAUDE.md`, whose hard rule is that this server
must never read the owner's real open tabs or disturb their Safari session.

Manual verification against a live Safari, and against real bookmarks and history, is the
owner's job.

## Licence

MIT.
