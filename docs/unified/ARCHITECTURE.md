# Unified GestureHub: architecture

Status: design, 2026-12-23, revised after the independent review ([REVIEW.md](REVIEW.md)) and the audit of what agents can learn ([KNOWLEDGE.md](KNOWLEDGE.md)). [DECISIONS.md](DECISIONS.md) gives the reasons and evidence. [PLAN.md](PLAN.md) gives the stages and checks.

One repository, one Swift package, one app (`GestureHub.app`), one background process, one MCP server and one CLI. The simulator, Mac and browser areas share a small base and never import each other.

## Targets

Arrows point down only. An area may import the base and its own targets, nothing else.

| Layer | Targets | Comes from |
| --- | --- | --- |
| Top | `GestureHub` (app), `gesturectl` (CLI), `HubServer` (socket, areas, MCP list) | GestureHub, `gesturectl`; `HubServer` is new |
| Panels | `SimulatorPanel`, `MacPanel`, `BrowserPanel` | GestureHub views; the mac-cu menu; BrowserHub `BrowserHub`, `MenuDesign`, `ABPortal` |
| Simulator area | `SimBridge`, `GestureCore`, `SimulatorEngine`, `SimulatorCoordination`, `SimulatorTurbo`, `PhysicalDeviceKit`, `WebInspectorKit`, `GestureAutomationServer`, `GestureKit`, `SimulatorStageUI`, `ViewInspector`, `GestureStageKit` | GestureKit, GestureStageKit; names unchanged |
| Mac area | `MacControl`: accessibility, act, focus, tutor, companion publisher, and the browser tool of the old `mac-cu` name | mac-pilot `mac-cu-src` without `main.swift`, `focus-overlay.swift` |
| Browser area | `BrowserKit`, `ABCore`, `ABProtocol`, `ABSystem`, `ABCDP`, `ABChromium`, `ABDaemon`, `ABClient`, `ABWebKit`, `ABTUI`, `AutomatedChromeCLI`, `HubDaemon`, `HubRemote`, `ABRemote` | BrowserHub; names unchanged |
| Base | `HubCore`: connection, identity, liveness, resource coordinator, permission gate | `AgentIdentity`, `ProcessLiveness`, `CoordinationQueue`, `QueueCoordination` |
| | `HubInput`: the only code that posts CGEvents; event tag, takeover monitor, keyboard layout | mac-cu `InputSafety`, `KeyboardLayout`; BrowserKit `AppleEventsInput.post` |
| | `HubIPC`: UNIX socket client and server, peer check, framing, WebSocket client | mac-cu and BrowserKit sockets, `ABTransport`, ABCDP WebSocket code |
| | `HubCatalog`: entry types, parser, help, search. Foundation only | new |
| | `HubMCP`, `HubCLI`, `HubApproval` (RemoteSudo client) | new; `SecurityBroker`, `RemoteSudoSocket`, `RemoteSudoWire` |
| | `TerminalUI`, `TerminalDriver`, `Swiftail` with its 11 dependencies; `SwiftailCertificates`, `SwiftailLoopback`, `SwiftailPairing` for the upstream tests only, in no product | TerminalUI, Swiftail |

- Layout: `Sources/<target>` and `Tests/<target>` at the root, one flat level. `MacControl` keeps its folder under `MacPilot/` until stage 10. A moved file therefore keeps the path it has in its source repository, apart from the prefix `MacPilot/`.
- Each area keeps its catalog entries in a folder `Catalog/` of its own target: `GestureAutomationServer`, `MacControl`, `BrowserKit`. The files in it import only `HubCatalog` and value types, so a client can read them without loading a simulator framework.
- `ABTransport` disappears into `HubIPC` in stage 6a. `ABFixtureServer` and `ab-fake-browser` stay test-only.
- `BrowserHubMobile` lives in `Apps/` and links three root products: `ABRemote`, `Swiftail` and `SwiftailBase`.
- SensorReplay stays a separate package. Users embed it in their own apps, and GestureHub does not depend on it.
- `scripts/check-layers.py` reads the package description and every `import`, and fails on an arrow that is not in this table.

### Files that are not Swift targets

[FILES.md](FILES.md) gives the place and the stage of each one. It is the only such table.

## Process

