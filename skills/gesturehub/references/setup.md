# Tools, permissions, approvals and modes

## Which tools you see

- `gesturectl mcp` gives all 13 tools through the GestureHub app and starts it when needed. With `--no-app` the simulator tools and
  `physical` run in the process itself, and the tools for Mac apps and browsers are missing.
- Old clients keep their lists: `gesturectl mcp --areas simulator`, `gesturectl mcp --legacy-tools`, and the program `mac-cu`, which
  lies beside `gesturectl` in the app. `help` works on each of them.
- An agent reads the list when it starts. After an installation or an update it needs a new session.
- Bundled `gesturectl physical xctest_start` connects to GestureHub.app and starts it if needed to share its
  runner with MCP. It also [approves](physical-devices.md#command-line) a device that nobody has approved yet.
  With `--no-app`, it runs a private runner that stops when the command exits.
- Other real-device commands and commands about runtimes, models and web pages do not start the app.
  They also accept `--no-app`.

## Permissions of macOS

Only the Mac tools and `browser` with the engine `apple_events` need them, and GestureHub asks at the first use. The person gives them to **GestureHub** in System Settings,
Privacy & Security, not to the terminal or the agent.

| Missing | What you see | What to do |
| --- | --- | --- |
| Accessibility | `accessibility_required` | Ask the person to turn GestureHub on, then try once more |
| Screen Recording | A text instead of the picture | Work with the tree, or ask the person. macOS can want GestureHub to start again |
| Input Monitoring | A note in the foreground | Keys and clicks of the person do not stop you then. Tell them before you use the foreground |
| Automation of a browser | An error about Apple Events | macOS asks once for each browser. Ask the person to allow it under Automation |

Simulators, real devices, their pages and the other browser engines need none of these.

## Approval of an app

`get_app_state` and `act` ask the person before the first use of each app in a session. So does `browser` with `extension`,
`devtools` and `apple_events`, for the browser. `tutor`, `chromium` and `webkit` do not ask. The person
can allow it for always. That list is `always-allow.txt` in `~/Library/Application Support/mac-cu`, and no other copy counts. It is
the list of the person: do not write to it.

Refused, or no answer in time: stop, and tell the person. The question can be behind other windows. Ask before you try again.

## Modes

The modes are the choice of the person. Nothing checks who changes them, so do not change them unasked. `mac-cu --mode` shows
them; `mac-cu --mode input=background show=steps` changes them for all sessions.

- `input` counts only for `act`: `auto` works in the background and allows a second try in front, `background` never comes to
  the front, `foreground` always does. When `background` refuses, say so and do not change the mode.
- `browser` does not follow `input`. With the engine `apple_events` its clicks and keys bring the browser to the front in every
  mode. To stay in the background take `extension`, `devtools` or `chromium`.
- `show`: `glow` marks the app in use, `steps` also shows each action and your `goal`, `off` shows nothing. With `steps`, give a short
  `goal`.

## Several sessions

`mac-cu --status` shows who works, who waits and an active walkthrough. Calls to one app take turns, and only one session at a time has
the front. When an answer has `coordination`, someone waits for you: end your chain soon.

## When it does not work

| Problem | What to do |
| --- | --- |
| The tools are missing | The server is not registered, or the session is older than the installation. Tell the person, then start a new session |
| `mac-cu --quit-daemon` seems to help | It ends the Mac work of *all* sessions. Look at `mac-cu --status` first, and ask |
| A click or a key does nothing | [mac-apps](mac-apps.md) |
| The answer has `gesturehub` or `next_call` | The app is a simulator or a device. Send that call, and go on with its tools |
