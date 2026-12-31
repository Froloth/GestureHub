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
| `cancelled` | The call was cancelled. | |
| `failed` | Another error. | Tell the person |

More codes of real devices:

| Code | Meaning | What a program can do |
| --- | --- | --- |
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

A wrong method, a cancelled call or a lost app gives a JSON-RPC `error` instead of a result. When the lost call was an input,
a program MUST treat it as `unconfirmed`. GestureHub does not repeat a call.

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
| `list` | | `devices`: `identifier`, `name`, `platform`, `approved`, and when there is one, `connection_problem`, `selected_by` and `in_use` |
| `allow` | `device` | `allowed` |
| `xctest_start` | `bundle_id`, `reuse_only` | `state`, `reused`, `session`, `transport` |
| `xctest_status` | | `state`: `starting` or `ready` |
| `xctest_ocr` | `languages` | `items`: `text`, `confidence`, `x`, `y`, `width`, `height`, `center_x`, `center_y`; `image_width`, `image_height` |
| `xctest_describe` | `structured: true` | `elements`: `type`, `identifier`, `label`, `value`, `enabled`, `depth`; `truncated` |
| `xctest_wait` | `identifier` or `label`, `seconds` | `found` |
| `xctest_tap`, `xctest_swipe`, `xctest_type`, `xctest_activate` | see `help` | `acknowledged`, `message` |
| `ocr` | `languages` | as `xctest_ocr` |
| `screenshot` | `max_size` | none; the picture is in `content` |
| `release` | `device`, `revoke` | `released`, and with `revoke`, `revoked` |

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
with `revoke: true`. `allow` asks nobody. Therefore a program MUST check `approved` first, and MUST NOT call `allow` for a
device that has `approved: false` unless its user has just chosen that device.

Every program of your macOS account can run `gesturectl`. GestureHub does not tell them apart: `--owner` is a name for
people, not a proof. Unlocking, UI Automation prompts and permission to send, buy or delete stay with the person.

### Handing over between an agent and a program

1. The agent starts the runner with `xctest_start`, and calls `release` when it has finished. The runner stays alive.
2. The program calls `allow`, and `xctest_start` with `reuse_only: true`. It gets `reused: true` and no prompt appears on
   the device. When there is no runner it gets `no_runner`.
3. The program calls `release`. It MUST NOT call `xctest_stop`, because that ends the runner for everybody.
4. The agent calls `allow` and `xctest_start` again.

Calls that write to one device take turns. Nothing is reserved between two calls. `selected_by` in `list` names the other
connections that have selected the device, and `in_use` has the one that is writing now (`by`, `action`) and the number that
wait (`waiting`).

### Examples

`Examples/PhysicalLoop` has the same small program in Python and in Swift: read the text of an app, tap a word when it is
there, repeat. They need no package. The Python that comes with the developer tools of Xcode is enough. The tests run both of
them (`PhysicalContractTests`).

```sh
python3 Examples/PhysicalLoop/physical_loop.py <device UUID> <bundle ID> "Continue" --rounds 10 \
    --server /path/to/gesturectl --owner my-loop mcp
```
