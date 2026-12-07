# Capability ledger

Index of GestureHub capability by OS / Xcode / runtime, with the evidence behind each row. Rows only restate evidence that a
merged pull request, a test suite or the upstream mac-pilot ledger recorded; combinations nobody ran are `not measured`.
Update a row when a validation changes it.

Status: `Delivered` = a run records it working; `Refused` = GestureHub declines it on purpose; `Gap` = recorded as unproven,
partial or unavailable; `not measured` = no run covers it.
Evidence: `simulator run` = real Simulator; `device run` = real hardware; `unit` = Swift Testing / XCTest with fakes or pure
functions; `build` = compiles or links only; `upstream` = measured in mac-pilot before the port (the Swift port itself is not
yet measured there).

Host for every GestureHub row unless noted: macOS 27.2.1 (26B131), Xcode 27.2 (27B48), arm64. Simulator runtimes installed:
iOS 27.2 (24B114), watchOS 27.2 (24S116).

## Simulator input and control

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| N-finger touch, tap, drag, swipe, pinch, rotate, edge swipe | host / iOS 27.0 | Delivered | simulator run (GestureLab self-test) | `ARCHITECTURE.md` limits section |
| N-finger touch on other iOS runtimes | other than iOS 27.0 | not measured | none | `ARCHITECTURE.md` |
| Hardware buttons, Watch crown/side, TV remote, Vision Pro gaze/pinch/camera | host / runtimes in `ARCHITECTURE.md` | Delivered | simulator run | `ARCHITECTURE.md` device table |
| Vision Pro two-hand rotation | same | Gap (not confirmed) | simulator run | `ARCHITECTURE.md` limits |
| iPhone Duo live hinge angle (`liveHingeAngle`, XPC `monitormotion`) | host / iOS 27.x Duo | not measured (falls back to last sent position) | unit | PR #9 |
| Foldable rotation through `orientation-picker-control`; non-foldables through `devicectl` | same | not measured on a live Duo | unit | PR #9 |
| iOS 26.5 single-display selection (`backlightState unknown` + `primary`) | iOS 26.5 | Delivered (parser) / not measured live | unit | PR #9 |
| Keyboard language switch, hardware keyboard, auto/keys typing | host / iOS 27.0 | Delivered | simulator run (24/24, 29/29) | `ARCHITECTURE.md` keyboard section |

## Simulator inspection

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| AX tree read, per-client delta, `axWait`, `axPerform(.press)`, `axTap`, numbered guide overlay | host / iOS 27.2, iPhone 18 Pro simulator, Settings | Delivered | simulator run (16 elements in 67–394 ms; wait 648 ms) | PR #12 |
| AX secure text field redaction on a live field | same | not measured (unit-tested gate) | unit | PR #12 |
| AX frames in landscape / rotated | same | Gap (frames are portrait guest points) | simulator run | PR #12 |
| AX with concurrent simulators, other Xcode builds | other | not measured | none | PR #12 |
| App unified log stream, `--console-pty` console, capability probe, `simctl addmedia` photos | host | not measured live (parsers unit-tested) | unit | PR #9 |
| 1x JPEG screenshot (`inspect screenshot`): 402×874 JPEG 31406 B from a 1206×2622 frame; PNG with numbered AX guides 87393 B | host / iOS 27.2, iPhone 18 Pro simulator | Delivered | simulator run | PR F |
| First touch of each new process or MCP session takes ~10 s (later gestures 66–155 ms); same in the unchanged CLI path | same | Gap (pre-existing; cause not measured) | simulator run | PR F |

## Coordination and budget

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| Lease / protect / pool, per-process release | host | Delivered | unit + CLI | `ARCHITECTURE.md`, `LeaseTests` |
| Boot ceiling from RAM/disk, Previews slot, `budget.json`, external occupation signals (fail-safe) | host | Delivered | unit (15 tests) + `gesturectl budget --json` run in PR F | PR #10, PR F |
| Idle shutdown | host | Delivered (opt-in) | unit | PR #10 |
| Agent identity and handoff request / decline / release / notices | host | Delivered | unit | PR #10 |

