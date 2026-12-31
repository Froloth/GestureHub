# Touch and read a simulator

Every call needs the `token` of `device acquire`. Parameters, units and limits: `help {"tool":"gesture"}`,
`help {"tool":"input"}`, `help {"tool":"inspect"}`.

## The loop

1. **Read.** `inspect {"action":"describe","token":"T"}` gives the elements of the front app. The next call gives only the lines
   that changed; `full` gives all of them again. You also get all of them at the first call of a connection, after a new screen
   size, when more than 40% changed, and when the changes are not shorter than the tree.
2. **Act on a name.** `gesture {"action":"tap","token":"T","target":{"label":"Continue"},"describe":true}`. With `describe` the
   answer has the change, so you save a call.
3. **Wait for what comes next**, not for a time:
   `inspect {"action":"wait","token":"T","target":{"identifier":"home.title"},"seconds":5}`. It waits until something
   appears. Nothing waits until something is gone, so wait for the element that comes after the spinner.

`describe` looks shortly after the action. After a slow change use `inspect wait` and then read again.

## Which way to touch

| Situation | Way |
| --- | --- |
| The element is in the tree and visible | `gesture tap` with `target` |
| It is in the tree, but outside the screen or covered | `inspect ax_action`; the element must offer the action |
| A stepper or slider | `inspect ax_action` with `increment` or `decrement` |
| No elements: a game, Metal, a canvas | `inspect ocr`, then tap `center_x` and `center_y`. It can miss text that you see, and it reads only Korean, English and Japanese unless you set `languages`. In a shell: `gesturectl ocr tap "Continue"` |
| Only the picture shows it: an icon without a label | `inspect screenshot` with `guides`, then a tap with `x` and `y` |
| A path that no gesture has | `gesture touch`, or a scenario file for both hands in one movement |

Two fields in one `target` must both match, and a match wholly on the screen wins over one partly visible. When two buttons have the same label, add
`role` or `identifier`, or use the `index` of the tree.

**Places** are fractions of the *portrait* screen, also after a rotation. In landscape prefer `target`; directions and edges
stay those of portrait too. A swipe `up` shows what is further down.

A drag that must pick up an item first needs `hold_before_move`. A drag that ends at a rest does not fling; use `gesture swipe`
to fling.

## Text

- Tap the field first. `input type` goes to the field with the focus and does not check that there is one.
- Text that the keyboard cannot type is pasted, and that replaces the pasteboard of the simulator.
- To test the Korean input method itself, add the keyboard with `input add_keyboard`, and type with `method` set to `keys`. The
  old input language comes back at the end when it was known; otherwise the new one stays.
- The values of protected fields are never shown. Judge a password field by what the app does next.
- One key such as Backspace or an arrow: `gesturectl hid 7 42`. `gesturectl hid --help` has the numbers.
- `input trackpad` changes only the pointer capture of Simulator and the mouse switch of AssistiveTouch.

## Buttons and special devices

- `input button` has the buttons that an iPhone or iPad has. `input control` has what only some devices have: hinge, crown,
  side button, action button, TV remote, the Watch gestures.
- **Foldable:** `input {"action":"control","token":"T","control":"hinge","angle_degrees":90}`. The same call without an angle
  reads it. Read it after a fold, and take a picture of both screens with `dual` only when you need both: that moves the hinge.
- **Apple TV** has no touch. Move the focus with the remote, and read after each press where it is.
- **Apple Vision Pro** has its own actions, with `vision` in the name. A look at a point shows the highlight, and a pinch
  selects it. To scroll a list, drag with `scroll`; without it the window moves. The pose of the head stays for the next session:
  reset it when you are done.
- **Face ID and Touch ID:** enroll first, start the prompt in the app, and then answer it with `input biometric`.
- **Rotation** is `verified` only when the display could be read. An app turns only when it supports that orientation.

## Accessibility as the subject

`inspect audit` finds small targets, missing and repeated labels and cut frames of the screen that is open. It does not
measure color contrast. Run it once for each screen, and again with large text (`app ui_content_size`).