```text
agent ── stdio ── gesturectl mcp ─┐
agent ── stdio ── mac-cu ─────────┼─ hub.sock ─ GestureHub.app ─┬─ HubServer: connections, coordinator, areas
agent ── stdio ── browserctl mcp ─┘    (menu bar or windows)    ├─ helper per leased device (agent input, CoreDevice)
                                                                ├─ native host (browserctl or mac-cu link) ─ Chrome extension
                                                                ├─ Chromium (own process), WKWebView (own web process)
                                                                └─ Simulator, Mac and Browser windows
```

- `gesturectl` is one binary. `mac-cu` and `browserctl` are links to it in `Contents/MacOS`. The name it is started with selects the command set. A process that starts itself again passes `--as <name>`, because the resolved path loses the link name.
- MCP sessions use `hub.sock`, and so do one-shot Mac and browser commands. One-shot simulator commands run in their own process, as today, and take turns through `registry.json`.
- The server that the client starts under its own name lists all three areas before the app runs, and also while it runs simulator calls itself. The list comes from one builder, `HostedList`, which the app, the client and the server of the agent test share. The app opens a Mac session, a browser worker and `SimulatorHub` only at the first call that needs one, and the end of one of them does not end the connection.
- The client starts the app with `--menubar` when no socket answers. The app makes every call that needs a macOS permission.
- Outside the app (Homebrew formula, CI), with `--no-app` or with `--areas simulator`, `gesturectl mcp` lists the simulator tools and `help` alone, and a search without a hit says how to get the other tools. In the first two cases the simulator area runs in its own process.

### Hello and versions

The first message on `hub.sock` carries the protocol version, the app version, the catalog version, the started-as name, the agent identity, the working directory, `GESTUREHUB_BUILD_ROOTS`, and the browser home that the client expects.

| Case | What happens |
| --- | --- |
| Client file was replaced by an update | The client starts the new file with `execv` when no call is open. It passes its connection ID and tokens through an inherited descriptor, not through arguments or environment |
| App is older, or runs without `hub.sock` (2.3.0), and has no window open | The client asks it to quit and starts the new one |
| The same, but a window is open | The app stays. Simulator calls run in the client's process; Mac and browser calls answer "quit and reopen GestureHub" |
| Client is older than the app | The app serves the older protocol version, or answers with the reason |

**The process that runs a call also describes it.** A connected client asks the app for the tool list of its name. Before a connection, and only for `initialize`, `tools/list` and `help`, it answers from its own copy. If the app then has another list, it sends `notifications/tools/list_changed`; whether each agent follows that message is not verified, so correctness does not depend on it: `help` always goes to the process that runs the calls, and a call that the app does not have is refused with both versions. When the client runs simulator calls itself, because an old app has a window open, it describes them, and `help` reports the Mac and browser actions as "not now" with the true reason and its cure: an older app is running, another copy is open, or none is connected. A call to one of them gets the same text and does nothing. A call that was sent and lost is never sent again.

**Return to the app.** A client that serves simulator calls itself looks for a running, verified app before a call, at most once in 5 s. It never starts the app for this. Only a Welcome with `refusedTokens`, which can be empty, supports the return. The client then gives up its markers, sends a second Hello with `handoff: true` and its tokens, and sends `notifications/tools/list_changed` before the first call that the app runs. It does not return while it holds a physical-device allowance, an input that was not lifted, or a job of the library in its list.

`hub.sock` is mode 0600. The server checks the user, then the peer's code signature from its audit token. Only the `gesturectl` of the same bundle, or of the same team, may use the Mac and browser areas.

**One-shot options of `mac-cu`.** After the peer check and only with a `mac-cu` hello, the client may send `{"jsonrpc":"2.0","id":1,"method":"mac-cu/control","params":{"word":"--mode","arguments":[]}}` in the same framed protocol. The result has the integer `exit` and the strings `stdout` and `stderr`. The set of words and argument shapes is closed; other requests get -32602. The method never comes in over MCP: the `mac-cu` stdio reader rejects it before the socket, also with escaped names, and ignores it without an id. Hello, Welcome and `HubReply` have no new fields. An app without the method leads to a reopen instruction and a nonzero exit. The client answers `initialize` and `tools/list` from its own compatible contract, but it never runs a Mac tool itself.

**Quit of the app.** While a session of either area is open or closing, the app answers `terminateLater`, ends the sessions beside the main thread and replies once, after 5 s at the latest. A connection that arrives during that time waits for the end and then gets a new session.

### Host files named by a simulator call

