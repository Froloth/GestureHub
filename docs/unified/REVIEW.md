# Independent review of the plan: what changed

Review of `3d812ff`, 2026-12-23: 57 findings, 55 confirmed, 2 refuted. Every id appears once. Findings with the same cause share a row. "Stage 1" means that the stage 1 worker has its own ruling; the documents record the result. **Differs** marks a row where the plan does not follow the proposed fix, with the reason.

| Findings | Subject | Changed where |
| --- | --- | --- |
| ownership-1 | Concurrent acts can type into the wrong app | New stage 4a makes session, route and approval owner parameters while the queue still exists; 4b removes the queue. ARCHITECTURE, Coordination: sections include reads. A23 |
| ownership-2 | A background act can end the holder's chain | ARCHITECTURE, Coordination: a background `act` waits as today. A6; 4b end check |
| ownership-3 | Resources are released while a call runs | ARCHITECTURE, "Connections own things": stop, wait, fence, then release. Stage 2; A24 |
| ownership-4 | A ticket with the client PID blocks the queue | Same section: tickets carry the server PID. Stages 2 and 3 test a waiter |
| ownership-5 | Nothing proves a reconnect after a crash | Same section: the client shows its tokens; no separate secret. Stage 3 test with a write by 2.3.0 |
| ownership-6 | One-shot leases and HTTP clients | Same section: token leases are detached; one owner header is one connection; one-shot simulator commands stay in their process. G1 |
| ownership-7 | Element numbers and the control lease belong to the browser session | Same section, ownership table. B3 |
| ownership-8 | Old clients start the old daemon again | ARCHITECTURE, "Old daemons": the app holds the old socket and BrowserHub's lock. Stages 4b and 5; A25 |
| ownership-9 | One worker per connection blocks other areas | ARCHITECTURE, Coordination: one reader, one worker per area. Stage 3; 4b end check |
| ownership-10 | The order does not cover resources held between calls | ARCHITECTURE, Coordination: the sentence is limited to one call; the time limits stay |
| ownership-11 | Two names for one Chromium session | ARCHITECTURE, resource table: the key is the string of `HostedEngine.resource`. Stage 5 test |
| ownership-12 | `act` cannot operate GestureHub's own windows | DECISIONS, section 6: accepted difference; the refusal names GestureHub. Stage 4b |
| permissions-1, sequence-3 | Stage 3 cannot start the server in the app | PLAN, Rules: one reviewed call in the launch code, the rest in a new file; development app instead of `--no-app`. No child flags in the app are needed, because panels run in the app. Stages 8a and 3 |
| permissions-2 | Browser approval disappears | ARCHITECTURE, MCP table. `mac-cu` keeps its own code; the new list gets a `BrowserHost`. Stage 5; M2 |
| permissions-3, compatibility-2, sequence-8 | The extension engine refuses the merged app; copied manifests start the old binary | ARCHITECTURE, MCP: peer check by bundle signature; both extensions stay served. Stages 4b and 5 with `extension-live-check`; Migration steps 1 and 5 |
| permissions-4 | The phone handoff asks as `gesturectl` | ARCHITECTURE, Permissions: the request goes through the app. Stage 5; A16 with a phone takeover |
| permissions-5 | The RemoteSudo request is too wide | DECISIONS, section 6: new request text with a separate, narrow rule |
| permissions-6, compatibility-8 | PacePup's activity feed | `MacControl` keeps the publisher and its path; request to PacePup in DECISIONS, section 6; PLAN, Blockers; stage 9 reports a loss |
| permissions-7 | WebKit profiles open signed out | Migration steps 3 and 6: the home stays in place, the stores are copied once and checked |
| permissions-8 | Old client or old app after an update | ARCHITECTURE, "Hello and versions". Stage 3; A27 |
| permissions-9 | Simulator file actions move to the app | ARCHITECTURE, "Host files": the client resolves paths, and runs calls with protected paths itself. This needs no exception from the owner's rule on prompts. Stage 3; G2; A13 |
| permissions-10, compatibility-3 | `mac-cu` clicks change from page script to real input | DECISIONS, section 4: mac-cu's `Browser.swift` serves the old name until it is retired. M1 to M3. **Differs** from an option in BrowserKit: the old name also has its own approval, DevTools profile, extension, Safari `js` and text input rules, and an option would copy them all |
| permissions-11 | Refuted: A18 does not cover the web hub in the app | The design has no such route. A18 and stage 5 include the web hub anyway, because it costs one request |
| dependencies-1, compatibility-1, sequence-1 | Inherited word gates fail after the import | Stage 1; DECISIONS, section 1, "Inherited gates". These documents no longer contain such a word. **Differs** in one point: no owner question about the old organization name, because it is already public in the source repositories (PLAN, "At publication") |
| dependencies-2, sequence-2 | Purity and lint tests scan every folder | Stage 1; ARCHITECTURE, Targets (flat layout); DECISIONS, section 1. New Swift 6 base targets join the gates, except `HubInput` |
| dependencies-3, sequence-5 | NIO stage misses files; parallel stages share files | PLAN, Order: 6a after 3, 6b after 6a, 5 after both, 7 after 5. 6a owns the two extra files, `listen` and `adopt`, and a test server (DECISIONS, section 5) |
| dependencies-4 | Quitting a second GestureHub counts as Allow | ARCHITECTURE, Permissions: panels in the app, explicit reply only. Stage 4b; A26 |
| dependencies-5 | BrowserHub expects one executable for daemon, CLI and host | Stage 5, steps 1, 4 and 6; it now owns `ABClient` and `AutomatedChromeCLI`, because 6a and 6b are finished. ARCHITECTURE, Process: `--as` |
| dependencies-6 | Colors, installer and extension files are missing in the bundle | New stage 8b, before 5 and 7. A28 |
| dependencies-7 | Icons disappear when the views move | Stage 7, step 6; A28 |
| dependencies-8 | Swiftail updates after the move | DECISIONS, section 1. **Differs** from a permanent `Vendor` folder: tried in a scratch clone, three upstream commits apply to the flat layout, and all 12 folders equal upstream |
| dependencies-9, compatibility-9 | `SwiftailBase` product is missing | ARCHITECTURE, Targets; stage 1 |
| compatibility-4, sequence-9 | The launcher's settings are lost; agents move to the signed-in browser | DECISIONS, section 4; Migration steps 3 and 4: the launcher stays, home and pin become app settings. B1 and B2 |
| compatibility-5 | Phone pairing is missing from the migration | Migration steps 2, 3 and 9: stop `remote serve`, use the home in place, check the paired phone |
| compatibility-6 | Two copies of the mode and allow files | ARCHITECTURE, Permissions: one copy at the old place. M4; A12 |
| compatibility-7 | A plugin that starts `mac-cu` changes the tool prefix; nobody owns the last plugin versions | DECISIONS, section 4; Migration steps 4 and 7; PLAN, "At publication"; stage 9 prepares both versions. **Differs** from shells in stage 9: the old mac plugin loads from its own repository, which this plan may not push, so it is turned off |
| sequence-4 | Fixtures and rules use `--no-app` | PLAN, Rules (development app) and Baseline comparison: fixtures also run through the app; the new list is a separate contract |
| sequence-6 | Signing comes too late | New stage 8a, before stage 3 |
| sequence-7 | Refuted: `mac-cu` has no browser tool in stage 4 | `Browser.swift` moves with `MacControl`. ARCHITECTURE and stage 4b now say so |
| sequence-10 | Files that are not Swift targets have no destination | FILES.md; stage 10 end check |
| sequence-11 | Half of the trackpad work is in GestureStageKit | PLAN, "Changes from outside", Blockers; stage 7 end check |
| sequence-12 | `git am --directory` cannot find moved files | DECISIONS, section 1; `allowed/ported.txt`; PLAN has a rule for the two waiting branches. **Differs** from `git merge -Xsubtree`: tried, it stops with a modify/delete conflict on a moved file, while patches split by place apply |
| sequence-13 | Undo works only for the newest stage; migration saves too little | PLAN, Rules: newest first. Migration step 1. **Differs** from a tag before each stage: `<merge>^1` marks the same place, and this plan makes no tags |
| sequence-14 | The "two menu checks" do not test the menu | PLAN, allowed differences: exception removed. Stage 7: new check |
| sequence-15 | A15 cannot pass | A15 is limited to scripts, resources and build settings |
| sequence-16 | TerminalUI and Swiftail tests are not measured | Stage 1, step 8; stage 10 end check |

