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
When `GESTUREHUB_STATE_DIR` is set, nothing runs in your process: without an app for that folder every tool answers `unavailable`.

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
| `cancelled` | The call was cancelled. No input went out to a real device. | |
| `failed` | Another error. | Tell the person |

More codes of real devices:

| Code | Meaning | What a program can do |
| --- | --- | --- |
| `not_approved` | `approved_only` was set, and nobody has approved the device or somebody revoked it. Nothing was selected or saved. | Let the person choose the device in an agent |
| `no_such_device`, `unreachable`, `connection_refused` | The device cannot be used now. | Tell the person |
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

A call can end before its cancellation arrives. An input to a real device then keeps its answer, because it went out.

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
| `list` | | `approvals_shared`; `devices`: `identifier`, `name`, `platform`, `approved`, and when there is one, `connection_problem`, `selected_by` and `in_use` |
| `allow` | `device`, `approved_only` | `allowed`, `approval_saved`, and when the approval could not be saved, `warning` |
| `xctest_start` | `bundle_id`, `reuse_only` | `state`, `reused`, `session`, `transport` |
| `xctest_status` | | `state`: `starting` or `ready` |
| `xctest_ocr` | `languages` | `items`: `text`, `confidence`, `x`, `y`, `width`, `height`, `center_x`, `center_y`; `image_width`, `image_height` |
| `xctest_describe` | `structured: true` | `elements`: `type`, `identifier`, `label`, `value`, `enabled`, `depth`; `truncated` |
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

### Approval

A person chooses a real device once, in an agent. `list` then has `approved: true` for it, until somebody calls `release`
with `revoke: true`. `allow` asks nobody.

A program MUST call `allow` with `approved_only: true`. It then selects the device only while the approval exists, and gives
`not_approved` otherwise. The check and the selection are one step. A program that reads `approved` in `list` and then calls
`allow` without `approved_only` can undo a revoke that came between the two. Only a program whose user has just chosen the
device MAY call `allow` without `approved_only`. That call approves the device for every program of the account.

`approval_saved: false` means that the approval ends with the process that keeps it. When GestureHub.app could not write it,
`warning` says why.

Every program of your macOS account can run `gesturectl`. GestureHub does not tell them apart: `--owner` is a name for
people, not a proof. Unlocking, UI Automation prompts and permission to send, buy or delete stay with the person.

### Shared or not

Approvals, runners, `selected_by` and `in_use` are in GestureHub.app. When `gesturectl` runs without the app, it has its own.
Then `list` has `approvals_shared: false`. Every device is `approved: false` at first, there is no runner, and a revoke does not
change the approvals of the app. A program that needs the ones of the app MUST check `approvals_shared` before it reads
`approved`, and `release` with `revoke: true` says it again for the revoke.

### Handing over between an agent and a program

1. The agent starts the runner with `xctest_start`, and calls `release` when it has finished. The runner stays alive.
2. The program calls `allow` with `approved_only: true`, and `xctest_start` with `reuse_only: true`. It gets `reused: true` and
   no prompt appears on the device. When there is no runner it gets `no_runner`, and the approvals stay as they were.
3. The program calls `release`. It MUST NOT call `xctest_stop`, because that ends the runner for everybody.
4. The agent calls `allow` and `xctest_start` again.

Calls that write to one device take turns. Nothing is reserved between two calls. `selected_by` in `list` names the other
connections that have selected the device, and `in_use` has the one that is writing now (`by`, `action`) and the number that
wait (`waiting`).

### Examples

`Examples/PhysicalLoop` has the same small program in Python and in Swift: read the text of an app, tap a text when it is
there, repeat. They need no package. The Python that comes with the developer tools of Xcode is enough. The tests run both of
them (`PhysicalContractTests`). They tap a text only when exactly one text on the screen is equal to the wanted one, except for
case. "Discontinue" is not a match for "Continue", and two equal texts end the program with `ambiguous`.

```sh
python3 Examples/PhysicalLoop/physical_loop.py <device UUID> <bundle ID> "Continue" --rounds 10 \
    --server /path/to/gesturectl --owner my-loop mcp
```
