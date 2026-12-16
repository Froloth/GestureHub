# Gestures, input and the AX tree

All calls need `token` from `device` `acquire`. Coordinates `x`, `y` are 0-1 fractions of the current screen, origin
top-left. Add `describe: true` to any `gesture` or `input` call to get the AX change it caused (0.25 s after the action).

## `gesture`

| action | Arguments | Notes |
| --- | --- | --- |
| `tap` | `x`, `y`, `fingers`, `taps`, `seconds` | Or `target` instead of coordinates (below) |
| `long_press` | `x`, `y`, `seconds` (default 1) | |
| `drag` | `x`, `y` → `x2`, `y2`, `fingers`, `seconds` | |
| `swipe` | `direction` (up/down/left/right), optional `x`, `y`, `distance` 0-1 | |
| `pinch` | `x`, `y`, `from`, `to` | Finger distance from center, 0-1. `from < to` zooms in |
| `rotate` | `x`, `y`, `degrees` | Two or more fingers |
| `edge_swipe` | `edge` (top/bottom/left/right) | Home, Notification Center, back |
| `touch` | `phase` (began/moved/ended), `points` `[{x,y}]` | Build custom multi-finger paths |

Vision Pro (all need `token`; `x`, `y` are required, 0-1 fractions of the view):

| action | Arguments |
| --- | --- |
| `vision_tap` | `x`, `y` required; `seconds` (default 0.1 hold) |
| `vision_hover` | `x`, `y` required (gaze only, no pinch) |
| `vision_drag` | `x`, `y` → `x2`, `y2` required; `scroll: true` to scroll lists; `seconds` (default 0.5) |
| `vision_zoom` | `x`, `y`, `scale` required (zoom center and factor); optional `degrees` (rotation), `seconds` (default 0.6) |
| `vision_camera` | `op` (default `show`): `reset`; `set` with `x,y,z` m + `degrees` yaw + `pitch`; `move` `x` right `y` up `z` forward; `turn` `degrees`/`pitch`; `orbit` with `distance` (default 1.5) |

A missing `x`, `y` or `scale` fails with `<name> is required`. Gaze must dwell ~0.3 s before a pinch counts.

## `input`

| action | Arguments |
| --- | --- |
| `button` | `button` (home, lock, side, siri, volumeUp, volumeDown, applePay), `hold` |
| `control` | `control`: `hinge` (`value` 0 closed…1 open, or `posture`; no value reads the live angle), `crown` (`value` = steps, negative = down), `crown_press`, `side_button`, `action_button`, `camera_control`, `remote` (`remote`: up, down, left, right, select, back, playPause, home) |
| `type` | `text`, `mode` (`auto`: keys for ASCII, paste for others; `keys`: type Hangul as keys for IME tests) |
| `keyboard_status`, `hardware_keyboard` (`connected`), `toggle_keyboard`, `input_language` (`language`), `add_keyboard` (`keyboard`) | |
| `orientation` | `orientation` (portrait, landscapeLeft, landscapeRight, portraitUpsideDown); foldables rotate through the vendor control |
| `shake` | |

## Reading the screen: `inspect`

- `describe`: AX tree of the front app. The first call returns everything; later calls from the same session return
  only changed lines (`~` changed, `+` added, `-` removed) or `No AX change`. `full: true` forces the whole tree.
- Values of protected or secure text fields are never shown.
- `wait`: `target` + `seconds` (default 10). Returns the element when it is visible.
- `ax_action`: `target` + `ax` (press, increment, decrement, escape). Acts without touching; the element must
  advertise the action.
- `screenshot`: 1x JPEG at point size. `format: "png"` for lossless, `max_size` for another long side in pixels,
  `guides: true` draws numbered boxes around visible AX elements, `grid_step` adds a point grid.

`target` fields: `label`, `identifier`, `value`, `role`, `text` (matches label, identifier or value), `index` (from
`describe`), `exact` (default substring, case-insensitive). The first visible match wins.

## Patterns

- Tap a button by name: `gesture` `{action: "tap", target: {label: "Continue"}, describe: true}`.
- Wait for navigation: `inspect` `{action: "wait", target: {identifier: "home.title"}, seconds: 5}`.
- Frames are in portrait guest points; in landscape prefer `target` over coordinates.
- When a Metal, game or Canvas screen exposes no AX elements, use fast Apple Silicon Vision OCR (`0.26 s`): `gesturectl ocr [--json]` or `gesturectl ocr tap "Continue" [--exact]`.
- Audit Apple HIG accessibility quality (44x44 pt hit targets, missing/duplicate labels, clipped frames, 0-100 score): `gesturectl ax audit [--json]`.
- Simulate biometrics, iPad/visionOS pointer or Watch gestures from CLI: `gesturectl biometric match --kind face`, `gesturectl pointer click --nx 0.5 --ny 0.5`, `gesturectl watch-gesture doubletap`.
