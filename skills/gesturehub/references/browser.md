# Web pages in a desktop browser

Every call names an `engine`. Actions, parameters and limits: `help {"tool":"browser"}`, `help {"tool":"browser","action":"fill"}`.
A page in a simulator or on a device: [webinspector-and-sensors](webinspector-and-sensors.md).

## Choose the engine

| Task | `engine` | What it cannot do |
| --- | --- | --- |
| Anything that needs no login of the person | `chromium`: no window, a profile of its own for each `session` | It has none of the person's logins. A site can detect automation |
| The person's signed-in Chrome | `extension`: through the extension in that Chrome | Console, downloads, uploads. Chrome shows a debugging bar meanwhile |
| Safari or another browser of the person; Chrome without the extension | `apple_events`: real pointer and keys in the front window | Input in the background, `response_body`, frames; `network` has only performance entries, without IDs, headers or bodies; `js` in Safari. The only one with F1 to F12 |
| A visible Chrome to watch, without logins | `devtools`: a separate Chrome | The person's logins, console, downloads, uploads |
| How a page behaves in WebKit | `webkit`: a web view of GestureHub | Network, Promises in `js`. Without `"presentation":"visible"` also `click`, `fill` and `key` |

Start with `chromium`. Take the person's browser only when the task needs their login or the page they have open, because each
step there is theirs too: the first use asks for approval, as for a Mac app ([setup](setup.md)). Never move a login from one engine
to another.

## The loop

1. **Open** with a name for your task:
   `browser {"action":"open","engine":"chromium","session":"task-1","url":"https://example.com"}`. `default` is shared by
   everyone. In the person's browser use `tabs` first: `*` marks the tab that you work on, and `select_tab` with that ID as
   `tab` changes it. `webkit` needs `open` before `tabs`.
2. **Read:** `browser {"action":"page","engine":"chromium","session":"task-1"}`. The numbers follow the order of the document.
   Elements outside the view are marked. At most 500 are listed, and those in view come first when there are more.
3. **Act** with the number and the `ref` of that answer: `click`, `fill`, `key`. For a list use `option` with the value or the
   label, not `text`. `"read":true` gives what changed.
4. **Wait** for the result with `wait` and a `selector`, then read. A `click` says what was sent, not that the page accepted it.
5. **End:** `browser {"action":"quit","engine":"chromium","session":"task-1"}`. Leave the person's browser and tabs open.

`stale_ref` means that the page or the control changed: read again. Input into a tab that is not shown is refused, and no
engine clicks by script instead: show the tab with `select_tab`.

## When `command` is the right way

Take a named action when there is one. `command` belongs to `chromium` and has what they lack:

- waiting until something is **gone**, longer than 30 seconds, or for a download: `wait`
- frames of other sites and shadow roots, as the accessibility tree: `snapshot`
- variables of the page itself: `eval` with `main_world`; `js` and plain `eval` run apart from them
- phone size, console, dialogs, uploads, downloads, PDF, blocked or replaced requests, traces

`browser {"action":"command","engine":"chromium","session":"task-1","command":"wait","options":{"target":"css=#spinner","state":"hidden"}}`

`help {"tool":"browser","action":"command"}` lists the commands. Look up the one that you need before the call:
`help {"tool":"browser","action":"command wait"}`.

**Two kinds of numbers.** `page` gives `element` and `ref` for `click` and `fill`. `snapshot` gives refs of the form `@eN` for `command`.
Never mix them.

A few things exist only in the shell, for example the values of cookies: `browserctl cookie list --show-values --session shop`. They
are secrets: read them only when the task needs them, and do not repeat them. All commands: [commands](../catalog/commands.md).

## Network and console

An engine keeps requests only **since it attached to the tab**, at most 500. `extension` attaches with the first call that needs
the page, not with `tabs`, `open` or `reload`. It checks once a minute, and leaves a tab that was idle for five minutes; after
that the record starts empty. So for a page that is already loaded: `network`, `reload`, `network` with a `filter`, then
`response_body` with the `request_id`. A reload can lose what the person typed: ask first.

The console exists only in `chromium`: `console capture` on, `reload`, then `console`. Nothing reads it in the person's browser.

## Control, sign-in and human checks

Passwords, codes, payment and "are you human" pages belong to the person. Do not try another engine to get around them.

- `chromium` answers `human_required`, or you call `request-human` with a `reason`. That only posts a request: control moves
  when the person takes over. Tell the person which `session` waits. They take it with `browserctl portal --session shop` or
  `browserctl tui --session shop`, and hand it back there. `tui` on an open session only watches until `t`, or with `--takeover`
  or `--headed`. When somebody has control, `portal` needs `--owner` with the name of that holder.
- **While the person has control, your writes are refused.** Do not repeat them and do not take control back. In
  `chromium` wait with `command` `wait` and `"for":"human-done"`. In `webkit` nothing waits: the person gives the session back with
  Return Control in the browser window of GestureHub, or in the terminal that took it. Ask them to tell you, or look with `control`.
- After that, read the page again: all numbers and refs are old, and the person may have finished your step already.
- In their own browser the person does the step in the window. Continue when they say so.

## Dialogs, downloads, uploads

- A dialog stops the page. In `chromium` the click that opened it **was sent**: do not repeat it. Answer with `dialog accept` or
  `dialog dismiss`; ask first when it confirms something. `webkit` closes dialogs itself and tells you. With the other engines ask
  the person to close it.
- Downloads and uploads work only with `command`. In every other engine the person does them.

## What is lost

- A `chromium` or `webkit` session closes after a rest (30 minutes, unless the person changed that) and at `quit`. Logins stay in its
  profile, open pages and typed text do not. With `"profile":"private"` nothing stays, nor in a session
  that a `browserctl` command opened in the shell.
- `quit` first when you need another `profile` or `presentation`.
- The Chrome of `devtools` keeps its own profile in `~/Library/Application Support/BrowserHub/devtools-profile`.

## When it does not work

| What you see | What to do |
| --- | --- |
| The person pressed Cancel in the debugging bar | That tab is closed to you. Do not try it again. Ask |
| `extension` is not connected, or several profiles are | Send the ID from the error as `extension_profile`, or ask the person to open Chrome |
| JavaScript from Apple Events is off | Tabs and navigation still work; in Safari `back` and `forward` do not. Ask the person to allow it |
| `apple_events` refuses a covered window | Ask before you bring it to the front |
| Another session has the browser | Calls wait in a queue. Use your own `session`; do not `quit` one that is not yours |
