# Using GestureHub from a script or another app

A program can use GestureHub without a language model. This document is the contract for that. It covers all tools of the
joined list: simulators, real devices, Mac apps and browsers.

The key words MUST, MUST NOT, SHOULD and MAY are used as in RFC 2119 and RFC 8174.

## The entry point

Run `gesturectl --owner <name> mcp` as a child process. It speaks MCP over standard input and output: one JSON-RPC 2.0
message on each line. This is the only supported entry point. `<name>` is the name that others see while your program uses
a device or a simulator.

`gesturectl` is in `Contents/MacOS` of GestureHub.app. A program SHOULD NOT assume where the app is. It SHOULD take the path
as a setting, or look for the app by its bundle identifier `dev.gesturehub.GestureHub`:

```sh
mdfind 'kMDItemCFBundleIdentifier == "dev.gesturehub.GestureHub"'
```

In Swift, use `NSWorkspace.shared.urlForApplication(withBundleIdentifier:)`.

`gesturectl` starts the app when needed. With `--no-app` there are no Mac apps and no browsers, and a runner on a real device
ends with your process. A program that shares a runner with agents MUST NOT use `--no-app`, because the shared runners live in
the app.

`gesturectl` cannot always start the app. It does not try when `CI` is `1` or `true`, or when `GESTUREHUB_NO_AUTO_LAUNCH` is `1`.
Then the calls of simulators and real devices run in your own process, and browsers and Mac apps answer `unavailable`. For a real
device that is a different state, see [Shared or not](#shared-or-not). Open the app before your program when it needs the app.
The `gesturectl` in GestureHub.app also has a third state. When `GESTUREHUB_STATE_DIR` is set and no app runs for that folder,
the calls that need the app answer `unavailable`, and `gesturectl` does not run them in your process. `help` still answers. This
does not apply to `--no-app` or to a `gesturectl` outside of the app: these run the calls of simulators and real devices
themselves.

The reply to `initialize` has the number of the contract:

```json
{"capabilities": {"experimental": {"gesturehub": {"contract": 1}}}}
```

A program SHOULD stop when the number is not the one that it knows. The number goes up when a field or a code changes its
meaning or goes away. New fields, actions and codes can appear without a new number. A program MUST ignore fields that it
does not know, and MUST treat a code that it does not know as `failed`.

## Calls

Send `tools/call` with the name of the tool and its arguments. Most tools take an `action`. `help` describes each one:
`{"tool": "inspect", "action": "ocr"}`.

Read `isError` first, and then `structuredContent`. A program MUST NOT read the texts in `content` to find a state or an
error, because they are for people and can change. Some actions give only a text or a picture, for example `inspect describe`,
`inspect logs`, `get_app_state` and `browser page`. Their text has no contract. The picture of a screenshot is the item of
`content` with the type `image`.

Results of actions that change something can have `effect`. `sent` and `partial` mean that the input went out, and that
nobody checked what the app did.

## Errors

A call that fails has `isError: true` and this content:

```json
{"error": {"code": "no_runner", "message": "Error: No live XCTest runner for this device. Nothing was started."}}
```

These codes can come from every tool:

| Code | Meaning | What a program can do |
| --- | --- | --- |
| `invalid_arguments` | The call is wrong. Nothing was sent. | Correct the program |
| `not_allowed` | This connection has no right to the device or simulator: no lease, no selection, or somebody ended it. | Acquire it, or for a real device see [Approval](#approval) |
| `busy` | Another connection has it, or was using it for too long. | Try again later |
| `refused` | A rule or a state refuses the call. | Read the message |
| `timeout` | What the call waited for did not come. | Look at the screen |
| `unconfirmed` | Input may have gone out. Nobody knows what it did. | MUST NOT repeat the input before looking at the screen |
| `unavailable` | This part of GestureHub or this device cannot be used now. | Tell the person |
| `cancelled` | The call was cancelled. No input went out to a real device, and no change to a page in `webinspector`. | |
| `failed` | Another error. | Tell the person |

More codes of real devices:

| Code | Meaning | What a program can do |
| --- | --- | --- |
| `not_approved` | `approved_only` was set, and nobody has approved the device. Nothing was selected or saved. | Let the person choose the device in an agent |
| `approval_revoked` | Somebody revoked the approval of the device. Nothing was selected, started or saved. See [Approval](#approval) for the calls that give it. | MUST NOT set `undo_revoke` by itself. Tell the person |
| `work_time_ended` | The time that this connection set for its work is over. Nothing was started or sent. The approval is still there. | Call `allow` with a new `ttl_seconds` and go on, or stop. See [The time of the work](#the-time-of-the-work) |
| `no_such_device`, `unreachable`, `connection_refused` | The device cannot be used now. `allow` gives `no_such_device` and `unavailable` before it looks at the approval, so also for a revoked device. | Tell the person |
| `locked`, `lock_state_unknown`, `wrong_orientation` | The device is not in a state for input. Nothing was sent. | Tell the person |
| `unsupported` | This kind of device does not have the action. | Use another action |
| `no_runner` | `reuse_only` was set, and no runner is alive. Nothing was started. | Let an agent or a person start one |
| `no_session` | This connection has not called `xctest_start` for the app. | Call `xctest_start` |
| `runner_error`, `runner_ended`, `runner_lost` | The runner answered with an error, or it ended. | Look at the screen, then call `xctest_start` |

Simulators also use `no_such_device` when no simulator fits, and `no_baseline` for `inspect compare`. Browsers have more
codes, such as `stale_ref`, `missing_tab` and `policy_blocked`. Mac apps have `stale_target`, `accessibility_required` and
`protected_surface`. After `approval_denied`, `approval_timeout` or `human_required` a program MUST NOT repeat the call,
because a person decides. Failed calls of browsers and Mac apps also keep their own fields, such as `effect` and `hint`.

Some calls give a JSON-RPC `error` instead of a result: a wrong method, a second call with the ID of a running one, a call that
was cancelled before it started (`-32800`), and a call that was running when the app was lost (`-32000`). When the lost call was
an input, a program MUST treat it as `unconfirmed`. GestureHub does not repeat a call.

A call can end before its cancellation arrives. An input to a real device then keeps its answer, because it went out. The same is
true for `eval`, `navigate` and `reload` of `webinspector`, and for `console` and `network` with a reload or an address. When the
change went out and its answer did not come, the code is `unconfirmed`.

A program SHOULD set a deadline for each answer, and SHOULD stop `gesturectl` when it does not end after the end of its input.
One call to a real device can take two minutes: up to 60 seconds for its turn and up to 60 seconds for its work. An input
without an answer is `unconfirmed`.

## A simulator

1. `device` `{"action": "acquire", "name": "iPhone 17"}` leases and boots a simulator. The result has `token` and `udid`.
   Without a name, `family` or `runtime`, any free one fits.
2. `app` `{"action": "launch", "token": …, "bundle_id": …}` starts an app.
3. `inspect` `{"action": "ocr", "token": …}` gives `items` with `text`, `confidence`, `center_x` and `center_y`. It reads
   Korean, English and Japanese. Set `languages` for others.
4. `gesture` `{"action": "tap", "token": …, "x": <center_x>, "y": <center_y>}` taps there.
5. `device` `{"action": "release", "token": …}` gives the simulator back. The lease also ends with the connection.

## A real device

| Action of `physical` | Arguments | Fields |
| --- | --- | --- |
| `list` | | `approvals_shared`; `allowed`: the UUID of your selection, or `null`; `devices`: see [The rows of `list`](#the-rows-of-list); when the approvals cannot be read, `approvals_problem` |
| `allow` | `device`, `ttl_seconds`, `purpose`, `approved_only`, `undo_revoke`, `hardware_udid` | `allowed`: the device with the fields of a row that come from the inventory, without `connection_problem`; `ends_at`; `approval_saved`; when the selection has one, `purpose`; when the approval of this device could not be saved, `warning`; when it is known, `portrait_points` with `width` and `height` |
| `xctest_start` | `bundle_id`, `reuse_only` | `state`, `reused`, `session`, `transport` |
| `xctest_status` | | `state`: `starting` or `ready` |
| `xctest_ocr` | `languages` | `items`: `text`, `confidence`, `x`, `y`, `width`, `height`, `center_x`, `center_y`; `image_width`, `image_height` |
| `xctest_describe` | `structured: true` | `elements`: `type`, `identifier`, `label`, `enabled`, `depth`, and when the element has one, `value`; `truncated` |
| `xctest_wait` | `identifier` or `label`, `seconds` | `found` |
| `xctest_tap`, `xctest_swipe`, `xctest_type`, `xctest_activate` | see `help` | `acknowledged`, `message` |
| `ocr` | `languages` | as `xctest_ocr` |
| `screenshot` | `max_size` | none; the picture is in `content` |
| `release` | `device`, `revoke` | `released`, and with `revoke`, `revoked` and `approvals_shared` |

`acknowledged: true` means that the input was delivered. It does not say what the app did. With `false` nobody knows if it was
delivered.

**Which picture fits a tap.** `xctest_ocr` reads a picture of the app, so its `center_x` and `center_y` are the fractions of
the app frame that `xctest_tap` takes. `ocr` and `screenshot` show the whole screen as the device gives it and need no runner.
Their fractions fit `xctest_tap` only when the app fills the screen and the picture is upright. Use them to look, not to aim. This was measured on iPad and
iPhone simulators with iOS 27.3: portrait, both landscapes, and an iPad window that is smaller than the screen. Split View and
real devices have not been measured.

**Languages.** `ocr` and `xctest_ocr` detect the language. With `languages`, for example `["de", "en"]`, they read only those.
A language that this Mac cannot read is `invalid_arguments`, and the message lists the ones that it can.

**The runner.** The actions `xctest_…` need a test runner that you build once for each platform, signed by your own developer
team. `python3 <GestureHub.app>/Contents/Resources/PhysicalRunner/prepare.py --help` shows how. `xctest_ocr` needs a runner of
this version. An older one gives `runner_error` with the advice to build it again.

### The rows of `list`

A field that is not there has no value. Only `allowed` of `list` and `connection_problem` can be `null`. A program MUST NOT
expect a field that this table does not call always there.

| Field | When it is there |
| --- | --- |
| `identifier`, `name`, `platform` | Always. `platform` is `iPhone`, `iPad` or `appleWatch`. `name` is the name that the inventory gives, and can be empty or the same for two devices |
| `connection_problem` | Always. `null` when the device can be used, otherwise a text |
| `model`, `osVersion`, `transport`, `connectionState`, `pairingState`, `tunnelState`, `hardwareUDID` | When the inventory has them |
| `approved` | Unless `approvals_problem` is there. `true` or `false` |
| `revoked` | Only as `true` |
| `selected_by` | When a connection has the device selected and it is not revoked. Each item has `name` and `ends_at`, `purpose` when the connection gave one, and `this_connection` only as `true` |
| `in_use` | When a connection is writing to the device: `by`, `action` and `waiting` |

### Approval

A person decides which real devices programs may use. They choose a device once, in an agent. `list` then has `approved: true`
for it, until the person stops the use in the menus of GestureHub.app or somebody calls `release` with `revoke: true`. `allow`
asks nobody. How long the work takes is another thing, and only the program decides it: see
[The time of the work](#the-time-of-the-work).

A program MUST call `allow` with `approved_only: true`. It then selects the device only while the approval exists. Otherwise it
gives `not_approved` or `approval_revoked`. The check and the selection are one step. An agent that uses an approval again MUST
do the same. Only a program whose user has just chosen the device MAY call `allow` without `approved_only`. That call approves the
device for every program of the account.

**A revoke stays.** GestureHub.app remembers the revoked device by its UUID and its hardware identifier, also after a restart.
`list` has `revoked: true` for it. No client can select it, but not every one gets the same answer:

| Call | Answer for a revoked device |
| --- | --- |
| `allow` without `undo_revoke` | `no_such_device` when the device is not in the inventory. `unavailable` when `list` has a `connection_problem` for it. Otherwise `approval_revoked`, with or without `approved_only`, also for a paired network device whose tunnel is not connected now |
| A new call that uses the selection of `physical`: every action except `list`, `allow` and `release` with `device` | `approval_revoked`, on a connection that lost its selection by the revoke, and for each call with the `device` of a revoked UUID. After somebody approved another device with the same UUID `not_allowed` |
| A call of `physical` that was running when the revoke came | `approval_revoked` for `allow`, and for a call that was waiting for other calls that write to the device. `not_allowed` after that. Nothing more goes out. An input that was going out keeps its answer |
| `release` with `device` | No error. `released: true` when this connection had selected the device, and `revoked: false` with `revoke: true`, because it was revoked before |
| `webinspector` on that connection | `not_allowed`, and `unconfirmed` when a change to the page had gone out in the same call |
| `allow` on the list of `--areas simulator` | The same refusal as a text. That list has no codes |
| `--legacy-tools` | That list has no `physical` |
| `gesturectl physical xctest_start` | The same refusal as a text on standard error, and a status that is not 0 |

The person allows it again in the menus of GestureHub.app. `allow` with `undo_revoke: true` and
`gesturectl physical xctest_start --undo-revoke` do the same. A program MUST NOT set
`undo_revoke`, unless its user has asked in this moment to use the device again. It cannot be used together with `approved_only`. When two
devices with the same UUID were revoked and the inventory does not say which one is there, it gives `unavailable` and approves
nothing. A device that nobody had approved is not remembered as revoked.

**An approval and a selection are for one piece of hardware.** The same UUID with another `hardwareUDID` is another device. When it
appears while a connection has the first one selected, `allowed` of `list` is `null`, and `screenshot`, `ocr`, raw input and
`sensor_replay` give `not_allowed`. `allow` with `hardware_udid` gives `no_such_device` when the UUID has other hardware than that.

**`gesturectl physical xctest_start` can approve.** This command of the terminal selects the device itself. A person who types it
approves a device that nobody has approved yet, for every program of the account. It first checks that the device is connected and
unlocked, and that the run configuration of the signed runner is there and has its test target. It approves only then, and only the
hardware that it checked. It does not check that the target app is installed or that the device accepts the runner. The approval
stays when the start fails after that, for example because the person refuses the UI Automation prompt. A program MUST use
`gesturectl mcp` instead.

`approval_saved: false` means that the approval of this device is not in the file of GestureHub.app. It counts until the process
that keeps it ends. When the app could not write the file, `warning` says why. The next `allow` or `release` with `revoke: true`
that can write the file saves this approval too, also when it is for another device. The command of the terminal prints the warning
on standard error. Without the app (`approvals_shared: false`) there is no file. Then `approval_saved` is always `false`, there is no
`warning`, and the approval ends with your process.

The approvals are in `physical-devices.json` in the state folder of GestureHub.app. It is not an interface: a program MUST NOT read
or change it. While the app cannot read this file, or cannot understand it, nobody knows what was approved or revoked. Then `list`
has `approvals_problem`, `allow` and `release` with `revoke: true` give `unavailable`, and the file stays as it is. Each call tries
again until the app has read the file once. After that it does not look for changes. Before it writes, it compares the file with
what it read or wrote last. When another program has changed or removed it, the app does not replace it: `allow` has
`approval_saved: false` with a `warning`, and `release` with `revoke: true` fails, until the app is opened again. A change between
that comparison and the write can get lost.

Every program of your macOS account can run `gesturectl`. GestureHub does not tell them apart: `--owner` is a name for
people, not a proof. Unlocking, UI Automation prompts and permission to send, buy or delete stay with the person.

**The person can look and stop at any time.** The menu of the menu bar item and the device menu of a simulator window show each
device that a connection has selected or that has a live runner, with its agent, the `purpose` and the time left. The agent is the program and the
folder that GestureHub finds for the process, not the name of `--owner`. So a program SHOULD give a `purpose` that says who works. The
action there is a revoke: every selection of the device ends, the runner stops after an input that is going out, and each client gets
`approval_revoked`. A revoked device stays in the menus with an action to allow it again. The app does not ask, notify or open a
window for this.

### The time of the work

`allow` takes `ttl_seconds` and `purpose`, as `device acquire` does for a simulator. They belong to the selection of this
connection. Two connections on one device have two times, and none of them can change the time of the other.

- `ttl_seconds` counts from now: 5 to 2592000 (30 days). Without it a new selection gets 86400. Another value is
  `invalid_arguments` and changes nothing.
- `purpose` is a short text that a person understands. The person sees it in the menus of the app, and other connections in `list`.
- `allow` again with `ttl_seconds` sets a new end from now, earlier or later. Without it the end stays. The same is true for `purpose`.
- `ends_at` in the result of `allow` is the end in ISO 8601, a whole second. The time is rounded up to it, so a call can start until
  then and not after it. `selected_by` in `list` has the `name`, the `ends_at` and, when supplied, the `purpose` of every connection
  that works with the device. `this_connection: true` marks your own.
- The time also runs while the Mac sleeps. It does not change when somebody sets the clock of the Mac. `ends_at` in `list` then
  shows the same end on the new clock, rounded to the second. So after such a change it can be off by up to one second, and the
  elapsed time decides.
- `release` ends the time at once. A selection does not survive the end of the connection or of GestureHub.app.

A program SHOULD state the time that its work needs and a purpose, and SHOULD call `release` when it is done. It does not ask a
person about the time.

After `ends_at` `allowed` of `list` is `null`, and each call that uses the selection gives `work_time_ended` until the next `allow`:
every action of `physical` except `list`, `allow` and `release` with `device`, and `webinspector` for a page of the device. `release`
with `device` works as before the end and gives `released: true`. After it the code is `not_allowed`, because nothing is selected any
more. A call that was waiting, for its turn or for the runner, does not start. An input that was already going out is not cut, and its answer is the
true one. `allow` with a new time goes on, with `approved_only: true` as before, and no person has to approve anything. The end also
ended the use of the runner by this connection: call `xctest_start` again, otherwise the code is `no_session`. While the runner is
alive it gives `reused: true`, and the device asks nothing. A revoke is stronger than every time: then the code is `approval_revoked`.

The runner is shared. After a `release` it stays until the latest end that a connection set for the device, and stops then, after a
running input. XCTest itself ends a runner 86400 seconds after its start. For longer work call `xctest_start` again. The device can
then ask the person for UI Automation.

### Shared or not

Approvals, runners, `selected_by` and `in_use` are in GestureHub.app. When `gesturectl` runs without the app, it has its own.
Then `list` has `approvals_shared: false`. Every device is `approved: false` at first, there is no runner, and a revoke does not
change the approvals of the app. A program that needs the ones of the app MUST check `approvals_shared` before it reads
`approved`, and `release` with `revoke: true` says it again for the revoke.

### Handing over between an agent and a program

1. The agent starts the runner with `xctest_start`, and calls `release` when it has finished. The runner stays alive until the latest
   `ends_at` that a connection has set. So the agent sets a time that is long enough for the program to begin.
2. The program calls `allow` with `approved_only: true` and its own `ttl_seconds` and `purpose`, and `xctest_start` with `reuse_only: true`. It gets `reused: true` and
   no prompt appears on the device. When there is no runner it gets `no_runner`, and the approvals stay as they were.
3. The program calls `xctest_status` until `state` is `ready`, and then `xctest_activate` before it reads or taps. A runner that was
   still starting has not brought the app forward, and `xctest_ocr` gives `runner_error` when the app is not in front.
4. The program calls `release`. It MUST NOT call `xctest_stop`, because that ends the runner for everybody.
5. The agent calls `allow` with `approved_only: true`, and `xctest_start` again. With `approval_revoked` it asks the person and
   does not approve the device by itself.

Calls that write to one device take turns. Nothing is reserved between two calls. `selected_by` in `list` names the
connections that have selected the device, and until when. `in_use` is the queue of these turns for the UUID of the row: the connection that is
writing now (`by`, `action`) and the number that wait (`waiting`).

### Examples

`Examples/PhysicalLoop` has the same small program in Python and in Swift: read the text of an app, tap a text when it is
there, repeat. They need no package. The Python that comes with the developer tools of Xcode is enough. The tests run both of
them (`PhysicalContractTests`). They tap a text only when exactly one text on the screen is equal to the wanted one. Both compare
the texts in lower case and in the Unicode form NFC, without the spaces at the ends. "Discontinue" is not a match for "Continue",
"Masse" is not a match for "Maße", and two equal texts end the program with `ambiguous`. Each wait has one deadline for the request, for all that it
reads and for the decoding, and no request begins after it. A write that waited for space in the pipe can end about a millisecond late. A
line of more than 4 MiB ends the program.

```sh
python3 Examples/PhysicalLoop/physical_loop.py <device UUID> <bundle ID> "Continue" --rounds 10 \
    --server /path/to/gesturectl --owner my-loop mcp
```
