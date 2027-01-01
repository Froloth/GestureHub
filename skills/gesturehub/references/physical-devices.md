# A real iPhone, iPad or Apple Watch

Real devices hold real data. Ask the person which device to use, and again before you send, buy, delete or change something.
Parameters: `help {"tool":"physical"}`.

## Start

1. `physical {"action":"list"}`. `connection_problem` says what the person must do first: connect, trust, pair. The list knows
   pairing and connection, not whether the screen is unlocked.
2. Check `approved` for the CoreDevice UUID. Then select the device on each connection. This shows no prompt.
   - `approved:true` and this is the intended device: `physical {"action":"allow","device":"<UUID>","approved_only":true,`
     `"ttl_seconds":1800,"purpose":"Check the login screen"}`. Do not ask again. The same call is right in a script. It never approves a device: it fails with `not_approved`, or with
     `approval_revoked` when somebody revoked the approval after your `list`.
   - Missing or false: ask the person which device to use. After the answer, call `physical allow` without `approved_only`. That
     approves the device for every program of this macOS account.
   - `revoked:true`: a person took the device back, in the menus of GestureHub.app or through an agent. Leave it alone. The person can
     allow it again in the same menus. `undo_revoke:true` does that too. Set it only when the
     person asks in this conversation to use this device again, never because a call was refused, and never in a script.
   - `approvals_problem` in the result: GestureHub.app cannot read its approvals. Tell the person the message and wait.

   When `approval_saved` is false, tell the person: the approval of this device is not saved. `warning` says why GestureHub.app
   could not write it, and the next `allow` or revoke that can write saves it too. Otherwise it ends when the app quits.
   `approvals_shared:false` in `list` means that this connection runs without GestureHub.app and has its own approvals. Those are
   never saved, and there is no `warning`.
3. The time of your work is your decision. Do not ask the person about it. Set `ttl_seconds` to what the work needs, from 5 seconds
   to 30 days, and write a `purpose` that the person understands: the menu bar menu shows both, with your
   program and its folder and not the name of `--owner`, and the person can stop the use there. Without `ttl_seconds` you get 86400. When the work takes
   longer, call `allow` again with a new `ttl_seconds`: it counts from now, and the selection and the runner stay. Other agents
   on the same device have times of their own. `list` shows them in `selected_by`.
   `work_time_ended` says that your time is over and that nothing was started or sent. Call `allow` with a new time and go on. This is
   no reason to ask the person: the device is still approved. It is not `not_approved` and not `approval_revoked`.
4. Finish with `physical release`, as soon as you are done. Release, selecting another device and MCP disconnect clear this
   connection’s selection. GestureHub.app keeps the approval of each UUID, also after a restart, and keeps the runner warm until the
   latest end that a connection has set for the device. Without the app, both end with the process.
5. To withdraw approval across connections, use `physical {"action":"release","device":"<UUID>","revoke":true}`.
   This also stops the runner. GestureHub.app remembers the revoke, and refuses the device to every client until a person
   approves it again. A device that is away or not paired gives `no_such_device` or `unavailable` first. App quit ends runners and selections, not approvals. Pairing, trust, unlocking, UI Automation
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
   switches apps without launching xcodebuild again. Other connections must call `xctest_start` again after a switch, and each
   connection after its work time ended and `allow` set a new one.
3. Poll `physical xctest_status` until ready before changing apps or sending input. Only status advances startup.
   `physical xctest_ping` checks that a ready runner still answers.
4. Use `physical xctest_activate` to bring the app forward if needed.
5. Use `physical xctest_describe`, then `physical xctest_tap` or `physical xctest_type` with one exact
   `identifier` or `label`.
6. Use `physical xctest_stop` only to **end** the shared runner. It keeps the approval.

Ready runners ping after 20 s idle on USB or 120 s on Watch and network file transport. Status polls do not
postpone pings. XCTest ends a runner 86400 s after its start, also when your work time is longer. After that, `xctest_start` starts a new
one, and the device may ask for UI Automation again. The runner also stops at the latest end that a connection has set. Rebuild older signed runners once with the current `PhysicalRunner/prepare.py`.

Disconnect, transport failure and xcodebuild exit end the runner. Check the screen before repeating any input.
After reconnecting, select the UUID again and call `xctest_start`. The signed build remains cached.

### Coordinates in the foreground app

For a game or canvas with no accessible children, use the same ready runner. Rebuild older runners with the current
prepare script. Use fractions from 0 to 1 of the app frame in its current orientation. Measure x from the left and y
from the top. The reply includes the normalized points and the app width and height in points.

- `physical {"action":"xctest_tap","x":0.5,"y":0.4}` taps one point. Omit both coordinates to use an identifier or label.
- `physical {"action":"xctest_swipe","x":0.5,"y":0.8,"x2":0.5,"y2":0.2}` drags up. Endpoints must differ.
  The optional `seconds` sets the initial press before dragging, from 0 to 10 seconds. The default is 0.05 seconds.
  `hold` keeps the finger on the end point, within half a point, before it lifts, for a control that works while it is held. `seconds` and `hold` together
  are at most 10 s.
  A full-screen app on iPhone or iPad usually gets the touch directly, without the wait of XCTest. Then the first press is at
  least 0.05 s, and the finger lifts at least 0.03 s after it reached the end point. Such a swipe is a flick: a page glides on,
  several times as far as the finger. With `hold` the finger goes back by half a point just before it lifts, so the page stops
  there. To move a page by the way of the finger, use `hold` 0.1. An app in a window, or an Xcode version without the direct
  way, gets the touch from XCTest: a page glides on also with `hold`. Look at the screen after a swipe.
- On iPhone and iPad the runner keeps the app size for up to 3 s while you tap and swipe by points. When the app or its window
  changed its size or orientation, call `xctest_ocr` or `xctest_describe` before the next point.

Without elements, `physical {"action":"xctest_ocr"}` finds texts in the app. Give `center_x` and `center_y` of a text to
`xctest_tap`. The language is detected. Set `languages` when it reads a text wrong. A runner of an earlier version does not
have it: build the runner again with `prepare.py`. `physical ocr` needs no runner, but its fractions are those of the whole
screen and not always those of the app.

### A script or another app

For a loop that needs no judgment, let the person run a script over the same runner. `xctest_start` with `reuse_only:true`
never starts a runner, so no prompt appears on the device. The contract and the examples are in
[docs/INTEGRATION.md](https://github.com/Froloth/GestureHub/blob/main/docs/INTEGRATION.md). Call `physical release` before the script starts.

### Command line

Run `gesturectl physical xctest_start <device> org.example` with the CoreDevice UUID and your app’s bundle ID. Keep that terminal open.
With GestureHub.app this command also approves a device that nobody has approved yet, for every program of the account.
It does so only after it has checked that the device is connected and unlocked and that the run configuration of the
signed runner has its test target. It does not check that the target app is installed. So an agent must ask the person
first, as for `physical allow`. When the start then fails, the approval stays. A revoked device is refused, and only a person may
add `--undo-revoke`. A warning on standard error says when the approval could not be saved.
Bring the target app forward on the device. Use the printed CLI session UUID in another terminal. The CLI bundled in GestureHub.app shares the
app’s runner with MCP. Ctrl-C closes the CLI input socket and detaches. Standalone binaries, `--no-app`
and local MCP fallback have process-local state. Exiting that process stops its private runner.

- `gesturectl physical xctest_tap <session> 0.5 0.4`
- `gesturectl physical xctest_tap <session> --label Next`
- `gesturectl physical xctest_swipe <session> 0.5 0.8 0.5 0.2 --seconds 0.05 --hold 1.5`
