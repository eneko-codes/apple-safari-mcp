# CLAUDE.md

## Data

Reading a real tab is reading the owner's screen, and every write tool acts on a session they are in the middle of using. Tests run against fakes with invented pages, and no Apple event is sent to Safari to test.

## Apple technology

Safari exposes no framework for its tabs, so they are Apple events built and sent by this server in Swift, never through Scripting Bridge, which turned a refused read into an empty value and raised Objective-C exceptions that Swift cannot catch. `scripts/check-no-scripting-bridge.sh` fails on any use of it, and `pack.sh` and `NoScriptingBridgeTests` run it. `sdef /Applications/Safari.app` is the authority for names and codes, and `SdefTests` compares every code used with it.

`SafariTerms` (`SafariDictionary.swift`) holds every class, property, command and enumerator code, `SystemSafariConnection` sends one event and checks its error number, `SafariSession` reads and sets properties, and `EventSafariStore` is the store behind `SafariStore`. A failed read is `ToolError.readFailed` with the property and the number; only the missing value type `msng` is empty. A property of an object property is never chained: the object is resolved with `get` and then read. A property of many objects is one event and an absent value keeps its position. No range of elements is used. State read right after a command is read again for up to three seconds until it is the expected one, and `ToolError.didNotSettle` claims none when it never is.

## Native surface not used

- Hidden commands: `sync all plist to disk`, `dispatch message to extension`, `show extensions preferences`, `show privacy report`, `show credit card settings`, and the tab `pid`.
- The window's `document` is its current tab's; `open`, `save`, `quit`, `duplicate`, `move`, `exists` and `count` are not used as tools.
- Reading List, bookmarks and history cannot be read: the dictionary has no command and the files are private. SafariServices is for Safari app extensions, and `SSReadingList` does not exist on macOS.

## Names and ids

- **A tab id is `window-<id>/tab-<position>/<page>`** (`TabID`). Safari gives a tab no identifier, so the id is where the tab is plus the host of its page, or `scheme:` for a page with no host (`file:`, `about:`) and nothing for a tab with no address. `EventSafariStore.locate` reads the address at that position and refuses the call when the page there is on another host, before it sends anything. Keep that check.
- **`expected_name` is the page title, or the address when there is none** (`TabSummary.presentName`), and for a window the title of its current tab or that tab's address (`WindowRecord.presentName`). A tool that closes, runs, emails, prints or navigates reads the present name through the store first and refuses with both names. The confirmation check comes first, before any read.
- **The log names a tab by its title, or its host when it has none** (`SafariTools.object`), with the tab id as identifier. An address with its path and query is never an object name, and neither a script, a search text nor a result is, because `CallRecord` takes names from `expected_name` and from the objects a tool returns only.
- **Opening an address asks for no `confirm`**: it is ordinary browsing, and `unconfirmedBecause` says so for each tool that does it. They declare `openWorldHint`, name the address in the receipt and are logged. Only `http` and `https` are accepted (`Arguments.scriptSafeURL`), `javascript:` in any form included.
- **A script's answer is of any type, including none.** `do JavaScript` answering the missing value is the result `(no value)`; any failure of the event is `ToolError.javascriptRefused` with its number and Safari's words, because a script that throws and a refused event cannot be told apart. Never turn the second into the first.

## Limits

Sizes are constants in `ToolCatalog`, and the schemas, descriptions and instructions quote them by interpolation. `ToolCatalog.eventTimeoutSeconds` is Safari's own wait for one Apple event and `ToolCatalog.callDeadline` is the whole call's. A script's result cannot be read twice, so `safari_run_javascript` cuts it with the standard's sentence for that and has no offset.
