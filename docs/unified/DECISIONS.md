# Unified GestureHub: decisions

2026-12-23, revised after the independent review ([REVIEW.md](REVIEW.md)) and the audit of what agents can learn ([KNOWLEDGE.md](KNOWLEDGE.md)). Labels: **confirmed** (read in code or run), **measured**, **inferred**, **not run**. Sources: GestureHub `00f0717`, GestureKit `6a2521e`, GestureStageKit `c204ce4`, TerminalUI `a9a501c`, Swiftail `93622cb` (0.1.4), mac-pilot `a7c4c40`, BrowserHub `59fc516`. The prototypes used GestureKit `e115d38`, which differs only in the Homebrew formula.

Owner decisions (2026-12-23):

- Merge fully; bring dependencies in; keep release signing and distribution; sign local builds with the personal identity; separate panels, each with its own window.
- macOS 26 is the minimum. TerminalUI may be published here under GPL-3.0. The RemoteSudo change is requested now.
- An agent that uses GestureHub must be able to learn every feature in detail when it needs it. It must not be unaware of a feature that exists, and it must not pretend that a feature exists when it does not. This is part of the definition of done.
- Open until publication: whether the old repositories are archived.

## 1. Layout and history

Import each repository with its full history through `git subtree add` under `Imported/<name>`, then move files in separate commits to the flat layout of ARCHITECTURE.

- Confirmed in a scratch clone: the six imports give 931 commits (81 before) and an 18 MB `.git`; every source commit is an ancestor of the result. After a move, `git log --follow` on `DeviceLease.swift` still reaches the first commit, and `git blame` keeps the original lines.
- Confirmed: GestureKit and GestureStageKit share no commit with GestureHub (`git merge-base` is empty). Their early history appears twice. This is harmless; rewriting it would break the hashes of public repositories.
- Do not import tags: GestureHub and the kits both use `v2.3.0`.
- `SimulatorCoordination` imports `SimulatorEngine` (GestureKit `Package.swift:54`), so shared identity and queue code moves below it to `HubCore`.

**Later commits come over as patches, split by place.** Confirmed in a scratch clone with the flat layout:

| Source | Command | Result |
| --- | --- | --- |
| any `Sources` and `Tests` | `git format-patch … -- Sources Tests`, then `git am -3` | applied (BrowserHub `224d866`) |
| other files of that repository | `git format-patch … -- . ':!Sources' ':!Tests'`, then `git am -3 --directory=Imported/<name>` | applied |
| mac-pilot | `git am -3 --directory=MacPilot`. For a hunk in lines 1 to 250 of `main.swift`, first run `sed 's#mac-cu-src/main\.swift#mac-cu-src/MCPHandler.swift#g'` on the patch, because stage 1 split that file | applied (`2d42816`, 5 files). Without `sed` it conflicts |
| Swiftail | the first command, with the 15 imported `Swiftail*` source folders and their test folders | applied with 12 folders; `93622cb` to `76f1509` gives the same trees as upstream |
| any | `git merge -Xsubtree=Imported/<name>` | conflict: it does not follow the moved file |

`git blame` on `MCPHandler.swift` needs `-C -C` to show the original commits.

Swiftail stays an upstream project, because FrolothRemote and other packages use it. GestureHub takes copies one way with the command above. No permanent `Vendor` folder is necessary.

**Inherited gates.** The imports bring words that GestureHub's plugin validator forbids: old bundle and host identifiers, a public login domain, a color name. They are behavior and cannot be removed. The validator gets an exact list of file and string, and still scans everything else. The privacy, purity and lint tests of GestureKit and BrowserHub keep their names and cover the folders of their old repository. The new Swift 6 base targets, `HubInput` included, and `HubServer` are covered by the purity and lint tests since stage 1. These tests refuse `@unchecked Sendable`, `nonisolated(unsafe)`, `@preconcurrency` and lint suppressions. If the event-tap callback in 4b needs one of them, the integrator adds an exception for that one file, not for the folder.

