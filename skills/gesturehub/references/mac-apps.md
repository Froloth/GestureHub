# Mac apps: read and act

`get_app_state` reads one window as numbered elements, `act` operates it. Parameters, kinds of actions and limits:
`help {"tool":"act"}`, `help {"tool":"get_app_state"}`.

**Use the window last.** When a command, a file or an API does the same, take that. Do not operate an interface with AppleScript
or System Events.

## The loop

1. **Read:** `get_app_state {"app":"TextEdit"}`. The app starts in the background when it does not run. The first use of an app
   asks the person for approval.
2. **Act by number, with a small batch:**
   `act {"app":"TextEdit","actions":[{"type":"click","element":12},{"type":"type_text","text":"Hello"}]}`. The answer has the
   lines that changed.
3. **Compare** the answer with your aim. `effect` says whether something was read back or only sent.

Use only the numbers of the latest answer for this app. They stay while the same window is in front, and start again with
another window. Two agents on one app disturb each other's numbers: give each its own app.

The work is in the background: the pointer, the keyboard and the front window of the person stay as they are, unless you ask for
the foreground.

## Choose the action

- A whole field: `set_value`. It is read back. Text at the cursor: click the field, then `type_text`.
- A command of the app: `menu` with its path. It works without a window and in the language of the app.
- A context menu: `click` with `button` set to `right`.
- An action in the brackets of the line, such as `Increment`: `perform`.
- Something that has no element: take a picture with `screenshot`, then `click_at` with the `capture_id` of that picture. When
  the window changed since, the call is refused instead of hitting the wrong place.
- A distance or a layout question: `guides` gives place and size of each element. Calculate with these numbers, not with your
  eyes.
- `wait` only rests. To wait for a result, rest for a short time and read again.

**Nothing happened?** Another way in the background first: `perform`, the element above it, `menu`, or `click_at`. When keys do
nothing, no field has the focus or there is no window: click the field, or open a window with `menu`.

**A command is off behind another app?** macOS does that with Copy, Paste, Save and others, for the shortcut and for `menu`. In
the mode `auto` the answer to a single action then has the reason `foreground_readback_required` and a `receipt` for the second
try. In a batch it has none: send that action alone. Without the foreground: `select_text` selects, `type_text` and `set_value`
write, and the tree has short texts.

**No window, only an icon in the menu bar:** the status items are elements too. Click one; its popover then keeps the focus until
it closes.

## Foreground: the second try

The modes count only for `act`; `browser` with `apple_events` comes to the front in every mode. In the mode `auto` the
foreground is only for one action that did nothing in the background, and only when repeating is harmless:

1. The single action gave a `receipt`: it gave no error, or its command is off behind another app.
2. `get_app_state` without `query` shows that nothing changed.
3. Send the same action with `foreground`, the `receipt`, what you `expected` and what you `observed`. Do not invent a
   difference to get through.

Never do this for saving, sending or paying when the result is unclear. Look for the result instead.

**Several steps in front** need a chain: begin it with `"chain":"begin"` and `foreground`, give its ID in the next calls, and end
it: `act {"app":"Notes","chain":"C","end":true}`. Others wait while you hold the front, and it ends by itself after a rest. The
person takes over with any key or click: then stop, and ask.

## Limits that cost time

Long texts are cut in the tree. The tools do not list apps, choose a window by its title, hold a modifier key during a click, or
read the clipboard. `help {"query":"clipboard mac"}` and the like say what to do instead, mostly one command in a shell.

Copying with cmd+c replaces what the clipboard had; `pbpaste` only reads it. A copy that was refused or did nothing leaves the
old content there, so make sure that the copy worked before you read it.

Simulators, iPhone Mirroring and real devices are refused here. Use the tools for simulators and `physical`.

Refusals, half-done work and sign-ins: [recovery](recovery.md). Modes and permissions: [setup](setup.md).
