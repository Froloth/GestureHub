# Unified GestureHub: plan

See [ARCHITECTURE.md](ARCHITECTURE.md) and [DECISIONS.md](DECISIONS.md). Each stage has a brief in [stages/](stages/). A worker gets its brief and these three documents. [REVIEW.md](REVIEW.md) shows where each review finding went. [KNOWLEDGE.md](KNOWLEDGE.md) decides each of the 198 rows of the agent knowledge audit; stages 3b, 3c, 4c and 5b also need that file. All work is local on branch `unified`. No push, tag or release belongs to this plan.

## Order

Stage names are fixed; the order is this table. Two stages run at the same time only where the table says so, and then they share no file.

| Step | Stage | Needs | May run beside |
| --- | --- | --- | --- |
| 1 | [1 Import](stages/1.md) | nothing | nothing |
| 2 | [2 Connections own state](stages/2.md) | 1; its step 5 needs 2b merged | 2b, 8a |
| 2 | [2b Input that can be stopped](stages/2b.md) | 1 | 2, 8a |
| 2 | [8a Signing identity and development app](stages/8a.md) | 1 | 2, 2b |
| 3 | [3 One server, simulator only, and the catalog mechanism](stages/3.md) | 2, 2b, 8a | 8b |
| 3 | [8b Bundle contents and release guard](stages/8b.md) | 8a | 3, then lanes A, B and C |
| 4 | Lane A: [4a Mac globals become parameters](stages/4a.md) | 2; it shares no file with 3 | 3, lanes B and C, 8b |
| 4 | Lane C: [3b Entries: gesture, input, inspect, app](stages/3b.md), then [3c Entries: device, library, webinspector, physical](stages/3c.md) | 3; repairs of `HubCatalog`, the recording and new entry files may start beside the last repairs of 3 | lanes A and B, 8b |
| 4 | Lane B: [6a Remove NIO](stages/6a.md), then [6b Remove ArgumentParser](stages/6b.md) | 3; 6b may start beside 6a, its checks without packages run after the merge of 6a | lanes A and C, 4b, 4c, 8b |
| 5 | [4b Mac area](stages/4b.md), then [4c Mac entries](stages/4c.md) | 4a, 3c; the part of 4b in `MacPilot/`, `HubCore`, `HubInput` and `HubApproval` may start beside 3b and 3c | lane B, 8b |
| 6 | [5 Browser area](stages/5.md) | 6b, 8b; its part 1 (browser targets, `HubDaemon`, `Peer.swift`) needs only 6b; the last merge of its part 2 needs 4c | 4c, except that last merge; part 1 also beside 3b, 3c and 4b |
| 7 | [5b Browser entries and the new list](stages/5b.md) | 5 | 7 |
| 7 | [7 Windows and menu bar](stages/7.md) | 5, both trackpad halves | 5b, 7b |
| 7 | [7b Who started a simulator](stages/7b.md), not a condition for the publication | 5b | 7 |
| 8 | [8c Skills and agent test](stages/8c.md) | 5b, 7 | nothing |
| 9 | [9 Local install and migration](stages/9.md) | 8c, the owner at the Mac | nothing |
| 10 | [10 Clean up](stages/10.md) | 9 | nothing |

Why this order: 2b is its own stage, because stopping a gesture is work in the engine, while stage 2 works in the server; stage 2 does its last step with the result. 6a needs the listener that stage 3 writes. 3b and 3c edit the simulator server and the CLI, 4b hosts the Mac area in the same files, so that part of 4b waits for 3c. Stage 5 changes files that 6a and 6b rewrite, so it comes after both. Its part 1 makes the browser area ready to be hosted and touches no server, so it may start as soon as 6b is merged. Each area is first hosted without a visible change, and gets its entries in the next stage; a difference then has one cause. Panels copy the menu and portal code that 4b, 5 and 6a change, so stage 7 comes after them. The agent test needs the final catalog, and the installation needs a passed test.

## Rules

