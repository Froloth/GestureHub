# Known issues (Xcode 27.2, macOS 27)

Other agents may use booted simulators. Before you shut down, reboot or change the state of a device, check
`device` `lease_status` (or `gesturectl lease list`) and ask the user; shut down only what you booted. Check the
table before you repeat a failing command.

| Symptom | Action |
| --- | --- |
| Several simulators shut down together. A crash report names `XPC_EXIT_REASON_SIGTERM_TIMEOUT` and `coalitionName` `SimDevice.<UDID>` (`ls -t ~/Library/Logs/DiagnosticReports`) | The cause is outside GestureHub. Another session may have booted or shut down simulators. Run `xcrun simctl list devices booted` before and after, tell the user, then reboot what you need. |
| SpringBoard crash loop after boot (`EXC_BREAKPOINT`, `BKSDisplayServicesStart` or `FBSDisplayMonitor _initWithDisplays`). Launch fails with `FBSOpenApplicationServiceErrorDomain 5`. `xcrun devicectl device info displays --device <UDID>` prints `No displays found` | A simulator booted at the same time as another one can come up without a display. Shut it down and boot **one** device alone. Seen on iPad Pro 13 M5 and repeated on iPhone Duo 27.2. `device` `displays` (token) lists the screens a booted device really has. |
| Chained `simctl boot` fails with `NSPOSIXErrorDomain 22 Invalid argument` | Boot one device at a time and run `xcrun simctl bootstatus <UDID>` between boots. Prefer `device` `acquire` with `boot: true`; it respects the host boot budget. |
| The first `input` `type` after a keyboard language change (`input_language`, `add_keyboard`) is dropped | Cause unknown. Send the text again, then confirm it with `inspect` `describe` (field values of secure fields are never shown). |
| `inspect` `describe` shows the old screen after a screen change inside the same app | The tree can lag a few seconds. `inspect` `wait` for an element that only the new screen has before you tap. |

## Pose confirmation (hinge and rotation)

Raw HID and AX input is not read back. A reply that says the input was sent proves delivery, not the result. Treat a
hinge posture or an orientation change as confirmed only when you observe it:

- Hinge: `input` `control` `hinge` with no `value` reads the live angle; compare it with the one you asked for.
- Orientation: take a screenshot or `describe` and check that the frame size and layout match.
- If neither readback is available, report the pose as unverified instead of continuing as if it were set.
