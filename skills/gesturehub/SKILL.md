---
name: gesturehub
description: Drive Xcode simulators (iPhone, iPad, Apple Watch, Apple TV, Vision Pro, foldable iPhone Duo) and allowed physical iPhone, iPad or Apple Watch through the GestureHub MCP server, menu bar multi-window app, or gesturectl CLI. Use for multi-finger gestures, hardware buttons, crown/hinge/remote controls, AX-tree reading and element taps, app logs, scenarios, WKWebView inspection, sensor replay fixtures, multi-simulator windows, FIFO wait queues, and cross-session agent coordination. 시뮬레이터 실행·조작, 터치·스크린샷·AX 트리·앱 테스트, 멀티 시뮬레이터 창, 사용 대기열과 에이전트 협조에도 사용한다. Not for Mac desktop apps or desktop browsers.
metadata:
  version: "2.2.0"
---

# GestureHub

MCP server: `gesturectl mcp` (8 tools: `device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`,
`physical`; each takes `action`). `gesturectl mcp --legacy-tools` serves the old 41 tools for clients that need them.
`gesturectl mcp` and interactive `gesturectl` commands silently auto-launch `GestureHub.app --menubar` for menu-bar visibility and multi-simulator window management (pass `--no-app` or set `GESTUREHUB_NO_AUTO_LAUNCH=1` to suppress).
The same features exist as `gesturectl` commands (`gesturectl --help`, `gesturectl sessions`, `gesturectl queue`), plus high-speed runtime CLI commands (`freeze`/`thaw`, `ocr` & `ocr tap`, `ax audit`, `net` capture/mocking, `ps`, `profile`, `saved` APFS snapshots, `app-cache`, `biometric`, `pair`, `serve`) and `scripts/gesturectl-remote` (`.cmd`) for Linux/Windows remote CLI & HTTP `/api/mcp` stdio bridging.

**Read ONLY the one reference for your task:**

| Task | Tool / action | Read |
| --- | --- | --- |
| Get a simulator, share it, check sessions/queues/host capacity | `device` list, acquire, release, sessions, budget, handoff_* | this file |
| Tap, swipe, pinch, buttons, text, hinge, crown, Vision Pro, Vision OCR (`ocr tap`), HIG AX audit (`ax audit`) | `gesture`, `input`, `gesturectl ocr`, `gesturectl ax audit` | [gestures-and-ax](references/gestures-and-ax.md) |
| Read the screen as an AX tree, wait for or press elements | `inspect` describe, wait, ax_action | [gestures-and-ax](references/gestures-and-ax.md) |
| Launch apps, settings, scenarios, logs, photos, 0%-CPU freeze, proxy-free network mocks, CPU profiler, APFS snapshots, Web Hub | `app`, `inspect` logs, `gesturectl freeze`/`net`/`profile`/`saved`/`serve` | [scenarios-and-logs](references/scenarios-and-logs.md) |
| Runtimes, device types, new devices | `library` | [scenarios-and-logs](references/scenarios-and-logs.md) |
| Web view DOM, JS, console, network, cookies | `webinspector` | [webinspector-and-sensors](references/webinspector-and-sensors.md) |
| Sensor replay fixtures (motion, location…) in a test app | `app` sensor_replay, `physical` sensor_replay | [webinspector-and-sensors](references/webinspector-and-sensors.md) |
| Physical iPhone / iPad / Apple Watch, XCTest runner | `physical` | [physical-devices](references/physical-devices.md) |
| A command fails, devices shut down, a simulator boots without a display, `type` is dropped | any | [known-issues](references/known-issues.md) |

## Session loop

1. `device` `list` (filters: `name`, `runtime`, `family`). Devices show `in_use_by` and `protected`.
2. `device` `acquire` with `udid`, or with `name`/`runtime`/`family` to pick a free one (`boot` defaults to true,
   `create: true` makes a new pool device). Keep the returned `token`.
3. Pass `token` to `gesture`, `input`, `inspect`, `app`. Coordinates are 0-1 fractions of the screen, origin top-left.
4. `device` `release` when done. Leases also end with the MCP session.

## Rules

- Read before you look: `inspect` `describe` returns the AX tree, then only changes on repeat calls. Add
  `describe: true` to an action to get the change it caused. Take `inspect` `screenshot` (1x JPEG) only for what the
  tree omits, such as images, colors or layout.
- Prefer `gesture` `tap` with `target` (label, identifier, text…) over guessed coordinates.
- Protected devices are off limits. If another agent holds the device you need, use `device` `handoff_request`
  with a `note`; never force-release. Check `device` `sessions` to inspect active agent sessions and FIFO wait queues.
  When a `Handoff:` or `Queue:` line appears in your results, finish, then `handoff_release` (token, `to`), `release`,
  or `handoff_decline` with a reason.
- Check `device` `budget` before booting many simulators; `acquire` refuses when the host is full.
- Ask the user before deleting apps or data, sending push notifications to real apps, or acting on a physical device.
- Confirm results with a fresh `describe` or screenshot; do not assume an action worked.

## Errors

Match on the text the server returns (Korean lease messages and English tool messages are both real):

| Message contains | Do |
| --- | --- |
| `token is required` | Call `device` `acquire` first and pass the returned `token` |
| `This token belongs to another session` | Tokens are per MCP session. `acquire` your own; never reuse another agent's token |
| `임대 .*를 찾지 못했습니다` | The lease expired or was released (this replaces an "unknown token" error). `acquire` again |
| `사용 중입니다` | Another agent or the GestureHub app holds the device. Pick a free one, wait, or `handoff_request` with a `note` |
| `보호 기기` | The device is protected. Pick another one; do not try to unprotect it |
| `기기용인데` | The token was issued for another device. Use the `token` that matches the target `udid` |
| `조건에 맞는 빈 기기가 없습니다` | No free device matches `name`/`runtime`/`family`. Relax the filter, or `acquire` with `create: true` |
| `부팅 한도를 넘어` | Host boot ceiling reached. `device` `budget`, release idle devices, or reuse a booted one |
| `AX unavailable` | Retry once; the front app may be launching. Fall back to a screenshot |
| `action must be one of` | Use an action from the list in the message |
| `is required` (for example `x is required`) | Add the named argument. `vision_zoom` and `vision_hover` need `x` and `y` |
| `Device not reachable` | The physical device did not answer in time. Stop physical calls and ask a person to check what the message lists; retry after `physical` `list` shows it connected. If it says `delivery is unconfirmed`, check the screen before repeating input |

Other failures (SpringBoard crash loops, simulators that shut down together, a dropped first `type`): see
[known-issues](references/known-issues.md).

Capability status per OS and Xcode: `docs/CAPABILITY_LEDGER.md` in the GestureHub repository.