- Each stage is a branch from `unified` and returns as one merge commit. Undo newest first with `git revert -m 1 <merge>`; later stages build on earlier ones. The state before a stage is `<merge>^1`. Stage 1 can be reset only while no later stage is merged.
- A stage ends when the baseline comparison shows only its allowed differences, `scripts/check.sh <stage>` passes, and every end check of its brief passes. Builds and tests run only through `eyebuild`. Before each job run `SWIFTLINT_DISABLE_SOURCEKIT=1 swiftlint lint --strict --quiet`; it needs 2 seconds and no build.
- A stage that hosts an old name runs the behavior checks of that name (below), not only the contract comparison.
- Until stage 9 the installed apps, daemons, plugins and settings stay as they are.
- **Development app.** `scripts/run-dev.sh` (stage 8a) starts the built app by its path, with its own `GESTUREHUB_STATE_DIR` and socket. It has its own bundle identifier, `dev.gesturehub.GestureHub.dev`, so its preferences and permissions are separate. Clients with the same variable connect to it and never start the installed app. `--no-app` is only for the in-process fixtures.
- **Simulators in checks.** The state folder has its own lease registry, so the development app does not see which simulators other agents hold. A check with it creates its own simulators, names them only by UDID, and deletes them at the end. It never acquires by name, runtime or family, and never uses a physical device.
- **Live checks.** A check that sends real input or uses the person's browser needs an appointment: the owner is at the Mac, and the coordinating session agrees. The development app always has private folders for the Mac and browser areas, and a build with private folders posts no real event; this guard is never loosened. So a check with real input runs a candidate with the release identifier and the normal paths, in a separate login or a virtual machine, never in the owner's session. The old mac-cu daemon and BrowserHub of that login are quit first. Stages 4a, 4b, 5 and 7 need such a check; they can share one. Stages 3b, 3c, 4c, 5b and 8c need none: they use fakes, simulators and local pages.
- **Launch code.** Stage 3 may add one call in `AppDelegate.applicationDidFinishLaunching`; all other code is in a new file. The integrator reviews this edit. The trackpad work changes other lines of that file. Stage 8a may change the scenario folder in `AppModel.swift:1699`. No other stage before 7 edits `AppModel`, `GestureHubApp` or `WorkspaceCoordinator`.
- `LeaseStore` keeps its public API.
- **Entries.** From 3c on, no simulator or device action runs without a catalog entry; from 4c no Mac action; from 5b no browser action. A later change of an action changes its entry in the same commit. Nobody writes a name of an action, parameter or flag into a skill, a tool text or an error by hand without the check `names`.
- **No new features.** A gap that agents ask for becomes an `unsupported` entry. Only the moves in KNOWLEDGE.md bring something to MCP that the CLI has today.

### What only the integrator edits

`Package.swift`, `Package.resolved`, `.swiftlint.yml`, `scripts/check-layers.py`, `scripts/check.sh`, `scripts/check-baseline.sh`, `scripts/export-evidence.py` until 3b, the folder lists of the purity and lint tests, and the documents in this folder.

**Manifest rule.** When only one running stage needs a manifest change, that stage makes exactly the lines that its brief names under "Manifest" (in `Package.swift`, `.swiftlint.yml` or `check-layers.py`), and nothing else in these files. When 5b and 7 run together, the integrator makes all their lines in one commit before they start. In lanes A, B and C each stage makes exactly the lines that its brief names, in one isolated commit, and the integrator joins them at the merge. Only 6a and 6b remove packages.

| When | Integrator work |
| --- | --- |
| Before each stage | `docs/unified/allowed/<stage>.txt`, empty or with the lines of the table below. `check.sh <stage>` refuses a stage without this file |
| Before 5b and 7 | One commit with the lines "Manifest" of both briefs, and the new test targets in the lint list |
| When 5b is done | Order the 40 held-out questions from a worker who has not worked on 3b, 3c, 4c or 5b (see "Agent test"). Keep them outside the checkout until the first round is finished |
| After each merge | Run the full check on `unified`. Join the allowed lists of two lanes |
| Before 7 | Bring in both halves of the trackpad work (below). Move `docs/menu-design` out of `Imported/`, with the path of `MenuDesign` in `Package.swift` and the path of the color catalog in `build-app.sh`, in one commit |

