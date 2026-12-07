# View Inspector

`Packages/ViewInspector` is the opt-in 3D view hierarchy inspector for debug-signed iOS Simulator
apps: it captures the UIKit hierarchy and the SwiftUI view graph of the app in front, shows them
in a Metal 3D scene, and can write `hidden` or `alpha` on one UIKit view in the running app and
restore the previous value.

The key words MUST, MUST NOT, SHOULD and MAY are used as in RFC 2119 and RFC 8174.

Status of this document: the package builds and its unit suite passes on macOS 27.2.1, Xcode 27.2
(27B48), arm64. It is linked into the `GestureHub.app` target only (menu **기기 › 3D 뷰 검사…**,
⇧⌥⌘I); `gesturectl` and `GestureKit` do not link it. Opening the window captures nothing; a capture
starts only from the window's explicit command. One live run against a debug-signed fixture on an
iPhone 18 Pro Simulator (iOS 27.2, 24B114) is recorded in [Live run](#live-run-23).

## Contents

- [Architecture](#architecture)
- [Supported targets and limits](#supported-targets-and-limits)
- [Refusals](#refusals)
- [Zero-TCC boundary](#zero-tcc-boundary)
- [Capture lifetime](#capture-lifetime)
- [Watchdog and cleanup](#watchdog-and-cleanup)
- [Edit and restore contract](#edit-and-restore-contract)
- [SwiftUI limits](#swiftui-limits)
- [Integration API](#integration-api)
- [Verification](#verification)

## Architecture

The package is standalone: Swift tools 6.2, macOS 15 or later, Swift language mode 5, no
third-party dependency, no import of GestureKit or the GestureHub app.

```
GestureHub.app / gesturectl            (#23: supplies a ViewInspectorHost)
        │
        ▼
ViewInspectorController ── main thread; owns one inspector per host
        │  ViewInspectorInteractor + ViewInspectorModel      (state, no views)
        │  ViewInspectorWindowController + Metal renderer    (display only)
        ▼
ViewTargetEligibility.admit ── read-only guard; no process is created
        ▼
ViewCaptureSession ── one supervised helper run per operation
        ▼
ProcessWatchdog ── posix_spawn, new process group, deadline, group reaping
        ▼
xcrun python3 -I -B capture.py --capture <request.json>      (Resources/view-capture)
        ├─ admission again (codesign, simctl, pinned toolchain)
        ├─ debugserver + Python LLDB worker: attach, load the resident image once, detach
        └─ resident image inside the app: capture / edit on the app's main queue
```

| Source file | Responsibility |
| --- | --- |
| `ViewTargetIdentity.swift` | Process identity (PID, start time, canonical executable, device) and the admission guard `ViewTargetEligibility`. |
| `ViewInspectionScope.swift` | Simulator boot identity (`launchd_sim` lifetime), runtime fingerprint, `ViewInspectionHostLedger`. |
| `ProcessWatchdog.swift` | Bounded supervision of one child process and its process group. |
| `ViewCaptureTypes.swift` | Request and receipt types, and `ViewCaptureWire`, the pure builders of the schema-2 request frames. |
| `ViewCaptureSession.swift` | Resource lookup (`ViewCaptureResources`) and the helper operations `capture`, `edit`, `revert`, `release`. |
| `ViewHierarchySnapshot.swift` | Normalizes helper output (DebugHierarchy objects, registry nodes, textures) into the snapshot dictionary. |
| `ViewInspectorSnapshot.swift` | Typed snapshot: UIKit nodes, texture assets, the SwiftUI graph. |
| `ViewInspectorModel.swift` | `ViewInspectorPhase`, `ViewInspectorModel`, and the restore state machine `ViewEditLedger`. |
| `ViewInspectorCamera.swift` | Orbit camera, projection, clipping, picking, and the eased camera transition. |
| `ViewInspectorRenderer.swift`, `ViewInspectorWindow.swift`, `ViewInspectorMetrics.swift` | Metal scene, AppKit window, SwiftUI metrics strip. |
| `ViewInspectorInteractor.swift` | Every user action as a method, without any view. |
| `ViewInspectorIntegration.swift` | `ViewInspectorHost`, `ViewInspectorBackend`, `ViewInspectorController`, `ViewInspectorIntegration`. |
| `ViewHierarchyBrowserView.swift` | Embeddable outline of one UIKit snapshot. |

The helper in `Resources/view-capture` is Python, Objective-C++ and Swift source. The package ships
it as one copied directory because `capture.py` locates its siblings by relative path.

## Supported targets and limits

A target is supported only when all of the following hold.

| Requirement | Where it is enforced |
| --- | --- |
| Apple silicon host; the target process is arm64 | `ViewTargetEligibility.admit` |
| The process belongs to the current user | `ViewTargetEligibility.admit` |
| The process is running (not stopped, not a zombie) and its `SIMULATOR_UDID` is the selected device | `ViewTargetIdentity.read` |
| The executable is the main executable of an `.app` inside a device app container (`…/data/Containers/Bundle/Application/…`) | `ViewTargetEligibility.admit`, helper `resident_support.admit` |
| The code signature is valid and carries `com.apple.security.get-task-allow` (a debug-signed build) | Security.framework read in Swift, `codesign` in the helper |
| The app is a C `main` → `UIApplicationMain` app or uses the standard SwiftUI `App.main()` startup, and its main thread is idle in the run loop | helper `edit_backend.safe_entry` |
| Xcode 27.2 (27B48) and an iOS Simulator runtime 27.2 (24B114), device state Booted | helper `resident_support.admit` |
| The resident helper image is built and unchanged since its manifest was written | helper `resident_support.manifest` |

The Xcode and runtime versions are pinned on purpose: the helper depends on private debugger and
UIKit behavior that was qualified only for that tuple. Any other tuple is refused with status
`unsupported`. Physical devices, macOS apps, watchOS, tvOS and visionOS Simulator apps and
x86_64 (Rosetta) Simulator processes are not supported.

Budgets: at most 20 000 UIKit nodes and depth 512 in the helper output, 10 000 nodes and depth 128
in the typed model, 64 textures, 16 MiB encoded and 128 MiB decoded texture data, 4096 SwiftUI graph
nodes. A capture over budget is rejected; it is never truncated silently.

## Refusals

`ViewTargetEligibility.admit(pid:deviceID:)` runs before any helper, debugger or `debugserver`
process exists. It applies its rules in a fixed order and throws the first that fails.

| Order | `ViewTargetEligibility.Refusal` | Cause |
| --- | --- | --- |
| 1 | `unsupportedArchitecture` | The host is not arm64. Nothing is read. |
| 2 | `identity(.invalidRequest)` | Main thread, non-positive PID or malformed device ID. Nothing is read. |
| 3 | `identity(.identityUnknown)` | The kernel status of the PID cannot be read completely. |
| 4 | `notUserOwned` | The process belongs to another user. |
| 5 | `alreadyDebugged` | `P_TRACED` is set: another debugger (for example Xcode) is attached. |
| 6 | `identity(.identityChanged / .targetUnavailable / .identityUnknown)` | PID reuse during the read, another device, a stopped process, or an unreadable path or environment. |
| 7 | `unsupportedArchitecture` | The process is not arm64. |
| 8 | `systemProcess` | The executable is under the OS, Xcode or a Simulator runtime (`/System/`, `/usr/`, `…/RuntimeRoot/…`, `….simruntime/…`, …). The bundle is not read. |
| 9 | `notAnInstalledApp` | Not the main executable of an app in a device app container. |
| 10 | `systemProcess` | The bundle identifier starts with `com.apple.`. |
| 11 | `unreadableSignature` | The signature is invalid or cannot be read. |
| 12 | `missingDebugEntitlement` | `com.apple.security.get-task-allow` is absent or not Boolean `true`. |

One refusal cannot be decided before the helper runs: the startup path is visible only on the
target's main-thread stack. The helper inspects that stack during its bounded bootstrap and, when
the path is not supported, ends with status `unsafeEntry`, or `unsupported` with reason code
`unsupportedMainEntry`, **before any capture or edit code runs in the app**.
`ViewCaptureResult.entryPathRefusal` maps both to `Refusal.unsupportedEntryPath`.

The controller reports the last refusal in `ViewInspectorController.lastRefusal`, and the window
shows it in the `failed` phase. A refusal is never retried automatically.

## Zero-TCC boundary

The package MUST NOT require macOS Accessibility or Screen Recording permission, and it does not:

- It contains no Accessibility client call, no event tap, no window list and no screen capture call.
- The host supplies the device, the display and the front process through `ViewInspectorHost`;
  the package never discovers them from the screen.
- Identity comes from `proc_pidinfo`, `proc_pidpath` and `sysctl(KERN_PROCARGS2)` for one PID that
  the host named, for a process of the same user.
- The signature is read from the app bundle on disk with Security.framework.
- View textures come from inside the target app (its own `snapshotImage` and `drawHierarchy`
  output), not from the Mac's screen.
- Debugging uses the debug entitlement of the target app. The package does not ask for
  Developer Tools access for itself and never targets a process without `get-task-allow`.

## Capture lifetime

`ViewInspectorPhase` has four mutually exclusive cases.

| Phase | Meaning | Leaves by |
| --- | --- | --- |
| `idle` | No live capture. A previous capture, if any, is shown read-only. | Explicit capture |
| `capturing` | An explicit capture is running. The app may pause briefly. | Result, cancel, invalidation |
| `ready` | A capture is live. Nodes can be selected and, while the grant lasts, edited. | Capture, invalidation, failure |
| `failed(reason)` | The last capture failed or was refused. The reason is shown. | Explicit capture |

Only four user actions start a helper process: **Capture**, **Apply** (`hidden` or `alpha`),
**Restore**, and, when the host enabled it, **Relaunch with SwiftUI recording**. Everything else is
local display state and MUST NOT attach a debugger or pause the app:

- `ViewInspectorController.open()` shows the window and reads nothing from the device.
- Selecting a node in the tree or in the scene changes `ViewInspectorModel.selection` only.
- Orbit, zoom and depth spacing change a `ViewInspectorCamera` value only. The camera type has no
  reference to the session or the backend.
- The once-per-second timer in the window re-evaluates button states from the model only.

A capture grant lasts 120 s. After that, or after `ViewInspectorController.invalidate(reason:)`
(display, presentation or front-app change), the capture stays visible but read-only and the edit
authority is released in the app. Closing the window releases it too.

Presentation rules: the phase is shown as a symbol plus words, never by color alone; frames,
coordinates, depth, alpha and camera values use monospaced digits; step buttons and camera reset
use a 0.18 s ease-out move that becomes an instant jump when Reduce Motion is on; dragging and
scrolling are direct manipulation and are never animated.

## Watchdog and cleanup

Every helper run goes through `ProcessWatchdog.run`, off the main thread:

1. The helper starts with `posix_spawn` as the leader of a **new process group**, with default
   signal dispositions, an empty signal mask, `/dev/null` on stdin and stderr, and no other
   inherited descriptor. Its Python LLDB worker and `debugserver` are members of that group.
   The target app is never a member.
2. Cancellation is cooperative: the session writes a `cancel` file, the helper detaches and reaps
   its own children, and the watchdog keeps waiting, still bounded by the deadline.
3. At the deadline (160 s for a capture: 45 s of work plus 100 s the helper reserves for cleanup)
   the leader gets `SIGTERM`, then `SIGKILL` after a 3 s grace period.
4. After the leader is reaped, every process still in the group gets `SIGTERM`, then `SIGKILL`.
   `Outcome.reapedStragglers` lists them; `Outcome.survivors` is empty in every normal run.

If the watchdog had to kill the leader or remove leftover children, the debugger may have been
ended while it still held the app. The session then reports status `cleanupFailed` with
`needsRefresh: true` and no edit tokens. The app may have been terminated together with its
debugger; a new capture is required and nothing is retried.

Request, result and failure evidence live in a private `0700` directory under
`ViewCaptureSession.scratchRoot`. It is deleted after a verified success and kept otherwise; its
path is returned as `evidenceDirectory`.

## Edit and restore contract

An edit writes one property (`hidden` or `alpha` in 0…1) of one UIKit view **in the memory of the
running app**. It never touches a source file, a nib, a storyboard or the app bundle. Relaunching
the app discards every edit.

One capture allows **one** edit. The request names an opaque token from the helper's own registry,
never an address, plus the expected parent, window, class and current value; the helper refuses
the edit when any of them differs.

Restore is allowed only when all of the following equal the last applied edit:

| Evidence | Compared in |
| --- | --- |
| Target identity: PID, process start time, executable | `ViewEditLedger.restoreDecision` (`targetID`), and a fresh kernel read in `ViewInspectorController` immediately before the helper starts |
| Capture ID and capture generation | `ViewEditLedger.restoreDecision` |
| The edited node is the selected node | `ViewEditLedger.restoreDecision` |
| The view's read-back value equals the applied value | `ViewEditLedger.restoreDecision` for the last known value; the helper reads the live value again and answers `undoConflict` when it differs |
| The grant has not expired and the host scope (boot, display, presentation, runtime) is unchanged | `ViewInspectorModel.restoreAuthorization`, `ViewInspectorController` |

Restore authority exists only after a receipt in which the helper wrote the requested value, read
the same value back, started from the expected value, and issued an undo token. Every other
receipt (`enteredUnverified`, `uncertain`, `cleanupFailed`, a missing receipt) leaves
`ViewEditLedger` in `recaptureRequired`.

`ViewEditLedger.State`: `clean → applied → restoring → restored`. Any mismatch moves to
`recaptureRequired(reason)`, with these `ViewRestoreRefusal` reasons: `targetChanged`,
`captureChanged`, `generationChanged`, `valueDiverged`, `authorityExpired`, `recaptureRequired`.
Selecting another node (`nodeChanged`) refuses the restore but keeps the authority. Only a new
explicit capture leaves `recaptureRequired`. There is no automatic retry and no manual retry on
the same capture, including when the evidence matches again later.

After a new capture, the earlier edit is no longer restorable from the inspector: the value it
left in the app is part of the new capture's starting state.

## SwiftUI limits

- SwiftUI views are value types. They have no object identity, no frame the inspector can verify
  and nothing to write to. SwiftUI graph nodes are therefore **tree-only and read-only**: they
  appear under their hosting UIKit view, with their type and property metadata, and have no
  geometry in the 3D scene, no texture and no edit controls.
- Text and shapes drawn by SwiftUI are not UIKit views. In per-view textures they can be missing.
  When a hosting view is present and no SwiftUI section was captured, the snapshot carries the
  limitation text and the window shows it. With a SwiftUI section, the hosting view gets one
  composite texture of its whole subtree, and textures of the UIKit views below it are not painted
  again (their outlines and selection geometry remain).
- The SwiftUI graph is available only when the app runs with SwiftUI view recording
  (`SWIFTUI_VIEW_DEBUG=287`). Otherwise the host entry reports `empty` or `unavailable` with a
  reason; it is never an invented empty tree.
- The optional relaunch that turns recording on terminates the app and launches it again. Launch
  arguments and environment of the previous run are not restored. It is off unless the host passes
  `ViewInspectorBackend(allowsRecordingPreparation: true)`, and it is not measured in this change.

## Integration API

Everything below is `public`. #23 wires it into the root package.

```swift
import ViewInspector

final class SimulatorHost: ViewInspectorHost {
    var inspectorDeviceID: String { udid }              // main thread
    var inspectorDisplayID: String { "main" }            // main thread
    func inspectorScope() throws -> ViewInspectionScope {    // background
        try ViewInspectionHostLedger.shared.observe(
            deviceID: udid, displayID: "main", presentation: orientationName,
            runtimeIdentifier: runtimeIdentifier, runtimeRoot: runtimeRoot)
    }
    func inspectorFrontProcess() throws -> ViewInspectorFrontProcess { … }   // background
    func inspectorDidClose() { … }                       // optional
    func inspectorReport(_ message: String) { … }        // optional
}

let controller = ViewInspectorIntegration.controller(host: host)
controller.open()                                  // from a menu item or a button; captures nothing
controller.invalidate(reason: "화면이 바뀌었습니다.")   // when the display, rotation or front app changes
controller.close()
```

| Entry point | Use |
| --- | --- |
| `ViewInspectorController` / `ViewInspectorIntegration.controller(host:backend:)` | The window-based inspector. `isOpen`, `isSettled`, `phase`, `lastRefusal`. |
| `ViewInspectorIntegration.captureOnce(pid:deviceID:scope:backend:cancellation:)` | One admitted, read-only capture without a window, for `gesturectl`. Releases the edit authority before it returns. Call it only for an explicit user command. |
| `ViewTargetEligibility.admit(pid:deviceID:)` | The admission guard alone, for example to enable or disable a menu item. Background thread. |
| `ViewTargetIdentity`, `ViewCaptureSession.target(pid:deviceID:)` | Read-only identity probe. |
| `ViewCaptureSession` | Direct access to `capture`, `edit`, `revert`, `release`. |
| `ViewCaptureResources.locate(override:mainBundle:executable:)` | Finds `view-capture`. |
| `ViewCaptureResources.buildResident(into:)` | Builds the resident helper image. |
| `ViewInspectorModel`, `ViewEditLedger`, `ViewInspectorSnapshot`, `ViewInspectorCamera` | Model types for a custom front end. |
| `ViewHierarchyBrowserView` | Embeddable outline of a `ViewHierarchySnapshot.debugHierarchy` snapshot. |

Host obligations:

- `inspectorScope()` and `inspectorFrontProcess()` are called on background queues, possibly from
  two queues at once, and MUST be thread-safe. They SHOULD answer from the host's Simulator
  integration and MUST NOT use Accessibility or screen capture.
- The host MUST call `invalidate(reason:)` when the display, the presentation or the front app
  changes, and `close()` before the host window goes away.
- The device ID is compared in canonical upper-case UUID form.

Resource lookup order: an explicit override, `Bundle.main.resourceURL/view-capture`, a
`view-capture` directory next to the executable (for `gesturectl`), then the package bundle
(`Bundle.module`). A directory that contains a built resident image wins over one that does not.

Resident image: the package ships sources only. Before the first capture the host MUST build the
image once per Xcode version, into a new directory:

```swift
let built = try ViewCaptureResources.locate().buildResident(into: destination)   // background thread
let session = ViewCaptureSession(resources: { built })
```

This runs `xcrun python3 -I -B build_resident.py <destination>` under the watchdog. It compiles
`SwiftUIBridge.swift` and `resident.mm` for `arm64-apple-ios17.0-simulator`, links
`gesturehub-resident-v2.dylib`, signs it ad hoc and writes `resident-build.json` with the hashes of
every resource and of the toolchain. It boots, installs and launches nothing. Until the image
exists, a capture ends with status `unsupported` and `neverDispatched: true`.

Files the helper writes outside its scratch directory:

| Path | Content |
| --- | --- |
| `~/Library/Application Support/GestureHub/view-edit-ledger/` | Per-target operation ledger, so an interrupted edit is recognized by the next run. |
| `~/Library/Application Support/GestureHub/view-inspector/claims.json` | Read only, and only by the optional recording relaunch. It names the process that holds the device. The app does not enable the recording relaunch, so it does not write this file. |
| `~/Library/Application Support/GestureHub/view-inspector/resident-<hash>/` | Written by the app, not by the package: the resident image, built on the first explicit capture when the app bundle carries none. `<hash>` covers the helper files and `xcodebuild -version`, so a new toolchain or helper builds a new image. |

## Verification

Unit suite: `(cd Packages/ViewInspector && eyebuild swift gh-p2-d -- test)`. It starts no
Simulator, attaches to no process and opens no window. The inspector window is replaced by a
presenter without views, and helper processes are `/bin/sh`, `/bin/sleep`, `/usr/bin/env` and
`xcrun python3` (including one compile of the resident image for the iOS Simulator SDK).

| Area | Test file | Evidence |
| --- | --- | --- |
| Target identity and admission, including `com.apple.*`, runtime paths, `P_TRACED`, missing entitlement | `TargetIdentityTests.swift` | unit (injected reads), plus real reads of the test process and of one signed system app |
| Boot identity, runtime fingerprint, scope ledger | `InspectionScopeTests.swift` | unit |
| Request frames, receipts, UIKit normalization, supervised session | `CaptureProtocolTests.swift` | unit (injected launcher) |
| Swift frames against the Python contract, resident frame layout and digest, entry-path guard, resource lookup, real helper refusal, resident image build | `HelperResourceTests.swift` | unit; real `python3`, `clang`, `swiftc` and `codesign` under the watchdog |
| Snapshot parsing, SwiftUI graph normalization, model, `ViewEditLedger` | `SnapshotModelTests.swift` | unit |
| Camera, projection, clipping, picking, Reduce Motion transition, renderer without a window | `CameraTests.swift` | unit (Metal device, no drawable) |
| Deadline, forced kill, process-group reaping, cooperative cancel | `ProcessWatchdogTests.swift` | unit with real child processes |
| Controller and interactor: nothing starts without an explicit trigger; refusals; edit, restore, invalidation, cancel, close | `InspectorLifetimeTests.swift` | unit (injected backend and host) |

### Live run (#23)

Host as above. Target: a debug-signed UIKit + `WKWebView` fixture app (`get-task-allow`), iPhone 18
Pro Simulator, iOS 27.2 (24B114), the only booted Simulator. The driver called the package API in
the same order as the app (admission off the main thread, scope, resident build, capture, edit,
restore, release). `lldb`, `debugserver` and `capture.py` processes counted 0 between operations
and after the run.

| Step | Result | Time |
| --- | --- | --- |
| Admission of SpringBoard | Refused: `System apps and Simulator runtime processes cannot be inspected.` (capture also refused) | 2 ms |
| Admission of the fixture | Admitted | 7 ms |
| Resident image build (first time) | Built | 2.3 s |
| Capture 1 (cold) | `success`, 17 nodes, `UILabel` and `WKWebView` present, 15 textures | 9.8 s |
| Captures 2–4 | `success`, 22 nodes, 0 textures | 8.1–8.7 s |
| Edit `alpha` 1 → 0.4 | `appliedObserved`, undo token, `cleanupVerified`; box pixel `[0,136,255]` → `[153,207,255]` | 8.2 s |
| Restore (expected value matches) | `appliedObserved`; pixel back to `[0,136,255]` | 8.2 s |
| Edit with a stale expected value (0.3, live 1.0) | `conflict`, `notEntered` | 8.1 s |
| Edit 1 → 0.5, then the app itself sets 0.75, then restore | Restore `conflict`, `notEntered`, observed 0.75; capture 4 reads 0.75 | 8.0 s |
| Release after each capture | `success`, `cleanupVerified` | 8.0–8.6 s |

The same API against the iPhone Duo runtime (iOS 27.2, 24B91016s) admits the fixture and then ends
with `unsupported` ("Unsupported Simulator runtime", `neverDispatched: true`, 556 ms): the helper
pins runtime build 24B114.

Defects found by the live run and fixed with regression tests:

- The resident export check counted a non-external lambda symbol inside
  `gesturehub_resident_submit_v2` as a second export, so every edit and release after a capture
  was refused with `duplicate/unknown resident exports; target restart required`
  (`HelperResourceTests.testResidentExportCheckIgnoresNonExternalSymbols`).
- UIKit stores `alpha` as a 32-bit float. A request for 0.4 read back as 0.40000000596046448, so
  every edit to a value that a `Float` cannot hold exactly ended `outcomeUncertain` without an
  undo token, and the following release ended `cleanupFailed`. Requests now carry the value
  rounded through `Float` (`ViewEditableValue.canonical`;
  `SnapshotModelTests.testAlphaRequestsUseTheValueUIKitReadsBack`).

App self-test: `GESTUREHUB_UDID=<UDID> GestureHub --view-inspector-selftest` opens the window
through the menu path and checks that the phase stays `idle`, that no `lldb`, `debugserver` or
Python child exists after 3 s and after close, and that the app in front is neither traced nor
stopped. It passed with the fixture in front (8/8).

Not measured:

- `hidden` edits, the SwiftUI graph of a SwiftUI target, and textures on a warm capture (captures
  2–4 returned 0 textures).
- The inspector window on screen, VoiceOver and keyboard traversal of the window.
- The SwiftUI recording relaunch and its `claims.json` admission.
- Behavior on any Xcode or runtime other than the pinned tuple (the helper refuses them by design).
- Whether `debugserver` and the Python worker always stay in the helper's process group on a live
  run. If one of them left the group, the helper's own reaping would still apply, but the host
  watchdog would not see that process.
