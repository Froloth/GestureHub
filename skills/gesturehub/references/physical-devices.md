# A real iPhone, iPad or Apple Watch

Real devices hold real data. Ask the person which device to use, and again before you send, buy, delete or change something.
Parameters: `help {"tool":"physical"}`.

## Start

1. `physical {"action":"list"}`. `connection_problem` says what the person must do first: connect, trust, pair. The list knows
   pairing and connection, not whether the screen is unlocked.
2. Ask the person, then `physical allow` with the UUID of the list, not with the name. One device for each connection.
3. `physical release` at the end. It also stops the test runner.

`physical allow` asks nobody. The question to the person is your job.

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
2. `physical xctest_start` with the app. The first time, the person must allow UI Automation on the device; then start again.
3. Ask `physical xctest_status` until it says ready. Only this call moves it on. A Watch or a network connection takes longer.
   `physical xctest_ping` asks a ready runner whether it still answers.
4. `physical xctest_activate` brings the app to the front.
5. `physical xctest_describe`, then `physical xctest_tap` or `physical xctest_type` with one `identifier` or `label`, exactly as
   it stands there.
6. `physical xctest_stop`.

### Coordinates in the foreground app

For a game or canvas with no accessible children, use the same ready runner. Rebuild older runners with the current
prepare script. Use fractions from 0 to 1 of the app frame in its current orientation. Measure x from the left and y
from the top. The reply includes the normalized points and the app width and height in points.

- `physical {"action":"xctest_tap","x":0.5,"y":0.4}` taps one point. Omit both coordinates to use an identifier or label.
- `physical {"action":"xctest_swipe","x":0.5,"y":0.8,"x2":0.5,"y2":0.2}` drags up. Endpoints must differ.
  The optional `seconds` sets the initial press before dragging, from 0 to 10 seconds. The default is 0.05 seconds.

### Command line

Run `gesturectl physical xctest_start <device> org.example` with the CoreDevice UUID and your app’s bundle ID. Keep that terminal open.
Bring the target app forward on the device. Use the printed CLI session UUID in another terminal. CLI and MCP sessions
are separate. Press Ctrl-C in the first terminal to stop the runner and release the device.

- `gesturectl physical xctest_tap <session> 0.5 0.4`
- `gesturectl physical xctest_tap <session> --label Next`
- `gesturectl physical xctest_swipe <session> 0.5 0.8 0.5 0.2 --seconds 0.05`

Once ready, CLI and MCP sessions send a keep-alive ping after 20 s of idle time on USB or 120 s on Apple Watch and
network connections. Polling `xctest_status` does not postpone the next ping. The runner exits after 30 minutes
(1800 s) without a request. XCTest allows up to 4 hours (14400 s) in total.

Rebuild a cached runner with the old 900 s limit once using `PhysicalRunner/prepare.py`. Later reconnects reuse
the signed runner. If the session ends, check the screen before repeating any input. Call `xctest_start` to
reconnect. A new start ends the runner of another agent on the same device.