### Changes from outside during the merge

After stage 1 the old repositories take only urgent fixes. A commit comes over when it is on the main branch of its repository, with the commands in DECISIONS, section 1. The two `foreground-contract` branches of mac-pilot and BrowserHub follow the same rule: they come only after they are merged there. A contract line that such a commit changes goes to `docs/unified/allowed/ported.txt` with the source commit.

The **trackpad work** has two halves, both uncommitted today:

| Half | Files | Way in |
| --- | --- | --- |
| GestureHub | `Package.swift` (new test target), `README.ko.md`, `AppModel`, `GestureHubApp`, `WorkspaceCoordinator`, `TrackpadControls`, `TrackpadInput`, `Tests/`, `.design-env/` | the other session merges it to `main`; the integrator merges `main` and resolves `Package.swift` |
| GestureStageKit | `Foldable3DView`, `ScreenView`, `SimulatorStageHost`, `TrackpadInput` and its tests, `README.md` | the other session commits it in its repository; the integrator applies that commit |

With only the first half the app compiles, but the trackpad menu never appears and nothing reports it. Check after both: the trackpad menu appears for an iPhone simulator, and `TrackpadInputTests` runs.

## Baseline comparison

The frozen reference is made from the commits named in DECISIONS. Its folder is local; pass it as `UNIFIED_BASELINE`.

```sh
"$UNIFIED_BASELINE/compare.sh" <checkout> --evidence <export>
```

The export holds `tests/<old repository>.json` for each of the five old suites, with the old test names, and `contracts/<fixture>.json` for each old entry point. `scripts/export-evidence.py` (stage 1) writes it.

| Suite | Passed | Skipped | Not run |
| --- | ---: | ---: | ---: |
| GestureHub | 1 | 0 | 0 |
| GestureKit | 220 | 0 | 0 |
| GestureStageKit | 108 | 0 | 0 |
| mac-pilot | 29 | 0 | 5: `desktop-e2e`, `status-item-popover`, `tutor-ui`, two `modes.test.tsx` cases |
| BrowserHub | 1,045 | 97: real-browser cases, 54 in `ABChromiumTests` and 43 in `ABEndToEndTests` | 16: 5 `WebKitSessionTests` cases, 11 live scripts |

The 118 skipped and not-run cases prove nothing. Stage reports repeat these numbers and names. These stages run the cases of their area once on the original commit and once on the result:

| Stage | Cases |
| --- | --- |
| 4a, 4b | `desktop-e2e`, `status-item-popover`, `tutor-ui` (they build their own small apps) |
| 6a | the 97 real-browser cases |
| 5 | the 97 real-browser cases, the 5 WebKit cases, and the live scripts `extension-live-check`, `apple-events-live-check`, `devtools-live-check` |
| 9 | the two `modes.test.tsx` cases |

`compare.sh` returns an error for every difference. `scripts/check-baseline.sh` compares its output with `docs/unified/allowed/<stage>.txt` plus `ported.txt`, line by line. Each file holds the whole expected list at that stage, earlier lines included. A line that is not listed fails, and so does a listed line that no longer occurs. `NEW_FAILURE`, `LOST_COVERAGE` and `NO_EVIDENCE` are never allowed.

| Stage | Differences it may add |
| --- | --- |
| 1, 2, 2b, 3, 4a, 6b, 7, 8a, 8b, 8c, 9 | None |
| 3b, 3c, 4c, 5b, 7b | Only the paths in `docs/unified/contracts/changes.tsv`, see "Named changes" |
| 4b | None in `mac-cu*`. If the standalone mac-cu build cannot be kept, one `MISSING_*` line for each check of that build, with the reason |
| 5 | None. The new list exists but is not frozen yet |
| 6a | `MISSING_*` only for tests of NIO handlers, one line each, with the new test that covers the same behavior |
| 10 | `MISSING_*` for tests of deleted duplicate code, one line each with the reason |