## Web inspector and sensor replay

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| WKWebView/Safari targets over `webinspectord_sim` and USB lockdown: list, eval, navigate, reload, screenshot, console, network, cookies | host | not measured live | unit (framing, redaction) | PR #11 |
| Secret redaction of headers, cookies, URL query/fragment, JSON bodies | n/a | Delivered | unit | PR #11 |
| Sensor replay staging, simulator (lease check, symlink escape refusal, read-back, `.ready`) | host | Delivered | unit | PR #11 |
| Sensor replay staging, device (`devicectl copy` round trip) | host | not measured | unit (fake backend) | PR #11 |
| `Packages/SensorReplay` SDK (5 channels, `.ready` → `.claim`, delete after decode) | iOS 17+ / watchOS 10+ / macOS 14+ | Delivered | unit (10 XCTest) | PR #11, PR F |

## Physical devices

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| CoreDevice symbol probe, `DeviceManager.shared` / `devices` / `description` | host | Delivered (read-only) | build + live probe (7 devices listed) | PR #13 |
| iPhone USB/network: list, allow, screenshot, tap, swipe, Home/volume buttons, digit `type` | macOS 27.2 / Xcode 27.2 / iOS 27.2 | Delivered upstream; not measured in GestureHub | upstream device run | mac-pilot ledger |
| Apple Watch: list/allow/screenshot, tap, swipe | macOS 27.2 / Xcode 27.2 / watchOS 27.2 | Delivered upstream; not measured in GestureHub | upstream device run | mac-pilot ledger |
| Encrypted XCTest runner (AES-256-GCM frames, USB loopback, container-file transport) | host | Delivered (frames) / runner builds unsigned for iOS and watchOS / not run on hardware | unit + build | PR #13 |
| Locked device input, landscape raw HID, iPad raw HID, Watch keyboard and buttons | n/a | Refused | unit | PR #13 |
| Device names instead of UUIDs in `allow` | n/a | Refused | unit | PR #13 |
| Approval, Settings and installer apps as XCTest targets | n/a | Refused | unit | PR #13 |
| Device Hub `view` | n/a | Refused (XCTest UI automation instead) | upstream | mac-pilot ledger |

## MCP server

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| v2: 8 domain tools (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`); object results as `structuredContent` plus a one-line text summary (≤ 140 chars, no duplicate JSON); AX tree and logs as text only | host | Delivered | unit (`MCPServerV2Tests`) + live session from the release binary | PR F |
| `--legacy-tools` results: compact JSON in `content[0].text`, no `structuredContent`; `gesturectl … --json` prints one compact line | host | Delivered | unit + release binary | PR F |
| `tools/list` size: v2 vs legacy | host | Delivered: legacy 14431 B → v2 7771 B (46.2% smaller, compact JSON) | unit + release binary | PR F |
| `--legacy-tools`: original 41 tools, same names | host | Delivered | unit | PR F |
| Physical calls off the main thread (serial queue; main run loop kept turning) | host | Delivered | unit (`offMain`) | PR F |
| End-to-end v2 session from the release binary: acquire, list, app launch, describe (then `No AX change`), tap by AX `target` with `describe`, wait, swipe with `describe`, JPEG/PNG+guides screenshot, home button, caps, logs, `physical list`, release | host / iOS 27.2, iPhone 18 Pro simulator | Delivered | simulator run | PR F |
| v2 `webinspector`, `physical` input and XCTest actions, `app sensor_replay` through MCP | host | not measured | unit (dispatch only) | PR F |

## Non-goals

| Capability | Status | Reason |
| --- | --- | --- |
| macOS desktop app control through TCC Accessibility (AX on Mac windows) | Refused | GestureHub needs zero macOS TCC grants; mac-computer-use covers desktop apps |
| Chrome / desktop browser automation | Refused | Out of scope; `webinspector` covers WKWebView and Safari pages on simulators and devices only |
| OpenAI `decide` / `verify` (sending screen data to a third-party model) | Refused | No external model calls from GestureHub |
| LLDB-based 3D view hierarchy inspection and live view edits | Refused in core | Needs a debugger attach; stays outside GestureKit |
| HomePod simulator | Refused | Xcode ships no HomePod simulator |
