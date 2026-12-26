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
iOS 27.2 (24B114), iOS 27.2 for iPhone Duo (24B91016s), watchOS 27.2 (24S116).

## Simulator input and control

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| N-finger touch, tap, drag, swipe, pinch, rotate, edge swipe | host / iOS 27.0 | Delivered | simulator run (GestureLab self-test) | `ARCHITECTURE.md` limits section |
| N-finger touch on other iOS runtimes | other than iOS 27.0 | not measured | none | `ARCHITECTURE.md` |
| Hardware buttons, Watch crown/side, TV remote, Vision Pro gaze/pinch/camera | host / runtimes in `ARCHITECTURE.md` | Delivered | simulator run | `ARCHITECTURE.md` device table |
| Vision Pro two-hand rotation | same | Gap (not confirmed) | simulator run | `ARCHITECTURE.md` limits |
| iPhone Duo hinge: `hinge` moves the posture (SpringBoard display tool) and the hinge sensor (`hinge-slider-control`), and waits until a fresh `monitormotion` read agrees (±10°). Read from a new process after each set: open 180°, book (target 100°) 104.1°, closed 0°, 0.25 → 42.7°, 0.75 → 130.4°; lit display follows (open/book inner 2007×2853, closed outer 1398×2034); set takes 1.6–2.1 s | host / iOS 27.2 Duo (24B91016s) | Delivered | simulator run + unit (`hingeSensor*`) | GH #23 |
| Before #23 the live hinge always read 0° (`isAngleValid true`): the display tool does not move the sensor, and vendor reports on a new XPC connection per report were dropped after the first one in a process | same | Fixed (cached digitizer connection per device, reopened once on an XPC error) | simulator run + unit | GH #23 |
| Foldable rotation through `orientation-picker-control` in one process: landscapeLeft, portrait, landscapeRight, portrait → inner display rot0, rot90, rot180, rot90 (before #23 only the first request landed) | same | Delivered | simulator run | GH #23 |
| Foldable rotation right after a `hinge` change: `orientation-picker-control` reports are ignored, also on a new connection and sometimes in a new process; a later slider move once cleared it. Cause not isolated | same | Gap | simulator run | GH #23 |
| Non-foldable rotation through `devicectl` | host | not measured on a live run | unit | PR #9 |
| `gesturectl record` on Duo: QuickTime `.mp4`, HEVC; inner 2006×2852 3.013 s (17738 B), outer after `hinge closed` 1398×2034 3.012 s (30449 B); CLI 3.95 s for a 3 s clip | same | Delivered | simulator run | GH #23 |
| iOS 26.5 single-display selection (`backlightState unknown` + `primary`) | iOS 26.5 | Delivered (parser) / not measured live | unit | PR #9 |
| Keyboard language switch, hardware keyboard, auto/keys typing | host / iOS 27.0 | Delivered | simulator run (24/24, 29/29) | `ARCHITECTURE.md` keyboard section |

## Simulator inspection

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| AX tree read, per-client delta, `axWait`, `axPerform(.press)`, `axTap`, numbered guide overlay | host / iOS 27.2, iPhone 18 Pro simulator, Settings | Delivered | simulator run (16 elements in 67–394 ms; wait 648 ms) | PR #12 |
| AX secure text field redaction on a live field | same | not measured (unit-tested gate) | unit | PR #12 |
| AX frames in landscape / rotated | same | Gap (frames are portrait guest points) | simulator run | PR #12 |
| AX follows the lit Duo display: outer app frame 466×678 pt, inner 669×951 pt; the same fixture elements at the same points on both | iOS 27.2 Duo (24B91016s) | Delivered | simulator run | GH #23 |
| AX in landscape on Duo | same | not measured (blocked by the rotation Gap above) | none | GH #23 |
| AX with concurrent simulators, other Xcode builds | other | not measured | none | PR #12 |
| App unified log stream, `--console-pty` console, capability probe, `simctl addmedia` photos | host | not measured live (parsers unit-tested) | unit | PR #9 |
| 1x JPEG screenshot (`inspect screenshot`): 402×874 JPEG 31406 B from a 1206×2622 frame; PNG with numbered AX guides 87393 B | host / iOS 27.2, iPhone 18 Pro simulator | Delivered | simulator run | PR F |
| First touch of each new process or MCP session takes ~10 s (later gestures 66–155 ms); same in the unchanged CLI path | same | Gap (pre-existing; not reproduced in #23) | simulator run | PR F |
| Touch latency, release MCP, warm boot: first tap of a session 355–368 ms (Duo, 3 runs), later taps 63–74 ms; first tap right after boot 928 ms and 1770 ms (iPhone 18 Pro, 2 sessions); CLI one-shot tap 593–632 ms. Split: first `simctl spawn` of a boot 969 ms (then 133 ms), helper spawn → ready 267–304 ms, digitizer query < 1 ms. The only 10 s bound in the path is the helper's `ready` wait; whether the old ~10 s was that wait is not proven | iOS 27.2 iPhone 18 Pro (24B114) and Duo (24B91016s) | Delivered (measured) | simulator run | GH #23 |

## Coordination and budget

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| Lease / protect / pool, per-process release | host | Delivered | unit + CLI | `ARCHITECTURE.md`, `LeaseTests` |
| Boot ceiling from RAM/disk, Previews slot, `budget.json`, external occupation signals (fail-safe) | host | Delivered | unit (15 tests) + `gesturectl budget --json` run in PR F | PR #10, PR F |
| Global `sim-budget-gate.sh` hook, unmodified, with `SIM_PILOT_BIN=gesturectl` and an isolated `GESTUREHUB_STATE_DIR`: with room, `simctl boot`, `xcodebuild test … id=`, `eyebuild lock -- simctl boot` pass (rc 0, empty output); with `budget.json` ceiling 1 and one booted device they are denied (`permissionDecision: deny`); an already booted UDID, `generic/platform=iOS Simulator`, `RunProject` with a free booted device and non-boot commands pass. `budget --would-boot` returns exit 3 when full and the keys the hook reads | host | Delivered | hook run (read-only) | GH #23 |
| Idle shutdown | host | Delivered (opt-in) | unit | PR #10 |
| Agent identity and handoff request / decline / release / notices | host | Delivered | unit | PR #10 |

## Web inspector and sensor replay

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| WKWebView targets over `webinspectord_sim`, through MCP v2 with a lease: list (with `ref`), eval 5 (1315 ms first call), awaited promise, navigate, reload, screenshot (JPEG 57707 B, 402×640 viewport), console, network with headers and bodies, cookies | host / iOS 27.2, iPhone 18 Pro (24B114), debug fixture on a loopback page | Delivered | simulator run | GH #23 |
| Live redaction: query `token`, `Authorization` header, `access_token` in a JSON response body and cookie values hidden; cookie values shown only with `values: true`. Request bodies are not captured | same | Delivered | simulator run | GH #23 |
| `webinspector` eval/navigate/screenshot on a simulator without a lease, or on a protected simulator | same | Refused | simulator run + unit | GH #23 |
| `webinspector` over USB lockdown | host | not measured (no USB device with an inspectable page attached); the physical allowlist gate is unit-tested | unit | PR #11, GH #23 |
| Secret redaction of headers, cookies, URL query/fragment, JSON bodies | n/a | Delivered | unit | PR #11 |
| Sensor replay staging, simulator (lease check, symlink escape refusal, read-back, `.ready`) | host | Delivered | unit | PR #11 |
| Sensor replay staging, device (`devicectl copy` round trip) | host | not measured | unit (fake backend) | PR #11 |
| `Packages/SensorReplay` SDK (5 channels, `.ready` → `.claim`, delete after decode) | iOS 17+ / watchOS 10+ / macOS 14+ | Delivered | unit (10 XCTest) | PR #11, PR F |

## Physical devices

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| CoreDevice symbol probe, `DeviceManager.shared` / `devices` / `description` | host | Delivered (read-only) | build + live probe (7 devices listed) | PR #13 |
| iPhone USB/network: list, allow, screenshot, tap, swipe, Home/volume buttons, digit `type` | macOS 27.2 / Xcode 27.2 / iOS 27.2 | Delivered upstream; not measured in GestureHub (no effect on a device screen was observed) | upstream device run | mac-pilot ledger |
| `physical list --json` (read-only): 7 paired devices, states `disconnected` (network) and `unavailable`, none with a live tunnel | host | Delivered | live read | GH #23 |
| `connectionState: disconnected` with `transport: localNetwork` is not "unreachable": a CLI `physical tap <UUID>` to such a device brings the tunnel up and submits the input (barrier 15 ms). The CLI names one UUID per command, so that is the allow | host | Delivered (submission only; screen effect not observed) | live run (one tap) | GH #23 |
| MCP `physical` tap/screenshot before `allow`, `allow` by name, `allow` of an unknown UUID | host | Refused | live run + unit | PR #13, GH #23 |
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
| v2 `webinspector` through MCP (rows in "Web inspector and sensor replay") | host / iOS 27.2 | Delivered | simulator run | GH #23 |
| v2 `physical` input and XCTest actions on hardware, `app sensor_replay` through MCP | host | not measured | unit (dispatch only) | PR F |

## 3D view inspector (`Packages/ViewInspector`, GestureHub app only)

Details: `docs/VIEW_INSPECTOR.md`. The helper pins Xcode 27.2 (27B48) and the iOS 27.2 runtime build 24B114.

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| Menu **기기 › 3D 뷰 검사…** opens the window without a capture; no `lldb`, `debugserver` or Python child after 3 s and after close; app in front not traced or stopped | host / iOS 27.2, iPhone 18 Pro (24B114) | Delivered | app self-test (`--view-inspector-selftest`, 8/8) | GH #23 |
| Capture of a debug-signed (`get-task-allow`) UIKit + WKWebView app: 17–22 nodes, `UILabel` and `WKWebView`, 8.1–9.8 s per capture | same | Delivered | simulator run | GH #23 |
| `alpha` edit with readback (pixel change), restore, release (`cleanupVerified`); 0 helper processes left | same | Delivered | simulator run | GH #23 |
| Edit with a stale expected value; restore after the app changed the value itself | same | Refused (`conflict`, `notEntered`) | simulator run | GH #23 |
| `hidden` edit, SwiftUI graph, textures on warm captures (0 textures on captures 2–4) | same | not measured | none | GH #23 |
| SpringBoard and other system or runtime processes | iOS 27.2 | Refused (admission, 2 ms) | simulator run + unit | GH #23 |
| Runtimes other than build 24B114 (the Duo runtime 24B91016s included) | iOS 27.2 Duo | Refused (`unsupported`, `neverDispatched`, 556 ms) | simulator run | GH #23 |
| Fixed in #23: non-external lambda counted as a second resident export (every post-capture edit refused); `alpha` Float32 readback made edits `outcomeUncertain` | same | Fixed | simulator run + unit | GH #23 |
| macOS TCC grants | host | none requested during the live run (front PID from in-guest Simulator AX; LLDB attaches only to a `get-task-allow` Simulator process) | simulator run | GH #23 |

## Turbo runtime, 3D foldable stage and cross-platform Web Hub (v2.1 - v2.2)

| Capability | OS / Xcode / Runtime | Status | Evidence | Source |
| --- | --- | --- | --- | --- |
| 0.0% CPU instant freeze & thaw (`SimulatorFreezeManager`, `gesturectl freeze` / `thaw` / `frozen`): atomic `SIGSTOP` / `SIGCONT` across `launchd_sim` tree, `<10 ms` wake, automatic thaw on shutdown and `⌘0` reset | host / iOS 27.2 (24B114, 24B91016s) | Delivered | simulator run + unit | PR #33, PR #34, PR #39 |
| Apple Silicon Vision OCR (`gesturectl ocr`, `ocr tap <text>`): CPU/GPU-pinned `VNRecognizeTextRequest` avoids 27.4 s ANE cold graph compile in one-shot CLI calls; full Retina frame OCR in `0.26 s` | host / iOS 27.2 | Delivered (measured: 0.26 s) | simulator run + unit | PR #34 |
| Proxy-free in-process `URLSession` network capture & HTTP/failure mocking (`SimNetInterceptor.dylib`, `gesturectl net capture|log|mock-add|mock-list|mock-clear`): status codes (`503`), artificial latency, `offline`/`timeout`/`dns`/`reset`/`tls`/`refused` without MITM certificates | host / iOS 27.2 | Delivered | simulator run + unit | PR #34 |
| Simulator process tree (`gesturectl ps`) & CPU sampling profiler (`gesturectl profile --format speedscope|gecko|text`) | host / iOS 27.2 | Delivered | simulator run + unit | PR #34 |
| APFS Copy-on-Write instant simulator snapshots (`gesturectl saved save|restore|list|delete`) & Mach-O `LC_UUID` slice fingerprint install cache (`gesturectl app-cache`, `<5 ms` skip when unchanged) | host / APFS | Delivered | simulator run + unit | PR #34 |
| Automated HIG Accessibility Audit (`gesturectl ax audit`, Inspector `접근성` tab `⌥⌘5`): 44×44 pt hit targets, missing/duplicate labels, screen clipping, 0-100 score | host / iOS 27.2 | Delivered | simulator run + unit | PR #33 |
| Biometrics (`gesturectl biometric`), Apple Watch pairing (`gesturectl pair`) & hand gestures (`watch-gesture`), batch environment (`env`), graphics fidelity (`fidelity`), pointer/trackpad, pixel diff (`compare`) | host / iOS 27.2, watchOS 27.2 | Delivered | simulator run + unit | PR #33, PR #34 |
| Cross-platform Web Hub (`GestureWebHub`, `gesturectl serve`), 30m expiring view/control share links, HTTP `/api/mcp`, and dependency-free `scripts/gesturectl-remote` (`.cmd`) for Linux, Windows, WSL, Docker and browsers | host + Python 3.9+ client | Delivered | live HTTP/MCP bridge run + unit | PR #33, PR #34 |
| iPhone Duo 3D Hinge Stage rendering (`Foldable3DView`, `V68.usdz`): 31-bone `SCNSkinner` preservation with planar `[0..1]×[0..1]` display UV reconstruction, `0.047 ms` zero-copy `CGDataProvider` `IOSurface` `CGImage` projection + `IOSurfaceGetSeed` dirty tracking, dark OLED off-display dimming, `t = 11.0...16.0` book-fold track (`0°-180°`), `.rgbZero` R-channel camera plateau & sapphire lenses without Z-fighting, Dual Cover+Inner capture | host / Xcode 27.3 / iOS 27.2 Duo (24B91016s) | Delivered | simulator run + unit | PR #35, PR #36, PR #38, PR #39, PR #41 |
| Real-device 3D interaction & camera UX (`Foldable3DView`, `Fold3DControlBar`): live bone-skinned analytic 3D raycasting (`raycast3DDevice`) with front-face normal culling and backplate OBB occlusion, 4 clickable/holdable 3D physical titanium buttons (`12/48` Power, `12/233` Vol+, `12/234` Vol-, `0xFF00/0x66` Camera Control), 3D screen-projected multi-touch overlay (`Fold3DTouchOverlayView`: `⌥` symmetric pinch/rotate dashed ghost circles, `⌥⇧` parallel drag & movable pinch center, numbered touch circles & trails, `model.pins`, trackpad 2-finger pinch/rotate, 60 Hz in-app two-finger scroll, system edge swipes, Mac hardware keyboard), 1:1 cursor-locked 3D position pan (`위치 이동` mode, right-drag, middle-drag, `⇧`+drag/scroll), `⌥⌘0` Front View (`정면 복귀`) and `⌘0` Reset to Default State (`기본 상태`, preserving current fold angle) | host / Xcode 27.3 / iOS 27.2 Duo (24B91016s) | Delivered | live app run + 212 Swift tests | PR #41, PR #42, v2.2.1 |
| App-wide low-spec Mac & zero-copy performance optimization (`Foldable3DView`, `ScreenView`, `SimBridge.m`, `SimulatorTurbo`, `SurfaceImage`, `WorkspaceCoordinator`, `AppModel`): direct `IOSurface` -> `MTLTexture` shared-memory GPU binding (eliminating ~660 MB/s `CGImage` texture uploads), multi-observer CoreSimulator damage callbacks + auto-stopping 60 Hz/30 Hz timers + window occlusion pause, adaptive Retina MSAA (`2x` normal / `0x` on `<= 8 GB` RAM or Low Power / thermal pressure), GPU-scaled 2D bezel resize without PDF re-rasterization, 120 Hz hover overlay coalescing, O(1) cached `SimBridge` descriptors/screenID/touchTarget, `< 0.4 ms` zero-fork Darwin `sysctl(KERN_PROC_UID)` + `libproc(proc_pidinfo)` telemetry with RSS/CPU quantization, single-pass GPU JPEG stream downscaling, and off-main `.utility` coordination disk I/O | host / macOS 26 | Delivered | 212 Swift tests (`SimulatorTurboTests`) | v2.2.1 |
| Native macOS 26 `NavigationSplitView` 3-column Hub UI, independent sidebar/canvas behind-window translucency, `GHResolveDeveloperDir` non-reentrant symlink lookup, 100% English UI string parity (`1197/1197` in `en`) | host | Delivered | live app run + 210 Swift tests | PR #36, PR #37, PR #41, PR #42 |

## Non-goals

| Capability | Status | Reason |
| --- | --- | --- |
| macOS desktop app control through TCC Accessibility (AX on Mac windows) | Refused | GestureHub needs zero macOS TCC grants; mac-computer-use covers desktop apps |
| Chrome / desktop browser automation | Refused | Out of scope; `webinspector` covers WKWebView and Safari pages on simulators and devices only |
| OpenAI `decide` / `verify` (sending screen data to a third-party model) | Refused | No external model calls from GestureHub |
| LLDB-based 3D view hierarchy inspection and live view edits in GestureKit, `gesturectl` or MCP | Refused in core | Needs a debugger attach; it lives in `Packages/ViewInspector`, linked into the GestureHub app only (see "3D view inspector") |
| HomePod simulator | Refused | Xcode ships no HomePod simulator |