The fixtures start each program alone, so they do not touch the new server. From 3b the `gesturehub` fixture runs with `--no-app --areas simulator`. From stage 3, `scripts/checks/3-app-contracts.sh` sends the requests of a fixture through the running development app and compares the answers with the same expected file: `gesturehub` with `--areas simulator` and `legacy` from stage 3, `mac-cu` from 4b, the four `browserhub*` from 5.

Every other test that is found, for example those of `HubCoreTests`, runs in the group `unified` and must pass. A new test in an old suite is allowed when it passes.

**One named change without a contract line.** Stage 2: when the web hub stops, the leases of its clients end at once. Today they stay until their time limit (900 s by default). No fixture shows this; the end check of stage 2 does.

**Named changes.** Corrections of old texts and errors for wrong input change the frozen contracts. `compare.sh` shows only 120 characters of a changed text, so its output alone cannot prove that nothing else changed. Therefore:

- `docs/unified/contracts/<fixture>.json` holds the complete new expected contract. The export must equal it exactly.
- `docs/unified/contracts/changes.tsv` lists each path that differs from the frozen reference, with the ids of KNOWLEDGE.md that cause it. The check computes the real set of differing paths; one path too many or too few fails.
- Tool list, instructions, help and usage error may change. The fixtures `mac-cu-mode`, `mac-cu-mode-help` and `browserctl-usage-error` stay equal. In `browserctl-schema` only the two rows about webdriver and internal methods change.
- **Valid calls:** before a worker changes a tool, it records one valid old call for each parameter: the effect at the lowest place that a test can replace (touch event, shell command, HTTP message, registry write) and the result. The same recording must come out afterwards, except for the repairs of KNOWLEDGE.md and the added notes, by id. A call without such a place is named in the report.

| Fixture | What changes | Stage |
| --- | --- | --- |
| `gesturehub`, `legacy` | `help` added, corrected texts, instructions | 3b, 3c |
| `gesturectl-help`, `gesturectl-usage-error` | generated help; the text of the error appears. Every command of the old help must be in the new one | 3b, 3c |
| `mac-cu` | `help` added; descriptions of act, browser, tutor; type of `expect.value`; instructions | 4c |
| `mac-cu-help` | real help instead of silence | 4c |
| `browserhub` and its three variants | `help` added; `console` leaves the enum; instructions | 5b |
| `browserctl-help`, `browserctl-no-args`, `browserctl-schema` | corrected lines | 5b |

**Command recording.** Stage 1 records, from the original commits, help, error text and exit code of the commands of `browserctl`, `gesturectl` and `mac-cu`, and names each omitted probe with a reason. Stage 6b must not start without it. Later changes of a recorded probe are listed with their ids in `docs/unified/contracts/commands-changes.tsv`. The new recording takes the place of `docs/unified/commands.json` in the same commit.

### Behavior of the old names

| # | Name | Check | From stage |
| --- | --- | --- | --- |
| G1 | `gesturectl` | `lease acquire`, `tap --lease`, `lease release` in three processes work with the app running and without it | 3 |
| G2 | `gesturectl mcp` | `app install` with a relative path uses the agent's folder | 3 |
| M1 | `mac-cu` | `browser` click and fill work with the browser behind another window: the page changes, the front app and the pointer do not | 4b |
| M2 | `mac-cu` | the first `browser` call on a browser that is not allowed shows the approval panel; "Don't Allow" stops the call for `apple_events`, `extension` and `devtools` | 4b |
| M3 | `mac-cu` | `browser` without an engine uses `apple_events` and the person's browser | 4b |
| M4 | `mac-cu` | a mode set in the Claude panel is used by the next `act`, and a mode set in the app shows in the panel | 4b (file), 9 (panel) |
| B1 | `browserctl mcp` | started by the launcher: the instructions say "Default backend chromium"; a call without an engine opens a session in the pinned Chromium, and the person's browser gets no new tab | 5 |
| B2 | `browserctl` | an existing profile in the launcher's home is used, and no second home is created | 5 |
| B3 | `browserctl` | `page` and then a click with its ref in two processes; `control take` in one process holds the agent back until `handback` in another | 5 |