**Named deviation.** `identifiers.json` also allows the author name in the two old mac-pilot plugin manifests. It is an organization name, not a compatibility identifier, and it is already public in the source repository. Both entries go when stage 10 removes the old manifests, before publication.

## 2. Process and identity

**A connection owns its state; a PID does not.** Confirmed: `GestureMCPServer.run()` calls `store.releaseAll(pid: getpid())` at end of file (`GestureMCPServer.swift:123`), and `LeaseStore.acquire` treats the same owner, PID and kind as one holder (`DeviceLease.swift:385`). In one process, any client's exit would release every device, and two clients could share one. See [Prototype 1](#prototype-1-one-server-two-clients).

**Tickets and leases carry different PIDs.** Confirmed: only the waiting call removes its ticket, or `prune` when the PID is dead or the deadline has passed (`DeviceLease.swift:247-255`, `376-378`). With the client PID, a ticket would block the queue after an app crash.

**Tokens prove a reconnect.** Confirmed: an older writer rewrites the whole registry and drops unknown fields, but keeps tokens. A separate secret would need another file.

**One-shot simulator commands stay in their own process.** They already coordinate through the registry, and their leases deliberately outlive the process (`gesturectl/Coordination.swift:58`). Sending them through the app would add a dependency and no benefit.

**Release comes after the call has ended.** Confirmed: today the serial read loop gives this order by itself. In a server that sees end of file during a call, it must be explicit; `GestureRunner.play` accepts a cancel flag that the gesture tool does not pass (`GestureMCPServer.swift:805`), and most other waits accept none. Stage 2b adds it. There is one flag type, `GestureCore.CancellationFlag`: `LeaseStore` and `DevicePool` already take it, and `HubCore` could not hold it, because it is `@unchecked Sendable`.

**Crashes:** private-framework work for agents runs in a helper per leased device. The live window view stays in the app for now. The added delay is not measured; stage 3 measures it before the helper becomes the default.

## 3. Coordination

Confirmed gaps today:

- `apple_events` input posts untagged events to the HID tap (`AppleEventsInput.swift:406`), while mac-cu treats an untagged click or key as the person (`InputSafety.swift:8-33`). A BrowserHub click can stop a mac-cu chain (inferred).
- mac-cu runs every call through one queue, `handleQueue.sync` (`Daemon.swift:351`). BrowserKit runs all non-hosted engines under one `engineLock`. Both make unrelated work wait.
- mac-cu makes every browser write wait for the desktop focus (`Daemon.swift:121-146`), even a `devtools` write.

**The queue protects global state, so the state goes first.** Confirmed: `currentSession` is set per call under that queue (`Daemon.swift:63`, `352`) and read by approval, act, browser and tutor. `realDesktopInput` decides where every event goes, whatever app was named (`Accessibility.swift:449-450`), and each `act` overwrites it (`751`, `773`). Without the queue, a background `act` on one app could type into another. Stage 4a turns these into call parameters while the queue still exists; stage 4b removes the queue.

**A background `act` keeps today's wait.** An action can activate its app, and any activation ends the holder's chain (`DesktopFocus.swift:71-75`).

## 4. MCP surface and old names

`engine` becomes required in the new list. A default would have to be either the signed-in browser or the isolated one, and one group of users would be moved without notice.

**Old names keep old behavior, not only old schemas.** This holds for valid calls. Section 9 names the exceptions.

- `mac-cu`: `browser` click and fill are page scripts in the background, and each browser needs approval (`Browser.swift:19-20`; `Accessibility.swift:203`, `212`). BrowserKit does neither: it brings the browser forward and posts real events, refuses a covered page, and refuses text under a non-ASCII input source. Decision: `Browser.swift` moves with `MacControl` and serves this name until the name is retired. An option inside BrowserKit would have to copy the same differences, and the DevTools profile and extension as well.
- `browserhub`: without an engine it uses the isolated Chromium, because the installed launcher sets `BROWSERHUB_DEFAULT_BACKEND=chromium`, the home and the pinned Chromium (`install-standalone.py`, `wrapper()`). Without the variable the code falls back to the signed-in browser (`HostedEngine.swift:86-91`). An app that already runs does not have the launcher's environment, and an app that a client starts with `open` inherits the environment of that client. Decision: the launcher stays and runs the link in the app; the app stores home and pin as settings and builds the environment of its engines from them, never from its own; the home stays in place.
- `browserctl` needs a login session after this: the service is the app. Commands that start nothing today still start nothing. The name ignores `CI`, as today, and honours `GESTUREHUB_NO_AUTO_LAUNCH`; each refusal names its reason. A shell without a login session loses the commands that start the service (inferred, not run).
- `browserhub` keeps no per-app approval, as today. The new list asks.