The client makes relative paths absolute with its own working directory. When a path is in Desktop, Documents, Downloads, iCloud Drive, or on a removable or network volume, the client runs that one call in its own process with its own lease, in its turn. The agent's file permission applies, as today, and GestureHub shows no folder prompt.

### Connections own things

Every accepted connection gets a `ConnectionID`. For the HTTP server, one owner header is one `ConnectionID` until the web hub stops; there is no idle limit.

| Owned by | Things | Ends with |
| --- | --- | --- |
| Connection | device leases taken over MCP, queue tickets, Mac element refs and snapshots, app approvals, focus chain, tutor, physical-device selection with its time and purpose, target binding, the record of which page this caller read | end of the connection |
| App listener | Per-UUID approval and signed XCTest process. Release and MCP EOF detach. A warm `xctest_start` activates the requested bundle and invalidates stale target bindings. | The approval ends with an explicit `release` with `revoke:true` or with the stop action in the menus; `physical-devices.json` in the state folder keeps it across app restarts. The app reads it after it has the lock of `hub.sock` and stops writing it before it gives the lock up, so an app that starts while another one quits never brings a revoked approval back. The file also has the revoked devices (UUID and hardware identifier). Every selection of one is refused until the person allows it again in the menus of the app or `undo_revoke:true`. `RealDevicesModel` reads `PhysicalDeviceHost.uses()` for these menus in the same process, without a tool or a socket. A file that cannot be read is not an empty one: the app answers `unavailable` and leaves it as it is. App quit ends selections and the runner. `xctest_stop`, transport loss, the latest end that a connection stated for the device, and 86400 s of test time end only the runner. |
| Token | leases from `lease acquire` and `pool take` | `release` or the time limit; each `gesturectl` command that shows the token may use them; the MCP tools refuse them, as today |
| Browser session | element numbers and `@eN` refs, the person's control lease | end of the browser session, hand back, or `--force` |
| Person's window | that window's lease | closing the window |
| The app | installations of runtimes; the connection that started one can cancel it, after its end every connection | end of the installation |

At end of file the server does these steps in this order:

1. It cancels the waits of that connection.
2. It cancels its running calls. A gesture lifts its fingers; the Mac area releases held keys and buttons.
3. It waits until the connection's workers have ended. A worker that does not end in 5 s is fenced: its device helper is killed, or its input route is closed (`DeviceController.closeInput()`, stage 2b), so that it can post nothing more. A `simctl` child or a physical-device call that already runs cannot be stopped.
4. Only then does it release what the connection owns, and nothing else.

`registry.json` stays the source of truth for devices, so the formula and older versions still take turns. A **lease** records the client PID; a **queue ticket** records the PID of the process that waits, which is the server. After an app crash, old and new versions therefore drop its tickets at once and keep its clients' leases. An optional `connection` field separates two connections with the same owner. An older writer drops that field, so the server also keeps tokens in memory, and sends each token to the client in an internal message.

After an app crash the client reconnects and shows the tokens it holds. The tokens are the proof, because every version keeps them in the registry. Waiting calls answer an error. Element refs, chains and approvals are not restored.

A client that returns to the app keeps its own PID on its leases. When the return ends before the app has read a request, the app stops its keepers and leaves the leases in the registry, and the client takes them back. In an ordinary reconnect with several tokens, the claimed leases stay, and the next tool reply names each refused device and the reason once.

The person decides which physical device agents may use, and the agent decides how long its work takes. The time is in the selection of its connection and nowhere else, so it needs no file and no question. A selection says its end to the host, which keeps the last one of each connection and stops the runner after the latest of them, when a running input has ended. The end is a moment of the continuous clock, which goes on in the sleep of the Mac and which nobody can set back. Clients and the person read it as a date, a whole second. A call looks at the end when it arrives, when it has its turn and directly before it sends the first thing. Work that has begun, such as the second change of one `webinspector` call or the later copies of `sensor_replay`, looks only at the approval.

Calls that write to one physical device take turns in the app, one call at a time, for at most 60 s of waiting. Nothing is reserved between two calls. The bundled `gesturectl physical xctest_start` uses the same queue through the app. Standalone sessions, direct HID commands and Xcode do not wait for these turns.

### Crash containment

| Area | Risky part | Containment |
| --- | --- | --- |
| Simulator | private CoreSimulator, SimulatorKit and CoreDevice calls for agents | `gesturectl helper` per leased device; it ends with the lease. A crash returns `unverifiable`; the lease stays |
| Simulator window | live IOSurface view in the app | not contained. The app restarts and clients reconnect |
| Browser | page content | Chromium and WebKit already use other processes. `daemon.stop` closes browser sessions and never ends the app |
| Mac | public AX and CGEvent calls | in the app, with AX message timeouts |

