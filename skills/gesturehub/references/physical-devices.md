# A real iPhone, iPad or Apple Watch

Real devices hold real data. Ask the person which device to use, and again before you send, buy, delete or change something.
Parameters: `help {"tool":"physical"}`.

## Start

1. `physical {"action":"list"}`. `connection_problem` says what the person must do first: connect, trust, pair. The list knows
   pairing and connection, not whether the screen is unlocked.
2. Check `daily_allowed` for the CoreDevice UUID. Ask the person which device to approve when there is no
   current approval. When it is true and this is the intended device, reuse that choice across tasks.
   Call `physical allow` with its UUID on each connection. This selects one device and shows no prompt.
3. Finish with `physical release`. Release, selecting another device and MCP disconnect clear this connection’s
   selection. GestureHub.app keeps each UUID’s approval and warm runner in memory for **24h (86400 s)** from
   first allow. Reconnecting, reselecting and switching apps do not extend that deadline.
4. To withdraw approval across connections, use `physical {"action":"release","device":"<UUID>","revoke":true}`.
   This also stops the runner. App quit clears all approvals and runners. Pairing, trust, unlocking, UI Automation
   prompts and permission for sensitive actions remain with the person.

## What works on which device

| | iPhone | Apple Watch | iPad |
| --- | --- | --- | --- |
| Picture, also when locked | yes | yes | yes |
| Raw tap and swipe in portrait | yes | yes | no |
| Normalized tap and swipe (test runner) | yes | yes | yes |
| Buttons and direct typing | yes | no | no |
| Elements by name (test runner) | yes | yes | yes |

An Apple TV or an Apple Vision Pro as a real device is not supported; use their simulators. Two fingers, rotation, unlocking,
installing and logs are not there either. `help {"query":"install on a real iPhone"}` names the way of Xcode.

## Raw touch

Places are **points** of the portrait screen, not fractions as on a simulator and not pixels of the picture. Take
`physical screenshot`, and convert with the size in points: point = pixel × width in points ÷ width of the picture. When you do
not know the size, a tap far outside is refused, sends nothing, and the error names the size.

The device must be unlocked and upright. `acknowledged` true means that the input was delivered, not that the app reacted: look
again. With false nobody knows; look *before* you repeat.

A line break in a text presses Return and can send a message.

## The XCTest runner

Use it for an iPad, for text that a US keyboard does not have, and when places are unsafe. `physical allow` alone is not enough:
the actions below need a runner that is started and ready, an unlocked device, and for elements the app in front.

1. Once for each platform the person builds a signed runner. Ask for the team and the bundle prefix; never write them into the
   repository. `help {"tool":"physical","action":"xctest_start"}` has the command.
2. Call `physical xctest_start` with `bundle_id` on each connection. On a cold start the device may request
   UI Automation approval. If startup fails, let the person approve it before starting again.
   With a ready runner, `reused:true` means the same runner activated the requested app. Changing `bundle_id`
   switches apps without launching xcodebuild again. Other connections must call `xctest_start` again after a switch.
3. Poll `physical xctest_status` until ready before changing apps or sending input. Only status advances startup.
   `physical xctest_ping` checks that a ready runner still answers.
4. Use `physical xctest_activate` to bring the app forward if needed.
5. Use `physical xctest_describe`, then `physical xctest_tap` or `physical xctest_type` with one exact
   `identifier` or `label`.
6. Use `physical xctest_stop` only to **end** the shared runner. It keeps the daily approval.

Ready runners ping after 20 s idle on USB or 120 s on Watch and network file transport. Status polls do not
postpone pings. The runner has 86400 s idle and total execution limits. The app enforces the earlier approval
deadline even when no clients remain. Rebuild older signed runners once with the current `PhysicalRunner/prepare.py`.

Disconnect, transport failure and xcodebuild exit end the runner. Check the screen before repeating any input.
After reconnecting, select the UUID again and call `xctest_start`. The signed build remains cached.

### Coordinates in the foreground app

For a game or canvas with no accessible children, use the same ready runner. Rebuild older runners with the current
prepare script. Use fractions from 0 to 1 of the app frame in its current orientation. Measure x from the left and y
from the top. The reply includes the normalized points and the app width and height in points.

- `physical {"action":"xctest_tap","x":0.5,"y":0.4}` taps one point. Omit both coordinates to use an identifier or label.
- `physical {"action":"xctest_swipe","x":0.5,"y":0.8,"x2":0.5,"y2":0.2}` drags up. Endpoints must differ.
  The optional `seconds` sets the initial press before dragging, from 0 to 10 seconds. The default is 0.05 seconds.

### Command line

Run `gesturectl physical xctest_start <device> org.example` with the CoreDevice UUID and your app’s bundle ID. Keep that terminal open.
Bring the target app forward on the device. Use the printed CLI session UUID in another terminal. The CLI bundled in GestureHub.app shares the
app’s daily runner with MCP. Ctrl-C closes the CLI input socket and detaches. Standalone binaries, `--no-app`
and local MCP fallback have process-local state. Exiting that process stops its private runner.

- `gesturectl physical xctest_tap <session> 0.5 0.4`
- `gesturectl physical xctest_tap <session> --label Next`
- `gesturectl physical xctest_swipe <session> 0.5 0.8 0.5 0.2 --seconds 0.05`
