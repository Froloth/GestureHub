---
name: gesturehub
description: Drive Xcode simulators (iPhone, iPad, Apple Watch, Apple TV, Vision Pro, foldable iPhone Duo) and allowed physical iPhone, iPad or Apple Watch through the GestureHub MCP server or gesturectl CLI. Use for multi-finger gestures, hardware buttons, crown/hinge/remote controls, AX-tree reading and element taps, app logs, scenarios, WKWebView inspection, sensor replay fixtures, and coordinating simulator use between agents. Not for Mac desktop apps or desktop browsers.
---

# GestureHub

MCP server: `gesturectl mcp` (8 tools: `device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`,
`physical`; each takes `action`). `gesturectl mcp --legacy-tools` serves the old 41 tools for clients that need them.
The same features exist as `gesturectl` commands (`gesturectl --help`).

**Read ONLY the one reference for your task:**

| Task | Tool / action | Read |
| --- | --- | --- |
| Get a simulator, share it, check host capacity | `device` list, acquire, release, budget, handoff_* | this file |
| Tap, swipe, pinch, buttons, text, hinge, crown, Vision Pro | `gesture`, `input` | [gestures-and-ax](references/gestures-and-ax.md) |
| Read the screen as an AX tree, wait for or press elements | `inspect` describe, wait, ax_action | [gestures-and-ax](references/gestures-and-ax.md) |
| Launch apps, settings, scenarios, logs, photos | `app`, `inspect` logs | [scenarios-and-logs](references/scenarios-and-logs.md) |
| Runtimes, device types, new devices | `library` | [scenarios-and-logs](references/scenarios-and-logs.md) |
| Web view DOM, JS, console, network, cookies | `webinspector` | [webinspector-and-sensors](references/webinspector-and-sensors.md) |
| Sensor replay fixtures (motion, location…) in a test app | `app` sensor_replay, `physical` sensor_replay | [webinspector-and-sensors](references/webinspector-and-sensors.md) |
| Physical iPhone / iPad / Apple Watch, XCTest runner | `physical` | [physical-devices](references/physical-devices.md) |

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
  with a `note`; never force-release. When a `Handoff:` line appears in your results, finish, then
  `handoff_release` (token, `to`) or `handoff_decline` with a reason.
- Check `device` `budget` before booting many simulators; `acquire` refuses when the host is full.
- Ask the user before deleting apps or data, sending push notifications to real apps, or acting on a physical device.
- Confirm results with a fresh `describe` or screenshot; do not assume an action worked.

## Errors

| Message contains | Do |
| --- | --- |
| `token is required` / `unknown token` | `device` `acquire` first; tokens from other sessions are refused |
| `budget` / ceiling | `device` `budget`, release idle devices, or reuse a booted one |
| `protected` | Pick another device |
| `AX unavailable` | Retry once; the front app may be launching. Fall back to a screenshot |
| `action must be one of` | Use an action from the list in the message |

Capability status per OS and Xcode: `docs/CAPABILITY_LEDGER.md` in the GestureHub repository.