## Second input: what agents can learn

The audit of 2026-12-23 has 198 rows: 86 hidden features, 44 statements reported as false (one refuted) and 68 silent cases. KNOWLEDGE.md decides each one. This table shows where its rulings are.

| Subject | Changed where |
| --- | --- |
| One catalog; parser, lists and help from it | ARCHITECTURE, "Capability catalog"; DECISIONS, section 9. Mechanism: stage 3 |
| Details on demand, search, `unsupported`, live state | ARCHITECTURE, "Looking things up"; first list in KNOWLEDGE.md |
| Older or newer client | ARCHITECTURE, "Hello and versions"; A34 |
| Strict input, honest results, no destructive default | ARCHITECTURE, "Input and results"; stages 3b, 3c, 4c, 5b |
| One meaning for each parameter name | KNOWLEDGE.md, "New parameter names"; stage 5b check |
| Old names: exact valid calls, listed differences | PLAN, "Named changes"; the repairs in KNOWLEDGE.md; A33 |
| Skills | stage 8c, check `names`; A31 |
| Agent test | PLAN, "Agent test"; stages 8c and 10; A36 |
| UDID letter case (security) | stage 2, step 7 |
| Runner sources missing in the app | stage 8b, step 4 |

Rows sequence-4 and sequence-14 above are affected: the new list now has 13 tools, and named contract differences exist in 3b, 3c, 4c and 5b.

