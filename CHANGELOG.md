# Changelog

## 4.0.0 (17) — 2027-01-02

- **Breaking**: Terminal Browser v4 unifies the joined `browser` MCP tool and `browserctl --json` CLI around Chromium sessions (`ABDaemon`), structured Reader/Semantic JSON (`read`), and a single `@eN` reference namespace. Removed integer `element` indices, `page`, multi-engine `engine` selection on the joined `browser` tool, and the `action: "command"` wrapper; legacy `ToolList.browserHub` remains intact for standalone `browserctl` compatibility.
- Extracted pure, `TerminalUI`-free `ABReader` module shared by `ABDaemon` and `ABTUI` so agent JSON and human TUI share identical `@eN` refs, landmark folding, protected-field redaction, and form metadata.
- Enforced one active Chromium session per persistent named profile (`shop`, `youtube`, etc.) with serialized write turns and policy-matched auto-resume from session journals after idle shutdown.
- Added desktop parity primitives: `F1`–`F12`, `Return`, and `Insert` keys; `permissions` (`grant`, `reset`, `geolocation`); `clipboard` (`read`, `write`); `history` (tab CDP and read-only SQLite copy); and `bookmarks` (read-only Chromium `Bookmarks` plus atomic `0600` `ab-bookmarks.json`).
- Added high-level media, feed, and hybrid download actions: `media` (`status`, `play`, `pause`, `seek`, `rate`, `volume`, `mute`), `transcript` (HTML5 `<track>`/WebVTT and YouTube timed-text cues/chapters), `frames` (clipped keyframe PNGs), bounded `feed` (`expand`, `load_more`, `comments`, `sort` with deduplication), and `download` (`strategy: "auto" | "browser" | "stream"`, using origin-scoped `0600` ephemeral Netscape cookies handed off to local `yt-dlp`/`ffmpeg`).
- Extended `GateKind` and `GateDetector` with `otp` and `payment` markers (never reading field values), normalized the 3-channel `GateHandoffPayload` (`tui`, `portal`, `remote` with paired device count), and updated Portal/Panel/TUI banners.
- Cleaned strict SwiftLint baseline issues in `ApprovalPanel.swift` and `ApprovalPanelTests.swift`.

## 3.2.1 (16) — 2027-01-01

- The approval panel for a Mac app steps aside when the panel of another program lies over it. RemoteSudo asks about the same request in the middle of the screen, and its larger panel hid the one of GestureHub.
- A double click on Allow no longer answers the next question too. The panel takes no click that begins within the double-click time after it appears, and where there is room it does not appear or move under the pointer.

## 3.2.0 (15) — 2027-01-01

- `physical xctest_swipe` has `hold`: the finger stays on the end point, within half a point, that long before it lifts.
- Points for `xctest_tap` and `xctest_swipe` on iPhone and iPad go out without the wait of XCTest for an app that never stops drawing. The runner uses classes for it that are private to XCTest. When an Xcode version does not have them, it uses the public way as before, and it does so for an app in a window too. With the new way a swipe is a quick flick and a page glides on, further than in 3.1.0. With `hold` the page stops where the finger stops. The public way glides on also with `hold`. The runner keeps the size of the app for at most 3 s between these touches. Build the runner again with `prepare.py`.
- The lock state of a device with a runner is checked in the background while input goes out. An answer that is already there counts for at most 3 s. After that the next input waits for a new one. The runner still checks before each touch that the app is in front.
- The check that an idle runner is still connected no longer waits for the other work of a busy GestureHub.

## 3.1.0 (14) — 2027-01-01

