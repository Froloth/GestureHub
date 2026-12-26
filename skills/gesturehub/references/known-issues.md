# When a simulator behaves strangely

Seen with Xcode 27.2 on macOS 27. Others may use the booted simulators: check `device sessions` first, and shut down only what
you started.

| What you see | What to do |
| --- | --- |
| Several simulators go off together. The crash report (`~/Library/Logs/DiagnosticReports`) names `XPC_EXIT_REASON_SIGTERM_TIMEOUT` | The cause is outside GestureHub; another session may have started or stopped simulators. Compare `device list` before and after, tell the person, and start again only what you need |
| The home screen crashes again and again after a start; a launch fails with `FBSOpenApplicationServiceErrorDomain 5` | The device came up without a display, because two started at the same time. Shut it down and start it alone. `device displays` shows which screens it has |
| Starting several devices fails with `NSPOSIXErrorDomain 22` | Start one after another. `device acquire` waits until the device is ready, `xcrun simctl boot` does not |
| The first text after a change of the keyboard language is lost | The cause is not known. Read the field, and send the text again only when it is missing |
| `inspect describe` still shows the old screen | The tree can be some seconds late. Use `inspect wait` for an element that only the new screen has |
| Another tool hangs on a device | It may be paused: `device frozen`, then `device thaw` for your own |
| A hinge or a rotation seems to have no effect | Read the angle with `input control`, or look at the picture. An app can refuse an orientation |

Still wrong: tell the person what you saw, with the exact message. Do not start all simulators again.