Helpers are children of the app, not a second service: no socket, no login item, no own coordination.

### Old daemons

While the new Mac area runs, no old mac-cu daemon can run beside it: the app holds the old `daemon.sock` and answers each old client with a clear error. An old daemon exits when that socket answers, and an old client does not start one after an error reply. Before `apple_events` may use the foreground, the app holds BrowserHub's `daemon.lock` in the configured browser home and in the default home. If an old daemon already has either, that area does not start and says why. A build that uses other paths for these files has no real event output; tests use it.

## Coordination

A **resource** has a queue and can be held between calls. A **section** is a short lock around one running call.

| Resource | Taken by |
| --- | --- |
| `device:<udid>` | simulator and physical device writes |
| `app:<bundle id>` | `act` on that app; writes to that browser through `apple_events` |
| `browser:…` | writes to that browser session. The key is the string that `HostedEngine.resource` returns: `chromium`, `automated_chrome` and the top-level `browserctl` commands share one key |
| `foreground` | actions that need the front window, pointer or keyboard |
| `tutor` | one walkthrough |

- **Reader and workers.** Each connection has one reader, which handles `cancelled` and end of file at once, and one worker for each area. A wait for a simulator does not block `act` on the same connection. `tutor wait` runs beside the workers.
- **No global state.** Session, input route and approval owner are parameters of a call. There is no global call queue and no global engine lock.
- **Sections.** Calls on the same app, reads included, run one at a time, and so do calls on the same `apple_events` browser. The app key is the bundle ID, resolved before launch. Reads take no resource, so they do not queue behind a chain.
- **Order.** Inside one call, resources are taken in the order foreground, device, app, browser, tutor. This prevents deadlock inside a call. Resources held between calls rely on bounded waits and on the 30 s chain limit, which stay.
- **Background `act`** waits while anyone holds the foreground, on any app, as today. An action can bring its own app to the front, and that would end the holder's chain. Device calls, reads and `devtools`, `chromium` and `webkit` writes do not wait for the foreground.
- **One event tag.** `HubInput` marks every event. An untagged click or key is the person: the holder stops, `foreground` is released, and the answer says so. `apple_events` input queues with `act` and no longer looks like the person.
- `act` refuses GestureHub's own windows and names GestureHub in the answer.

## MCP

`gesturectl mcp` serves 13 tools: `device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`, `get_app_state`, `act`, `tutor`, `browser` and `help`. This is the **new list**. The other rows with the word "old" are the **old lists**: they keep their schemas and spelling and get `help` as one more tool.

| Started as | serverInfo name | Tools | `browser` without an engine | `browser` click and fill with `apple_events` | Per-app approval for the browser |
| --- | --- | --- | --- | --- | --- |
| `gesturectl mcp` | `gesturehub` | 13 | refused, with the list of engines | real input, takes `foreground` | yes, for `apple_events`, `extension`, `devtools` |
| `gesturectl mcp --no-app` | `gesturehub` | 9: the simulator tools of the new list and `help` | no such tool | none | none |
| `gesturectl mcp --areas simulator` | `gesturehub` | old, 8 + `help` | no such tool | none | none |
| `gesturectl mcp --legacy-tools` | `gesturehub` | old, 41 + `help` | no such tool | none | none |
| `mac-cu` | `mac-cu` | old, 4 + `help` | `apple_events` | page script in the background | yes |
| `browserctl mcp` | `browserhub` | old, 1 + `help` | `BROWSERHUB_DEFAULT_BACKEND`, read in the client process; the installed launcher sets `chromium` | real input | none |

**Old names keep old behavior.** A valid call has the same effect and result. Exceptions are the repairs for security and data loss that KNOWLEDGE.md names. An invalid call that was silent is an error. The `mac-cu` name keeps mac-cu's own `Browser.swift` with its script click, its approval, its DevTools profile, its extension and its wait for the foreground. BrowserKit does not replace it; both leave when the old name is retired. The `browserhub` name keeps today's browser home, pinned Chromium and profiles.

In the new list `engine` is required: `apple_events`, `extension`, `devtools`, `chromium` or `webkit`. The result repeats the engine, session and whether the page is signed in to the person's profile. No engine falls back to another. The old lists accept `automated_chrome` and `backend`; the new one names `chromium` in the error.