- The approval of a physical device and the time of the work are two things now. The person decides which device agents may use. GestureHub.app remembers that, also after a restart, until somebody revokes it. The agent decides how long its own work takes: `physical allow` has `ttl_seconds` (5 seconds to 30 days, 86400 without it) and `purpose`, like the lease of a simulator. Each connection has a time of its own, and `allow` again with `ttl_seconds` sets a new one.
- After its time a connection gets `work_time_ended` and starts nothing new. An input that is going out is not cut. `allow` with a new time goes on without a person.
- `physical allow` reports `ends_at` and `purpose`.
- The menu of the menu bar item and the device menu of a simulator window show each real device that agents use, with the agent, its purpose and the time left. One action stops the use: it is a revoke. A stopped device is there with one action to allow it again. When two devices have the same name, each one shows the end of an identifier. The menu bar item counts real devices too.
- `physical list` reports `approved` instead of `daily_allowed`. Scripts that read `daily_allowed` must change.
- The XCTest runner stays after `physical release` until the latest end that a connection set for the device. XCTest itself still ends a runner 86400 s after its start. Longer work starts a new one with `xctest_start`.
- Scripts and other apps have a documented contract for all tools: `docs/INTEGRATION.md`, with examples in Python and Swift. On the joined list every failed call has `structuredContent.error` with a stable code, and the results of `physical xctest_*` have fields.
- `physical xctest_start` has `reuse_only`. It fails with `no_runner` instead of starting a runner.
- `physical ocr` reads the text on the screen of a real device. `physical xctest_ocr` reads the text of the app and gives points for `xctest_tap`. For `xctest_ocr` build the runner again with `prepare.py`.
- `physical ocr` and `physical xctest_ocr` detect the language. They and `inspect ocr` have `languages`.
- `physical list` has every connection that works with a device in `selected_by`, with its name, purpose and end.
- `physical allow` has `approved_only`. It selects a device only while the approval exists, and fails with `not_approved` otherwise. It never approves a device.
- GestureHub.app remembers a revoke, also after a restart. Every `physical allow` of a revoked device fails, also with `--areas simulator` and in `gesturectl physical xctest_start`, until a person allows it again in the menu, or with `undo_revoke: true` or `--undo-revoke`. On the joined list the code is `approval_revoked`. `physical list` shows `revoked`.
- An approval and a selection are for one piece of hardware. When another device appears under the same UUID, an open connection cannot use it. `physical allow` has `hardware_udid` for a caller that has checked one device.
- A `webinspector` call that waits for its turn, or is about to change the page, checks the selection again. A revoke before that wins.
- `gesturectl physical xctest_start` approves a new device only after it has checked the device, its lock and the run configuration of the signed runner, and only the hardware that it checked. It prints a warning when the approval could not be saved.
- When GestureHub.app cannot read its approvals, it says so in `physical list` and changes nothing, instead of starting with an empty list. It does not replace a file that another program changed while the app was running.
- `webinspector` calls that change a page keep their answer when they are cancelled late. Without an answer they fail with `unconfirmed`, and not with `cancelled`.
- `physical allow` reports `approval_saved`, and a warning when the approval of that device could not be saved. `physical list` reports `approvals_shared`: with `false` the connection runs without GestureHub.app and has its own approvals and runners.
- GestureHub.app reads the approvals only after it owns its socket, and does not write them after it gives the socket up. A revoke during a restart is not lost.
- A physical input that is cancelled after it went out keeps its answer. A missing timeline file gives `invalid_arguments`, a full browser queue `busy`, and a missing app `unavailable`, instead of a JSON-RPC error.

## 3.0.1 (13) — 2026-12-27

- GestureHub.app remembers approval for each physical device UUID for 24 hours (86400 s) from the first `allow`, or until the app quits. Check `daily_allowed` and select the device with `physical allow` on each connection.
- The app keeps the XCTest runner ready after `physical release` or an MCP or bundled CLI disconnect. Call `xctest_start` with a different `bundle_id` to bring that app to the foreground. A `reused: true` reply confirms the same runner handled the switch.
- Ready runners ping automatically after 20 s of inactivity over USB or 120 s over wireless/file transport. When xcodebuild reports exit 65, GestureHub flags a likely CoreDevice tunnel disconnect if the log shows one.
- Use `xctest_stop` to stop the shared runner and keep approval. Use `physical release` with the device UUID and `revoke: true` to withdraw approval and stop the runner across connections.

Rebuild older signed runners once with the current `PhysicalRunner/prepare.py`.

## 3.0.0

GestureHub now combines Xcode Simulator automation, MacPilot for Mac apps (`mac-cu`) and BrowserHub for desktop browsers (`browserctl`) in one macOS app and one MCP server. Both command names use the bundled `gesturectl` executable.

- Hand off a browser session to a remote user over Swiftail.
- Check access for Mac and browser automation in Settings → Permissions.
- Taps and swipes on physical iPads now use normalized XCTest coordinates.
- Choose Off, Seamless or Focus for simulator multi-touch on the trackpad. Press Esc or switch away from the window or app to release Focus, even while capture is pending. The trackpad controls are translated into 14 languages.

### Upgrading from 2.x

The app and Swift package require macOS 26 Tahoe or later. The package minimum is now `.macOS(.v26)`, including for GestureKit and GestureStageKit.

1. Quit GestureHub and stop all old `gesturectl` processes, including `gesturectl mcp` and `gesturectl serve`. The signing team changed from `M79H9K226Y` in v2.3.0 to `HY47J4787Q` for RemoteSudo integration. Old processes cannot connect to the new app.
2. If you installed the standalone Homebrew formula, run `brew uninstall gesturectl` before `brew upgrade --cask gesturehub`. Move any standalone `mac-cu` or `browserctl` binaries out of Homebrew’s bin directory so the cask can link its commands.
3. Relaunch GestureHub and restart your MCP client. macOS may ask you to grant Accessibility, Screen Recording, Input Monitoring or Automation again. If an old grant no longer works, open System Settings → Privacy & Security, remove the old GestureHub entry where possible, grant access to the new app and relaunch it.

## 2.3.1

Security: In 2.3.0 a share link could give access to the whole Web Hub. The hub now enforces the limits of share links, checks requests to a hub without a token and refuses unsafe input.

What to do:

1. Quit GestureHub and stop every running `gesturectl serve` and MCP process. The 2.3.0 code runs until then.
2. Update GestureHub and any separately installed gesturectl to 2.3.1, then start them again.
3. If you shared a link, change any token you set yourself and issue new links. A link without a device covers all simulators.

A hub without a token now accepts only localhost and 127.0.0.1 as its host name. For another host name, run `gesturectl serve --token <secret>`. In the app, stop the hub, turn on "Allow Local Network (Linux / Windows / LAN)" and start it again; this creates a token.

Fixed a script error that prevented the web console from loading devices and sending input. `gesturectl serve link` now shows the reason when the hub issues no link.