## Third input: the review of stage 1

The review of `70a8bb2` compared the code with the briefs. Each finding was checked against the code before use. None was rejected as a whole; the column "Differs" names the corrections.

| Finding | Changed where | Differs from the proposal |
| --- | --- | --- |
| planfit-1, gates-2 | merge commit; `identifiers.json`; PLAN, Blockers | |
| planfit-2 | new stage 2b; stage 2, step 5 | `runner.test` already takes the flag; only its screen check and its callers do not. More functions wait than the finding lists: `press`, typing, controls, hinge, `axTapVerified`, `axReplaceText`, monkey run |
| planfit-3 | stage 2, step 1; DECISIONS, section 2 | each running call gets its own flag, because `cancelled` must stop one call |
| planfit-4, 21 | PLAN, "What only the integrator edits" | the scripts come from stage 1 |
| planfit-5 | stage 2, Manifest; PLAN, Manifest rule | stage 2 makes the lines itself |
| planfit-6 | stage 2, step 8; ARCHITECTURE; PLAN, allowed differences | the release at `stop()` is a named change. `stop()` runs on the app's main thread, so it does not wait; `gesturectl serve` does |
| planfit-7 | stage 2, step 2 | the budget must ignore the server's processes as well as the client's: the server starts `simctl` children with a UDID |
| planfit-8 | stage 2, first end check | |
| planfit-9, 11, 12 | stage 8a | |
| planfit-10 | stage 8a, steps 6 to 8; DECISIONS, section 6 | `CFFIXED_USER_HOME` does not redirect `UserDefaults` (measured), so the development app gets its own identifier |
| planfit-13 | ARCHITECTURE, Token row; stage 2, step 6 | |
| planfit-14 | stage 2, step 7 | |
| planfit-15 | stage 8a, step 2; stage 8b, step 6 | |
| planfit-16, records-1, records-8 | FILES.md is the only table | |
| planfit-17 | ARCHITECTURE, targets; DECISIONS, sections 1 and 5; stage 1 | |
| planfit-18 | DECISIONS, section 1; stage 4b, step 2 | the gate does not refuse `Unmanaged`; it refuses four concurrency markers and lint suppressions |
| planfit-19 | PLAN, Rules | |
| planfit-20 | stages 6a and 6b | the mobile package file also pins ArgumentParser, which 6b removes |
| planfit-22 | stage 2, end checks; Manifest of 3, 4b and 5 | |
| records-2 | stage 8b, step 3 | links at the old paths instead of an edit of the exporter, which lane C owns at that time |
| records-3 | DECISIONS, section 1 | |
| records-5 | PLAN, "Before 7"; stage 7 | |
| records-4, 6 | stage 8b, step 5; A21 | |
| records-7 | DECISIONS, section 1 | |
| evidence-7 | stage 8a, step 1 | |