The browser home and the pinned Chromium are settings of the app, not values that a client may choose. If a client expects another home, the app refuses and names both.

**Chrome extension.** The app dials the native host, as the daemon does today. The host accepts a peer that has the code signature of the same app bundle, instead of an equal executable path. Both extensions stay served: BrowserHub's for the new list and `browserctl`, mac-cu's for `mac-cu`. Their manifests name the links in the app.

`gesturectl serve` and the web hub in the app host only the simulator area's server object, so they have no route to Mac or browser tools.

### Web hub

- **Two kinds of links.** The full token opens everything. A link has an end and can be read only. It gets neither the full token nor the token of another caller, and it cannot make links, use `/api/mcp`, force a takeover or use `fidelity`. A link that was made for one simulator belongs to it by its UDID, and is refused for every command that reads or changes several simulators. A link that was made without a simulator reads all of them, the list of saved states and the state of the pool; with control it can also change them.
- **Without a token** the hub answers only to `localhost`, `127.0.0.1` and `[::1]`, with or without a port. A request without `Host` is accepted only when it has no `Origin` either. The `Origin` of a POST must name that host. The refusal says to start the hub with a token. With a token every `Host` and `Origin` is accepted.
- **Reading a request.** Of a repeated query name the first one counts. A request with a wrong frame is refused.
- **Stop.** A request uses the state of the listener that accepted it, so a connection that is left open cannot reach the next listener. A link that is being made while its listener stops is dropped.
- **Reading a paused simulator.** The frame stream never wakes it, and neither does a GET on a hub without a token or any request with a read-only link. A screenshot on a hub with a token, and the commands of `/api/v1/exec` that read one simulator, wake it first. They fail and say that it is paused when the caller may not operate it. Commands that read several simulators, such as `telemetry` and `pool_status`, wake none.
- **Time of a link.** A number of seconds, or text such as `600`, `10m` or `2h`; it is kept between 30 s and 7 days. Every other value counts as 1,800 s.

## Capability catalog

Goal: an agent can learn every feature when it needs it, does not miss one that exists, and does not claim one that does not. The rows behind this section are in [KNOWLEDGE.md](KNOWLEDGE.md).

### One source

An **entry** describes one action of one area:

| Part | Content |
| --- | --- |
| Name | tool, action, one line of purpose, search words, old names |
| Parameters | type, unit, range, default, required, value set, needs or excludes another one, old spelling. Files such as a scenario or a sensor timeline are types too |
| Needs | lease, approval, permission, app state, engine, device family |
| Effect | what changes, what is destructive, what the result proves and what it does not |
| Limits | truncation, retention, time limits. They are constants that the code uses, not text |
| Errors | code, cause and cure |
| Use | one valid example, CLI form or "MCP only", or the reverse |
| Kind | `action`, `command` (CLI or chromium only), `document`, `unsupported`, `internal` |

- The actions of a tool are cases of one enum. One exhaustive `switch` gives the entry and another runs the action, so a case without entry or handler does not compile.
- The parser builds typed arguments from the entry. A handler can read only declared parameters. A test runs every entry with a fake backend and fails when a declared parameter is never read.
- The MCP list, `help`, CLI `--help` and the reference pages of the skills are generated. The old lists and their instructions are frozen files, because they must stay the same byte by byte except for named corrections; a check compares every name in them with the entries.
- `browserctl` commands have a typed description in `ABProtocol/CommandCatalog` today. The browser entries read it; it is not written twice.

### Looking things up

`help` is one tool with three optional parameters. It needs no lease and never asks for a permission. It waits for no device, no other session and no queue of an area; it only comes after the call that its own connection already runs.

| Call | Answer |
| --- | --- |
| `{}` | names of all actions by tool, catalog version |
| `{tool}`, `{tool, action}` | the entry, with its live state |
| `{query}` | search by intent in names, purposes, search words and old names, over all areas and the CLI |

- **A hit** covers every meaningful word of the query, directly or by a search word. All words are covered by one path that a call can take: one operation, one engine. It shows the call to make, or `unsupported` with the reason and the nearest real way.
- **No hit** says: "No entry covers: <the words that no entry has>", then the closest entries with their purpose, best match first, then the names of all actions of these tools, then: "`help {}` lists every action on this server." A server with the simulator tools alone says that, and names the server that has the others. It does not say "No such feature", because an existing feature can be missed by one word. Only an `unsupported` entry says that a feature does not exist.
- An intent that exists in one place and not in another gives both, for example "wait until gone": chromium yes, simulator no. A query with letters of another script, or without one word that an entry knows, also gets "search uses English words".
- An action of another server or list is answered as "exists, not in this list", with the server that has it.
- Every error of a call ends with the `help` call that explains it. The instructions name `help` in their first sentence, because some agents cut long instructions.