**The hook prefix depends on who declares the server.** Confirmed: a server declared by a plugin is called `mcp__plugin_<plugin>_<server>__…`; the user-scope `mac-cu` entry gives `mcp__mac-cu__…`, which the owner's settings and `hooks/register.tsx:5` match. So the `mac-cu` entry stays a user-scope entry, and only its command changes. The new plugin's matcher accepts `mcp__mac-cu__`, `mcp__gesturehub__` and `mcp__plugin_gesturehub_gesturehub__`, for `act`, `get_app_state`, `browser` and `tutor`.

Sizes: see [Tool list size](#tool-list-size).

## 5. Dependencies

| Package | Used for | Replacement | Work and risk | License duty |
| --- | --- | --- | --- | --- |
| swift-nio | UNIX sockets, Chrome pipe, WebSocket and HTTP upgrade: 16 source files (one is test support), 28 test files | `HubIPC` on POSIX descriptors and `DispatchSource`, behind the existing `FramedChannels` shape, with `listen` and `adopt`. The WebSocket frame code is already ours. `URLSession` for `/json` | Large. Risk: backpressure, 256 MB frames, half-closed pipes, cancellation | none after removal |
| the same, in tests | `ABFixtureServer` (HTTP) and TCP servers in four test files | one small HTTP/1.1 and TCP test server in `ABFixtureServer`, not in `HubIPC` | Medium | none |
| swift-argument-parser | about 73 commands, 22 files, all in `AutomatedChromeCLI` | `HubCLI`: own `@Option`, `@Flag`, `@Argument`, `@OptionGroup` and async command run | Medium. Risk: help text, error text and exit codes that tests freeze | none after removal |
| swift-atomics, swift-collections, swift-system | only through NIO | go with NIO | none | none |
| TerminalUI | `browserctl tui` | internal targets | Small | GPL-3.0, granted by the owner 2026-12-23; add it to the notices |
| Swiftail | phone link over the tailnet | `Swiftail` and 11 `Swiftail*` targets. `Certificates`, `Loopback` and `Pairing` are here only for the upstream tests | Small. Risk: drift from upstream | BSD-3-Clause: keep `LICENSE` and `THIRD-PARTY-NOTICES.md`, and list both |
| GestureKit, GestureStageKit, ABRemote | core code | internal targets | Small | GPL-3.0; keep the MIT notices for ViewInspector and mac-computer-use |

Nothing is vendored at the start. Fallback: if `HubCLI` cannot match the recorded help and errors by the end of its stage, copy ArgumentParser 1.8.2 into `Vendor/` with its Apache-2.0 license and runtime exception. It is compatible with GPL-3.0. NIO is not a fallback, because it would bring three more packages.

Stages 6a and 6b are merged and no remote package is left. Named deviations of `HubCLI` from ArgumentParser 1.8.2: the built-in options `--generate-completion-script`, `--help-hidden`, `--experimental-dump-help` and `---completion` do not exist; at a help width below 27 columns, or with `COLUMNS` of 0 or below, the help stays readable where ArgumentParser dropped the descriptions.

**Swiftail is at 0.1.6 (`76f1509`) since 2026-12-24**, by request of the owner; stage 1 imported 0.1.4 (`93622cb`). Its later repairs of tests that depended on the speed of the Mac are in too (upstream `b9e4234`, no library source), so the gate retries no test any more. Three tests differ from upstream: `HostGate.swift`, `GoComparisonTests.swift` and the repaired `TKAReviewTests.swift`. Of the tests that existed, none changed its result; 11 are new, two of them skipped. No code of ours changed. What the phone link gets:

- Loss recovery by RFC 6675, RACK and a tail loss probe, and CUBIC. Our time limits are the same.
- The buffer of a connection can grow from 256 KiB to 1 MiB in each direction and keeps its size after it was used (read in code). Memory on the phone is not measured.
- A full UDP send buffer is tried again up to four times, 1 ms apart, on the send queue; then the packet is dropped, as before. A closed socket ends the attempts.
- Not run: a real device, a live tailnet.

Chromium is not a package dependency. It stays an optional, pinned download, and `chromium` says so when it is missing.

## 6. Permissions and signing

- **Release:** unchanged identifier, team, notarization and names. Two signing changes are necessary: `NSAppleEventsUsageDescription`, and the entitlement `com.apple.security.automation.apple-events`, because the release uses the hardened runtime. BrowserHub already ships this entitlement (`scripts/app.entitlements`). The bundle also gets the two links, the color catalog, the extension files and the Chromium scripts.
- **Release guard:** `package-release.sh` uses the first Developer ID in the keychain. Confirmed: on this Mac that is not the release team. The script must stop unless the team is `M79H9K226Y`.
- **Local:** `scripts/pick-identity.sh` prefers a Developer ID, then an Apple Development certificate, then ad-hoc with a warning. It skips the release team, prints no name, and stops when several teams match. `LOCAL_SIGN_IDENTITY` overrides it. Nothing is written to the repository. This part comes before stage 3, because the peer check, and later the permission grants, need a stable identity.
- **Development app: its own bundle identifier,** `dev.gesturehub.GestureHub.dev`. With the release identifier it would write the preferences of the installed app.
  - The other candidate, `CFFIXED_USER_HOME`, fails. Measured: with it, `NSHomeDirectory` and Application Support move, but `UserDefaults` still writes to the real preferences. It would also move the paths of the simulator service (inferred).
  - A separate identifier also separates permission grants, WebKit data and saved windows (platform behavior, not tested here).
  - Checked, what depends on the identifier: RemoteSudo's new rule matches the release identifier exactly, so it refuses the development app and the Mac dialog approves; the peer check uses the identifier `gesturectl` and the team, so it is not affected; clients with `GESTUREHUB_STATE_DIR` never start the installed app. A client without it looks for a running process called `GestureHub`, so while only the development app runs, it does not start the installed app.
  - `AppModel.swift:1699` writes scenarios to Application Support, whatever the identifier or state folder. Stage 8a corrects that one line.
- **Existing grants do not move.** Confirmed: no build named `dev.gesturehub.GestureHub` meets the code requirement of the installed mac-cu. macOS ties a grant to that requirement, so the person must allow GestureHub once for Accessibility, Screen Recording and each browser (inferred; the permission database was not read or changed).
- **Rebuilds keep grants** (inferred): two different local builds meet the same requirement (confirmed).
- **Panels run in the app.** Confirmed: mac-cu starts its own executable for the approval dialog and reads exit status 0 as "allow" (`main.swift:12-24`, `Guides.swift:69-80`). In the app that would open a second GestureHub, and quitting it would approve.
- **Accepted difference:** `act` refuses the windows of its own process (`Accessibility.swift:736`). After the merge these include the GestureHub and browser windows, which agents can operate today. Removing the check would let an agent press the app's own approval buttons.

Results: see [Prototype 2](#prototype-2-signing-and-approval).

### Requests to other sessions

**FrolothRemote** (already told, so that both sides use the same text):

> Give `dev.gesturehub.GestureHub` its own rule in `DaemonService.swift`; do not add it to `privilegedActionSigningIDs`. With the team that RemoteSudo already requires, allow only these: `mac_ui_app` / `observe_and_act`, and the strict, one-use `agentTool` / `browserhub` / `human_handoff`. Refuse everything else, also `revokeAllLeases` and `listApproverDevices`. Keep the rules of the present mac-cu, `dev.oozoofrog.browserctl` and `dev.oozoofrog.BrowserHub` until the old apps are retired. Tests: both actions accepted; another subject, a non-strict handoff, team M79H9K226Y and an ad-hoc build refused.

Confirmed: RemoteSudo judges the calling process. The installed `gesturectl` has the identifier `gesturectl`, so `browserctl remote serve` asks through the app. Until the change is there, a local build uses the Mac approval dialog. No workaround through an old identifier is allowed.

**PacePup** (to its owning session, before stage 9):

> `MacPilotActivityReceiver.swift` accepts the activity feed only from the present mac-cu identifier. Please also accept `dev.gesturehub.GestureHub` with the same team. The socket path and protocol stay as they are.

Without it PacePup shows no Mac activity after stage 9. Nothing else is affected.

## 7. Windows

Three scene types, not one window with tabs. The existing `WorkspaceCoordinator` stays the simulator's controller. `applicationShouldHandleReopen` (`GestureHubApp.swift`) always opens a simulator window today and must change.

## 8. macOS version and language mode

- **macOS 26 for the package**, agreed by the owner. SwiftPM has one macOS version per package, so GestureKit and GestureStageKit lose macOS 15. `.iOS(.v18)` stays for `ABRemote` and `Swiftail`.
- **Who loses:** users of the `gesturectl` formula and of the GestureKit and GestureStageKit libraries on macOS 15. They can stay on 2.3.0, which remains published. Library users on macOS 26 change the package URL; product names stay. Cask users lose nothing.
- **Swift 5 mode stays** where a target has it now, and must be written for each target, because tools version 6.2 defaults to 6. New base targets and the AB targets use Swift 6 with warnings as errors. `MacControl` stays in Swift 5: stage 4a removes the per-call globals, but not all shared state.

## 9. Capability catalog

**Why a catalog in code.** Confirmed by reading: `GestureMCPServer` passes arguments on without comparing names (`GestureMCPServer.swift:606-623`), its helpers return nothing for a wrong type (`402-443`), and defaults follow. mac-cu and `BrowserTool` do the same. So text and code can differ without a failing test, and 68 silent cases are one cause, not 68. `ABProtocol/CommandCatalog.swift` already refuses unknown keys and does not compile without a descriptor for a new method. The merged catalog follows that pattern.

**Where.** `HubCatalog` is a base target, because the MCP client, the CLI and three areas need it. The entries stay in the area targets, so that an action and its entry change in one commit. The mechanism comes in stage 3, because the hello message needs the catalog version. The entries get their own stages: with hosting and entries in one stage, a contract difference would have two possible causes.

**`help` is its own tool.**

- Cost: 505 bytes against 920 for an action on each tool (section "Tool list size").
- Finding: some agents load tool schemas only when needed and first see only names. Confirmed for Claude Code: in a session with GestureHub installed, its eight tools were listed by name without description. A tool `help` is visible there; an action `help` inside a tool is not. BrowserHub's action `capabilities` shows the risk: it answers the right question, but it is not in the schema, and no graded answer of the audit mentions it.
- `get_app_state`, `act` and `tutor` have no common `action` parameter to extend.
- Not measured: whether agents call it. The agent test decides; the instructions and every error name it.

**Differences from the coordinator's rulings,** with the reason:

| Ruling | Plan | Reason |
| --- | --- | --- |
| All lists and instructions are generated | The new list, `help`, CLI help and reference pages are. The old lists are frozen files, checked against the catalog | They must stay equal byte by byte except for named corrections; a generator for old texts would only copy them |
| Old names change only for wrong input, false texts, security and data loss | They also get the tool `help` | Until the last step of the migration, agents on this Mac use only the old names, so the owner's rule would not hold for them. No valid call changes |
| A search without a hit says that no such feature exists | It also lists the other actions of the closest tools, marked as something else | A missing search word would otherwise make a real feature "not exist" |
| Entries belong to each area's stage | Own stages 3b, 3c, 4c, 5b, and 8c for skills and test | See "Where". 3b and 3c run beside other lanes; 5b runs beside 7 |

**Repairs that go beyond the four named cases.** Confirmed in code, and decided as data loss or access without a lease, because nothing in the old call says what it destroys: `env enabled:true` resets the keychain; `saved save` replaces a copy by default; `pool down` releases other agents' devices, and `create:true` deletes them; `pool release <UDID>` releases by force; any session can stop another's walkthrough. All 15 are listed in KNOWLEDGE.md.

**Strict input can break a caller** that sends extra keys today, for example a client that adds its own fields. Inferred; none is known. Keys that start with `_` stay ignored, as BrowserKit does today (`MCP.swift:165`).

**Plain `gesturectl mcp` changes its spelling** when the merged app is published. An agent reads the list at the start of each session, so only written scripts and old skill texts are affected; the error names the new key. `--areas simulator` keeps the old list.

**Limits of the design.** An entry can still describe the code wrongly: the compiler checks names and types, not meaning. Therefore each limit is a constant that the code uses, each example runs with a fake, and the agent test compares answers with truths that a person or another model wrote from the code.

## Prototype 1: one server, two clients

**Confirmed, 2026-12-23.** The unchanged server passed 4 of 11 checks (exit 1). The connection variant passed all 11 (exit 0). With the unchanged server another client could share or release the same lease. The two waiters never queued. After one client died, the surviving client lost its lease. With a connection ID, the lease and remaining waiter's ticket both survived, and the next waiter received the device.

The first run was invalid because both binaries used the unchanged sources. A second attempt parsed the compact text summary as JSON and lost the token. The measured run selected each source tree explicitly and read `structuredContent`. The binaries contained 0 and 42 symbols matching `ClientConnection`, respectively, according to `nm`.

The test uses the real `GestureMCPServer` and `LeaseStore`, a temporary lease folder, one server process and four client processes that all report the same owner. No simulator is started. The other variant adds a connection ID (2 files, 63 lines added, 21 removed). It runs 11 checks:

- two clients hold two devices; a third with the same owner cannot share one; another client cannot release it;
- two clients wait in order; a waiting client delays no other call;
- after `kill -9` of one client its lease goes, the other client keeps the same lease and can use it, a dead waiter leaves the queue, and the next waiter gets the device;
- at the end the registry is empty.

Stage 2 turns these 11 checks into a test of the package.

## Prototype 2: signing and approval

Scratch bundles named `dev.gesturehub.GestureHub`, checked with `codesign --verify -R`. The installed apps were only read. "RemoteSudo" is its team and signature rule rewritten as a code requirement; "with the request" adds the new identifier.

| Bundle | mac-cu grant | installed release | another local build | RemoteSudo today | with the request |
| --- | --- | --- | --- | --- | --- |
| installed mac-cu | yes | no | no | yes | no |
| installed GestureHub 2.3.0 | no | yes | no | no | no |
| local build | no | no | yes | no | yes |
| changed local build | no | no | yes | no | yes |
| ad-hoc build | no | no | no | no | no |

Identity choice: a Developer ID exists → chosen. Developer ID hidden, two development teams → stops and names the override. No certificate → ad-hoc.

A local build can also carry a requirement that accepts the release team, so its grants would survive a later cask install (confirmed for the requirement). This is not the default, because it extends a local grant to builds that another person signs.

## Tool list size

Compact UTF-8 bytes of the tool array, computed from the frozen baseline contracts:

| List | Tools | Bytes |
| --- | ---: | ---: |
| `gesturehub` | 8 | 7,761 |
| `mac-cu` | 4 | 6,615 |
| `browserhub` | 1 | 1,972 |
| Today, all three | 13 | 16,348 |
| New list, first draft, old parameter names | 12 | 14,684 |
| New list, new names, unknown keys refused (348 bytes) | 12 | 15,808 |
| The same with `help` as its own tool (+505) | 13 | 16,313 |
| The same with a `help` action on each tool instead (+920) | 12 | 16,728 |

The two `browser` schemas have the same properties, except that BrowserHub adds `backend`, `ref` and `session`. The first draft merges them (1,751 bytes) and leaves the other 11 tools unchanged.

The later rows are a draft with the names of KNOWLEDGE.md, shorter tool texts (long explanations move to `help`) and unit texts where the name does not say enough. Stage 5b measured the written list, 25 December:

| Final list, 13 tools | Bytes |
| --- | ---: |
| Everything the entries say: units, ranges, value lists | 24,429 |
| Without ranges, units only where the name does not say them, short unit texts | 21,068 |
| Without all units and value lists, repeated parts as `$ref` | 16,318 |

The limit is 21,504 bytes, not today's sum. The third row fits the old limit, but it takes away what a first call needs: `x` is a fraction for `gesture`, a point of the screen for `physical` and a point of the window for `act`. A fraction sent to `physical` is a valid call that taps the wrong place. A client that does not follow `$ref` shows a field without its parts. The ranges are left out, because the refusal of a value names its range. An object whose parts all have one unit, such as the rectangle of a tutor step, says the unit once for all of them (31 December: 21,496 bytes instead of 21,829). The line about `physical` became shorter for `ttl_seconds` and `purpose` (1 January: 21,499 bytes). During the transition each old list grows by 505 bytes, together 17,863. Tokens are not measured. Client-side prefixes are not included.

## Start-up time

Measured on 2026-12-23, medians of seven runs on a busy Mac:

| Part of `gesturectl mcp` | ms |
| --- | ---: |
| Load CoreSimulator | 6.9 |
| Load SimulatorKit | 1.3 |
| Create `SimulatorHub` | 77.6 |
| Create the MCP server | 0.5 |
| `initialize` and `tools/list` | 1.3 |
| Whole start to the first tool list | 108.6 (baseline run: 121.5) |
| For comparison: `gesturectl --help`, which creates no hub | 7.4 |

`gesturectl` creates `SimulatorHub()` before it looks at the command name (`gesturectl/main.swift`, just before `args.removeFirst()`). `initialize` and `tools/list` do not need it, and `GestureMCPServer` already accepts no hub and creates it on first use. Decision: the merged client creates no hub for `mcp`, and the app creates it on the first simulator call.

The valid run of prototype 1 measured the same steps again, at load averages 4.88, 10.35 and 25.60: CoreSimulator 6.52 ms, SimulatorKit 1.22 ms, `SimulatorHub` 74.00 ms, server 0.48 ms, `initialize` and `tools/list` 1.15 ms. The frozen command took 6.1 ms for help and 125.0 ms to the tool list. These values are close to the table.

## Stage 1 integration notes

- The frozen ledger selects GestureKit `6a2521e`. The earlier `e115d38` is the lease prototype revision. Swiftail `93622cb` requires 12 host targets including Netstack and TKA. Certificates, Loopback and Pairing remain internal for the upstream tests. TerminalUI and Swiftail test results are additional evidence outside the five baseline files.
- Browser lint and the concurrency-marker scan cover the original AB engine (except the previously separate ABRemote package), AutomatedChromeCLI, ab-fake-browser, BrowserHub, HubDaemon, HubRemote, their tests, BrowserPanel, HubCore, HubInput, HubIPC, HubMCP, HubCLI, HubApproval and HubServer. The core purity rules still apply to ABCore, ABProtocol and ABTUI. BrowserKit, browserctl, BrowserKitTests, GestureKit, MacControl and other unrelated targets remain outside those browser checks. TerminalUI's marker scan checks the manifest and both original library and test pairs. Scanning unrelated targets produced 49 violations.
- Both identifier gates read [exact path and literal exceptions](identifiers.json). The Mac target excludes the standalone entry point and shares its handlers with the original build. [File placement](FILES.md) and [verification](VERIFICATION.md) list the remaining migration work and unsafe command probes.
- With the new deployment minimum, Swiftail's interop test helper warns about the old negotiated-protocol getter. The helper uses the SDK replacement and frees its copy on supported systems. The fallback remains for iOS 18.0–18.4.