M1 to M3 and `apple_events` checks are live checks. A check that an old name fails on the original commit too is reported, not repaired.

### Agent test

This is the acceptance test for the owner's rule: an agent can learn every feature in detail, misses none that exists, and claims none that does not. Stage 8c runs it with the development app; stage 10 runs it with the installed app.

- **Agents:** Claude, Codex and Gemini, each in two conditions: tools only, and tools with skills. The test server serves the real lists and `help`. It parses every other call and does not execute it. The agent has no file or shell access.
- **Questions:** 72. The 32 of the audit are the regression set, with truths rewritten for the final names; `browser-quiz-2` is repaired so that it asks about the new list, which cannot read the console of the signed-in Chrome. 40 held-out questions come from the final catalog, 16 of them (40%) about features that do not exist or do not work in the named situation. Their author has not worked on the surfaces, and the workers of the surfaces see them only after the first round.
- **Sessions:** a fresh session answers 6 unrelated questions, one after another. They cover all four areas, and no two concern the same action. The 12 groups are the same for all six combinations of provider and condition, but each combination starts at another position of the group. So every question is the first one in exactly one session of a round.
- **Grading:** the parser checks each proposed call. A model of another provider than the answering one grades the text against the truth. The integrator reads every failure and a sample of the passes.
- **Two numbers:** the result of all answers, and the result of the first answer of each session alone. Only the first answer shows whether an agent calls `help` without having learned it from an earlier question.
- **Pass:** no claimed feature that does not exist, no missed feature after a lookup, no invented parameter or value, in all answers.
- **After a failure** the surface or the question is repaired. Then all failed questions run again, and every question whose entry or text changed, for all providers and conditions. A question that failed in first place is asked first again. At the end one complete round runs with no change after it; that round decides. After three complete rounds without success the integrator reports the open failures to the coordinating session; nobody lowers the bar alone.
- **Report:** both numbers by provider and condition, tool calls and tokens for each question, and the audit's result beside it (12 and 19 of 32).
- **Cost:** a complete round is 72 / 6 × 3 providers × 2 conditions = 72 sessions, plus grading. The tokens are not measured. A pilot asks 6 questions in the six combinations (6 sessions) and reports tokens and tool calls for each question; the quota of each provider is checked before the first round.
- **Stage 10**, with the installed app: the held-out set only, tools with skills, three providers. That is 7 sessions for each provider, the last one with 4 questions, 21 in total. The mechanical checks cover the rest.

### Speed

| Start to first `tools/list` | Baseline median | Limit |
| --- | ---: | ---: |
| `gesturectl mcp` | 121.5 ms | 30 ms |
| `browserctl mcp` | 13.4 ms | 20 ms |
| `mac-cu` | 13.2 ms (handler only, not production start) | 20 ms |

`gesturectl` is slow because it creates `SimulatorHub` before it reads the command name: 77.6 ms of the measured 108.6 ms (DECISIONS, "Start-up time"). The merged client must not do this.

The limits are proposals. They apply to the median of five fresh starts when the app is already running, measured by the baseline's method in the same run as the original binaries, because the machine load changes. If the original is slower than its baseline in that run, the limit grows by the same factor. The first start of the app is reported separately.

## Stages