**Live state** is `available`, `not now` with reason and cure, or `unknown until first use` when only a prompt could tell. Reasons: no lease, other device family, missing permission, engine or extension not installed, app version, area not started. The process that runs the calls reads the state without a prompt, through `PermissionGate`.

### Input and results

- Wrong input is an error before anything happens (keys that start with `_` are ignored, as BrowserKit does today): unknown key, unknown value, wrong type, out of range, missing, excluded, or not used by this action or engine. The error names the bad key, the nearest valid one and the valid set. No value is clamped or replaced.
- The new list takes JSON types only. The old simulator lists still take numbers as text and words such as `yes`, because such calls work today.
- A result of a call that acts states `effect`: `verified` (read back), `sent` (delivered, effect not checked), `partial`, `none` or `refused`, and what was not checked. A read has no `effect`; a wait that saw its condition says `verified`. After something was sent, no error says `refused`: it says what was sent. `mac-cu` keeps its present words.
- A failed call of the new list has `structuredContent.error` with a stable `code` for programs that read no sentences. Simulators and real devices name it where the error is declared. `ProgramContract` in `HubCatalog` names the others from their own fields. `docs/INTEGRATION.md` is the contract. A code is never renamed.
- Overwriting, deleting, resetting and releasing by force need a parameter with that name. No such parameter has a default that destroys. An output file that the caller names in the call is replaced, as with any command line tool, and the entry says so at that parameter. A default name that the caller did not write is part of the entry.

## Permissions and approvals

- `HubCore.PermissionGate` is the only code that may call an API that prompts. Each feature asks on first use: Accessibility and Screen Recording for Mac tools, Accessibility and Automation (per browser) for `apple_events`. Starting the app, listing tools and every simulator or device feature ask for nothing.
- Approval and permission panels run in the app process. The fresh Screen Recording check runs in a `gesturectl` child, because the answer is cached per process. Only an explicit reply on its pipe counts. A child that exits without a reply, with any status, is a refusal.
- `browserctl remote serve` sends the approval request of a phone takeover through the app, so RemoteSudo sees one identity. Serving itself asks nothing.
- `modes.json`, `always-allow.txt` and the `mac-cu-status` folder stay at the mac-cu paths as the only copy. The app, the Claude panel and `focus.py` read and write the same files.

## Windows

| | Simulator | Mac | Browser |
| --- | --- | --- | --- |
| Scene | `simulator`, one window per device (exists) | `mac`, one window | `browser`, one window per session |
| Title | device name | `Mac` | session or profile name |
| Shows | today's screens | sessions, foreground holder and queue, modes, permissions, allowed apps, tutor; a picture of the target window when Screen Recording is already allowed | sessions; live page for `chromium` and `webkit`; tab list and "Show in browser" for the person's own browser |
| Opens from | menu bar, Dock, agent lease (optional) | menu bar | menu bar, human handoff, `browserctl portal` |
| On close | ends that window's human lease | nothing stops | returns control if the person had it; the session goes on |

- Each panel has its own window controller, restoration key and key-window state. macOS restores each kind by itself; `--menubar` restores none.
- Automatic window tabbing is off, and each kind has its own tabbing identifier. Otherwise the system setting "Prefer tabs: Always" could join the panels in one window.
- "Close all" and "Arrange" act on one kind only.
- Clicking the Dock icon with no window open reopens the kind that was used last.

The menu bar has one item. It shows the number of active sessions and waiting calls, then one section each for Simulators, Mac and Browser, then Settings and Quit. Tutor, the working glow, approval dialogs and permission guides stay small floating panels.

| Existing screen | New place |
| --- | --- |
| GestureHub windows, inspector, device library, settings, themes | unchanged |
| mac-cu status menu: sessions, queue, release focus, modes, permissions, tutor | Mac section and Mac window |
| BrowserHub menu panel, Chrome and permission panels | Browser section and Browser window |
| `browserctl portal` | Browser window on that session; its own small window when the app does not run |
| `browserctl tui`, BrowserHubMobile | unchanged |
