---
name: gesturehub
description: Drive Xcode simulators (iPhone, iPad, Apple Watch, Apple TV, Vision Pro, foldable iPhone Duo), allowed physical iPhone, iPad or Apple Watch, Mac desktop apps and desktop browsers through the GestureHub MCP server or the gesturectl, mac-cu and browserctl commands. Use for touch gestures, hardware buttons, screenshots, AX-tree reading and element taps, app logs, scenarios, WKWebView inspection and sensor replay; for reading and operating Mac apps (get_app_state, act) and guided walkthroughs where the person does each step (tutor); for web pages in the person's Chrome or Safari, WebKit or a separate Chromium (browser, browserctl); and for wait queues and handoffs between agent sessions. 시뮬레이터·실기기 실행과 조작, 터치·스크린샷·AX 트리·앱 테스트, 맥 앱 조작과 화면 확인, 단계별 따라하기, 웹 페이지 열기·읽기·클릭·입력, 사용 대기열과 에이전트 협조에 사용한다.
metadata:
  version: "4.0.0"
---

# GestureHub

One MCP server (`gesturectl mcp`) for simulators, real devices, Mac apps and web pages. Each tool takes an `action`.
`gesturectl` has most of the same actions as commands, and some that no tool has.

## Ask `help` before you say yes or no

These pages explain order and judgment. The facts are in the server and always fit its version:

- `help {"query":"wait until a spinner is gone"}` finds an action by what you want. It also finds what does **not** exist, with
  the reason and the nearest way.
- `help {"tool":"gesture","action":"tap"}` gives every parameter, unit, limit, error, an example and the command.
- `help {}` lists everything.

Never say that a feature is missing, and never send a parameter from memory, before `help` has answered. An invented name is
an error, and nothing is sent. An older client can have a list with other names; there `help` answers in the names of that
list. Without a connection, read the same text in [catalog](catalog/): one page for each tool, which links to more pages when the
tool is long, and [commands](catalog/commands.md) for the shell.

## Read one page for your task

| Task | Tools | Page |
| --- | --- | --- |
| Touch, type, buttons, hinge, crown, TV remote, Vision Pro; read the screen of a simulator | `gesture`, `input`, `inspect` | [gestures-and-ax](references/gestures-and-ax.md) |
| Install and start apps, logs, scenarios, network, CPU, settings, saved states, pool, runtimes, web hub, remote | `app`, `inspect`, `device`, `library` | [scenarios-and-logs](references/scenarios-and-logs.md) |
| A web view or Safari page in a simulator or on a USB device; sensor timelines | `webinspector`, `app` | [webinspector-and-sensors](references/webinspector-and-sensors.md) |
| A real iPhone, iPad or Apple Watch | `physical` | [physical-devices](references/physical-devices.md) |
| A Mac app | `get_app_state`, `act` | [mac-apps](references/mac-apps.md) |
| A web page in a desktop browser: headless, or the person's Chrome or Safari | `browser` | [browser](references/browser.md) |
| Show the person where to click on the Mac | `tutor` | [tutor](references/tutor.md) |
| A Mac call was refused or ended half way; a sign-in | `get_app_state`, `act` | [recovery](references/recovery.md) |
| Permissions, approvals, modes, missing tools | all | [setup](references/setup.md) |
| A simulator behaves strangely | all | [known-issues](references/known-issues.md) |

## Real devices

Select one UUID per connection with `physical allow`, and with `approved_only:true` whenever the person has not chosen it just
now. GestureHub.app remembers the approval, also after a restart. The time is your decision and not a question for the person: give
`ttl_seconds` for what the work needs and a `purpose` that the person understands, call `allow` again with a new time when it takes
longer, and `physical release` when you are done. `work_time_ended` means the same: `allow` with a new time and go on. The runner
stays warm across `release` and MCP sessions until the latest end that a connection set. `xctest_start` reuses the runner and switches to the requested app. Use `xctest_stop` for teardown and `release` with
`revoke:true` to withdraw approval. A revoked device stays refused with `approval_revoked`.

## Simulators: lease, work, release

1. `device {"action":"list"}` shows who uses what. `device {"action":"acquire","family":"iPhone"}` leases a free one, and
   `udid` a chosen one. Keep the `token`.
2. Give the `token` to `gesture`, `input`, `inspect` and `app`. `webinspector` needs none when this connection holds the lease.
3. `device {"action":"release","token":"T"}` as soon as you are done. The end of the connection releases too.

Another agent has your device: `device {"action":"handoff_request","udid":"U","note":"run tests"}`, or take a free one. Never
use `--force`; only the person may. When a line with `Handoff:` or `Queue:` is in a result, finish soon and release.

## Rules for all areas

- Read text before pictures: `inspect describe`, `get_app_state`, `browser read`. Take a picture only for what the text leaves out.
- A result says what was **sent**, seldom what the app did. Look again before you report success, and before you repeat.
- Name elements instead of guessing places: `target` on a simulator, `element` on the Mac and in a browser.
- Ask before selecting a real device unless `physical list` shows `approved: true` for the intended UUID.
  With that approval, call `physical allow` with `approved_only:true` and do not ask again for routine inspection or testing.
- `approval_revoked` means that a person took the device back, for example in the menu bar menu. Do not work around it. The person
  can allow the device again there. Set `undo_revoke:true` only when the person
  asks in this conversation to use the device again.
- Always ask right before you delete, send, pay, change settings or upload, even on an approved device.
- Never automate a password, a passcode or a sign-in, and never ask for a secret in the chat.
- A refusal by the person ends that way. Do not look for another one.

## Errors

A wrong call answers `<key>: <reason>`, the nearest name, the valid ones and a `help` call. Nothing was sent: correct the call.
Some messages are Korean:

| Message contains | Do |
| --- | --- |
| `is missing, expected` | Add that parameter. For `token`, call `device acquire` first |
| `This token belongs to another session` | Tokens belong to one connection. Acquire your own |
| `임대 .*를 찾지 못했습니다` | The lease is over. Acquire again |
| `사용 중입니다` | Someone holds the device. Take a free one, wait, or send a handoff request |
| `보호 기기` | The person protects this device. Take another one |
| `기기용인데` | The token is for another device |
| `조건에 맞는 빈 기기가 없습니다` | No free match. Use wider filters, or `create` |
| `부팅 한도를 넘어` | The Mac is full. See `device budget`, and release what you do not need |
| `AX unavailable` | The app may still start. Try once more, then use a picture |
| `Device not reachable` | A real device did not answer. Ask the person to check it |
| `delivery is unconfirmed` | The input may have arrived. Look at the screen before you repeat it |