| # | Goal | Ends when (short; the brief has the full list) |
| --- | --- | --- |
| 1 | Six subtree imports, flat layout, one `Package.swift`. No behavior change | No baseline difference. The gates pass with an exact list of exceptions. TerminalUI and Swiftail tests give the same results before and after |
| 2 | Leases, tickets, refs and approvals belong to a connection; a running call ends before its resources go | The 11 checks of prototype 1 pass, and the same runner fails 7 of them on the stage 1 commit. A client that dies during a gesture hands over the device only after its last touch |
| 2b | Every wait and gesture takes the cancellation flag; events go through a sink that a test can replace; `closeInput()` | Each cancelled call ends within 100 ms with everything lifted. After `closeInput()` no event follows |
| 8a | Local builds are signed with the personal identity; the development app can be started beside the installed one | Two builds in a row meet the same code requirement. The development app writes only its own preferences and state folder |
| 3 | `HubServer`, `hub.sock`, thin client, reconnect, versions, device helper; `HubCatalog` | 30 clients in one app process. `kill -9` of the app with a holder, a waiter and a write by 2.3.0 in between. Update tests in both directions |
| 3b | Entries, strict input and honest results for gesture, input, inspect, app and their commands; `help` | 60 rows. Every audited wrong call is an error and sends nothing. Valid old calls give the recorded effects |
| 3c | The same for device, library, webinspector, physical; generated `gesturectl --help` | 53 rows. No simulator action without an entry. Every operating command goes through the lease gate |
| 8b | Colors, extension, Chromium scripts, runner sources and links in the bundle; release guard | Every `DW` color resolves in the packaged app; the installer passes `--dry-run`; the release script stops for the wrong team |
| 4a | Session, input route and approval owner are parameters. The queue stays | The overlap test fails before the change and passes after it. The 29 mac-pilot checks pass |
| 4b | Mac area in the server, coordinator, permission gate, `mac-cu` name. The queue goes | Two overlapping typing acts reach only their own apps. An old daemon cannot start beside the area. M1 to M4 |
| 4c | Entries, strict input and honest results for the Mac tools and `mac-cu`'s browser | All rows mac-*. `fill` without `text` leaves the field alone |
| 6a | No NIO | `Package.resolved` has no `swift-nio`. The 97 real-browser cases give the same results as on the original |
| 6b | No ArgumentParser | Help, errors and exit codes equal the command recording. No remote package is left |
| 5 | Browser area in the server, `browserctl` name, required `engine` | B1 to B3 and M1 to M3. The extension engine works with the two real executables. A denied approval stops the call |
| 5b | Browser entries, chromium commands over MCP, frozen new list | 32 rows. 13 tools in at most 21,504 bytes. Every example of the catalog parses |
| 7 | Three kinds of windows, one menu bar item | Closing one kind leaves the other two and all sessions unchanged. A new check covers the Mac menu section |
| 7b | A record of who asked for a boot and of the last use; one read-only view; a line to that session | Two sessions: the record names the one that booted, and only that one gets the line. A damaged registry is never "no leases" |
| 8c | One skill set with generated reference pages; agent test | A complete round of the agent test passes |
| 9 | Installed on this Mac; old names lead to the new app | One simulator, one Mac and one browser task by the old names and by the new one, in Claude and Codex |
| 10 | Duplicates and `Imported/` removed; notices, CI and docs merged | The acceptance list passes |

## Migration (stage 9)

It needs the owner at the Mac and a time when no agent runs, Orca included: agents write the files that change, and start the old services again. So the owner pastes the commands into Terminal. `scripts/migrate-local.py` does steps 1 to 6 with `--apply` and step 10 with `--one-server`. It names what still runs and stops; it ends no process and changes no plugin.

