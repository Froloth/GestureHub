# Physical iPhone, iPad and Apple Watch

Uses CoreDevice (`devicectl` plus the remote HID service) from the installed Xcode. No Device Hub window, no Mac TCC
permissions. Pair and trust the device first; Watch needs its paired iPhone nearby.

## Allow one device

1. `physical` `list`: identifier (UUID), name, platform, OS, transport (USB or network) and any connection problem.
2. Ask the user which device to use, then `physical` `{action: "allow", device: "<UUID>"}`. Names are refused; only
   one device is allowed per session. Later calls may omit `device`.
3. `physical` `release` when done (also stops its XCTest session).

## Raw input

| action | Arguments | Notes |
| --- | --- | --- |
| `screenshot` | `max_size` (default 1024 px long side) | Allowed even when locked |
| `tap` | `x`, `y` in **portrait points** (not 0-1) | iPhone, Watch |
| `swipe` | `x`, `y` → `x2`, `y2`, `seconds` (0.02-10) | iPhone, Watch |
| `button` | `button`: home, lock, side, volumeUp, volumeDown | iPhone only |
| `type` | `text` up to 200 US-keyboard characters | iPhone only; other text is refused |

Replies say whether the device connection drained (`acknowledged`). That is delivery, not proof: confirm with a
screenshot or `xctest_describe`.

Refused on purpose: any input while the passcode is required, landscape orientation, all raw input on iPad (use the
XCTest runner below), keyboard and buttons on Apple Watch. Face-up or face-down devices use their last upright orientation.

## XCTest runner (element-level automation)

Build the runner once with `PhysicalRunner/prepare.py --platform iOS|watchOS --team <TEAM_ID> --bundle-prefix
<PREFIX> --output <DIR>` (the user supplies team and prefix; never commit them).

| action | Arguments |
| --- | --- |
| `xctest_start` | `bundle_id` of the app under test (approval, Settings and installer apps are refused) |
| `xctest_status` / `xctest_ping` | Poll until `ready`; network devices and Watch take longer (file transport) |
| `xctest_activate` | Bring the target app forward |
| `xctest_describe` | Element tree, up to 200 nodes, depth 32 |
| `xctest_wait` | `identifier` or `label` (exact), `seconds` 0-10 |
| `xctest_tap` | `identifier` or `label` |
| `xctest_type` | `identifier` or `label`, `text` (1-200 characters) |
| `xctest_stop` | Ends the runner and deletes its temporary files |

Traffic is AES-256-GCM encrypted per session (USB loopback on wired iPhone/iPad, app-container files otherwise).

## Rules

- Act only on the device the user named; ask before input that changes data, sends messages or pays.
- Keep the device unlocked and upright during input; if a call is refused, tell the user why instead of retrying.
