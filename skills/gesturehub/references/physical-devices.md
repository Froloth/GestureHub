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
| Tap and swipe at a place | yes | yes | no: use the test runner |
| Buttons and direct typing | yes | no | no |
| Elements by name (test runner) | yes | yes | yes, but it cannot scroll |

An Apple TV or an Apple Vision Pro as a real device is not supported; use their simulators. Two fingers, rotation, unlocking,
installing and logs are not there either. `help {"query":"install on a real iPhone"}` names the way of Xcode.

## Touch at a place

Places are **points** of the portrait screen, not fractions as on a simulator and not pixels of the picture. Take
`physical screenshot`, and convert with the size in points: point = pixel × width in points ÷ width of the picture. When you do
not know the size, a tap far outside is refused, sends nothing, and the error names the size.

The device must be unlocked and upright. `acknowledged` true means that the input was delivered, not that the app reacted: look
again. With false nobody knows; look *before* you repeat.

A line break in a text presses Return and can send a message.

## Elements by name: the XCTest runner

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

The runner ends after a short rest and after its total time. When a call says that the session ended, do not repeat the input:
look at the screen, then start again. A new start ends the runner of another agent on the same device.