1. **Save** the installed apps, plugin versions, agent settings of Claude and Codex, both native-host manifests, both extension folders, and the BrowserHub launcher with its `bin` link.
2. **Stop** `browserctl remote serve`, the BrowserHub daemons and the mac-cu daemon. Two copies of one phone-link identity must never run.
3. **Install** the local build as `/Applications/GestureHub.app`. Import the browser home and the pinned Chromium from the old launcher into the app's settings. The home itself stays in place, with profiles, paired phones and node identity; do not copy it.
4. **Point the old names to the app.** Change only the command of the user-scope `mac-cu` entry. Replace the BrowserHub launcher by one that sets the same three variables and runs the app's `browserctl` link; the old BrowserHub plugin then needs no change. The `gesturehub` entry gets `--areas simulator`, so that no tool is listed twice. In Codex's `hooks.json` only the matcher of the one hook that shows the glow changes; its place stays, because Codex ties the person's trust to the place. Claude's settings need no change: the hooks come with the plugin.
5. **Native-host manifests:** rewrite `path` to the `browserctl` and `mac-cu` links in the app. Do not copy the old path. The loaded extensions stay; the person reloads each one once.
6. **WebKit profiles** are outside the browser home, in a folder for each app. Copy the stores to the folder of `dev.gesturehub.GestureHub` while both apps are closed, and check one signed-in profile. If it does not open, the person signs in again; the report says so.
7. **Plugin:** the GestureHub plugin has the skills of stage 8c and gets the hooks, with the three prefixes of DECISIONS, section 4, and an empty hooks override for Codex. Turn off the old mac plugin: its `setup.py` would build the old app again. The BrowserHub plugin stays on, because it declares the old server name.
8. **Permissions:** the person allows each one when a feature first asks. `modes.json` and `always-allow.txt` stay where they are.
9. **Check** with a new Claude session and a new Codex session: G1 to B3, the paired phone without a new pairing, and one task for each area.
10. **On a later day:** the single `gesturehub` server with every tool takes the place of the three entries (`--one-server`), the BrowserHub plugin goes off, and step 9 is repeated. An entry that does not start the server stops this step, so no agent loses its last working tools.

Undo: `--undo one-server`, then `--undo apply`. Each takes back only the run that it names, so a repeated command does no harm. An interrupted run can only go back. A settings file that an agent wrote since keeps what is new in it, and nothing that stood in a place is deleted. Then the person turns the old plugins on. The old grants are still valid, because nothing removed them. Copied WebKit stores do no harm.

## At publication (not part of this plan)

- mac-pilot: a last version whose plugin points to GestureHub, declares no MCP server, and whose `setup.py` and `--update` print where to go. BrowserHub: the same for its plugin and installers. Both before any archive.
- The `gesturectl` formula builds from this repository.
- Release notes name the new parameter names, because an agent that starts plain `gesturectl mcp` gets the new list. The skill of the same version must be published with it. `--areas simulator` keeps the old list.
- Move these documents out of `docs/` if they should not become web pages: GitHub Pages serves that folder from `main`.
- The old identifiers in the imported history are already public in the source repositories.

## Acceptance list

Each line can fail. "Script" lines run in `scripts/check.sh 10`; "Manual" lines are named checks with a recorded result.

| # | Check | How |
| --- | --- | --- |
| A1 | `swift package show-dependencies` lists no package; `Package.resolved` is absent | Script |
| A2 | No import breaks the layer table | Script |
| A3 | The baseline comparison shows only the allowed lines. The report names every skipped and not-run case | Script |
| A4 | Two clients: one exits, the other keeps its lease, ticket and refs | Script |
| A5 | With 30 MCP clients there is one app process that owns the socket | Script |
| A6 | A held foreground does not delay a device call, a read, or a `devtools`, `chromium` or `webkit` write. A background `act` waits, and the holder's chain survives | Script |
| A7 | An `apple_events` click queues behind a focus chain, and the chain survives | Manual: `foreground-queue` |
| A8 | A real click stops an agent's chain | Manual: `user-wins` |
| A9 | The new list has 13 tools, `help` included, and its tool array is at most 21,504 bytes, with the value lists and every unit that the name does not say, and without `$ref` | Script |
| A10 | `browser` without `engine` is refused by the new list | Script |
| A11 | `gesturectl`, `mac-cu` and `browserctl` give the recorded help, error text and exit code for every recorded command, except the probes in `commands-changes.tsv` | Script |
| A12 | The owner's hook fires for a call through `mac-cu` and through the new server; M4 holds in both directions | Manual: `old-hook` |
| A13 | On a Mac user with no grants, simulator work shows no prompt, also when an agent installs an app from Documents | Script (gate count) and Manual: `clean-user` |
| A14 | Release dry run: identifier, team, hardened runtime, one added entitlement, same DMG and cask names | Script; the real signature needs the release Mac |
| A15 | A local build picks the personal identity. `scripts/`, `Resources/`, `Package.swift` and the build settings contain no personal name, certificate hash or local path; a short list names each exception by file | Script |
| A16 | RemoteSudo accepts the local build with the release identifier for an `act` approval and for a phone takeover through `browserctl remote serve`, and refuses an ad-hoc build | Manual: `remote-approval`, after the FrolothRemote change |
| A17 | Each window closes, reopens and restores alone; no tabs join them | Manual: `three-windows` |
| A18 | `gesturectl serve` and the web hub of the app answer "unknown tool" for `act`, `get_app_state`, `tutor` and `browser` | Script |
| A19 | `kill -9` of the app and of a helper behaves as in stage 3 | Script |
| A20 | The start-up limits hold for all three names | Script |
| A21 | Licenses and notices of Swiftail (with its third-party notices), TerminalUI, the icons, ViewInspector, BrowserHub with FrolothBrowser, mac-pilot and mac-computer-use are in the app, and no link in them leads nowhere | Script |
| A22 | G1 to B3 of the old names | Script where possible, else Manual: `old-names` |
| A23 | Two overlapping typing acts, one in front and one in the background, reach only their own apps | Manual: `two-typists`; the routing also as Script with a test event output |
| A24 | A client that dies during a gesture: the next holder gets the device only after the last touch | Script |
| A25 | With the Mac area running, an old mac-cu client gets an error and no old daemon starts | Script with test paths, Manual once |
| A26 | An approval child that exits 0 without a reply is a refusal | Script |
| A27 | Update from 2.3.0: a new client replaces an old app without windows; an old client runs the new file | Script |
| A28 | The packaged app resolves every `DW` color and one icon of each set, and the extension installer passes `--dry-run` | Script |
| A29 | Every action that MCP or a CLI can reach has an entry, and every entry has a handler or is `unsupported` | Script (compiler and test) |
| A30 | Every example parses; every declared error is produced once; every declared parameter is read; help, schemas and reference pages equal the catalog | Script |
| A31 | A skill, tool text or instruction that names something outside the catalog fails the check `names` | Script |
| A32 | Each of the 198 rows of KNOWLEDGE.md has a passed test with its id | Script |
| A33 | Old lists: valid calls give the recorded effects and results; differences are the repairs and the listed notes, texts and errors | Script |
| A34 | With an older app, a newer client describes only what will run; with an equal version, `help` gives the live state for: no lease, wrong family, missing permission, engine not installed | Script |
| A35 | Asking `help` and reading states shows no prompt on a Mac user without grants | Script (gate count), with A13 |
| A36 | The agent test passes: a complete round with the development app (8c), and the held-out set with the installed app (10) | Named report |

## Blockers and the way through

| Blocker | Way through |
| --- | --- |
| RemoteSudo refuses the merged app | The FrolothRemote session makes the change in DECISIONS, section 6. Until then the Mac dialog approves. Only A16 waits |
| PacePup refuses the new activity feed | A request to its session (DECISIONS, section 6). If it is not done, stage 9 reports the loss and goes on |
| Old permissions do not move | One guided approval per permission: for the development app in 4b, for the installed app in 9 |
| The release certificate is not on this Mac | Stage 8b adds the guard; the final signed build runs on the release Mac when the owner asks for a release |
| The two trackpad halves are not committed | Stage 7 waits for both. No other stage does |
| The agent test needs three providers with enough quota | 8c measures the tokens first. A pool at 20% or less gets no parallel runs; the round then takes longer |

## Question for the owner, at publication

Should GestureKit, GestureStageKit, TerminalUI, mac-pilot and BrowserHub be archived or stay as mirrors? The other admin is affected. No stage waits for the answer.
