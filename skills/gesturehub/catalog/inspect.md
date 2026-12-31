# inspect

Reads a leased simulator: screen, accessibility tree, text, logs, processes, CPU; waits; compares pictures.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## inspect screenshot: Take a picture of the screen
Needs lease: the token of device acquire
Changes: a picture of both screens moves the hinge, and the device can stay open
The result proves: what the screen showed at that moment
Leaves out: a mask of the rounded corners, TIFF, BMP and GIF. Outside GestureHub, xcrun simctl io <udid> screenshot has them. Content below the screen needs a scroll and another picture
With dual the result has hinge_degrees and its source: motion is a reading, last_command the last position that was sent
  token: text; from device acquire; required
  format: one of jpeg, png; default jpeg; not with dual = true
  max_size: whole number 64 to 8192; pixels; Longer side, at most. Without it the size in points; not with dual = true
  quality: number 0.05 to 1; Of a JPEG; default 0.72; needs format = jpeg; not with dual = true
  guides: true or false; Draws numbered boxes around the elements of inspect describe; default false; when true, not with dual = true
  grid_step: number at least 4; points; Draws a grid with this distance; More than 200 lines on one axis: an error; needs guides = true
  dual: true or false; Both screens of a foldable: moves the hinge to 0 and then to 180 degrees; default false; when true, needs path
  path: text; Two files are written beside it, <name>-folded and <name>-unfolded with its extension. Both are PNG, so use .png; replaces existing files; needs dual = true
  settle_seconds: number 0.2 to 3600; seconds; Wait after each fold; default 1.2; needs dual = true; old spelling seconds
Example: inspect {"action":"screenshot","token":"T"}
Example: inspect {"action":"screenshot","token":"T","guides":true,"grid_step":50}
Example: inspect {"action":"screenshot","token":"T","dual":true,"path":"/tmp/fold.png"}
Command: gesturectl screenshot [--dual] [--settle <value>] <file>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: screenshot (gesturectl mcp --legacy-tools)

## inspect describe: Read the elements on the screen as text: labels, roles, values, positions
Needs lease: the token of device acquire
The result proves: what the front app reports; values of protected text fields are never shown
Limits: elements: 600; depth: 40
  token: text; from device acquire; required
  full: true or false; The whole tree. Without it you get what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false; old spelling tree
  ocr: true or false; Adds the text that is read from the picture, with its middle point; default false
Example: inspect {"action":"describe","token":"T"}
Example: inspect {"action":"describe","token":"T","full":true}
Command: gesturectl ax describe [--full] [--ocr]
Command: gesturectl ax [--full] [--ocr]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect wait: Wait until an element appears on the screen
Needs lease: the token of device acquire
The result proves: the element was visible at the end of the call
  token: text; from device acquire; required
  target: object; An element of the accessibility tree. All fields that are given must match, and a match wholly on the screen is taken before one partly visible; required
    label: text
    identifier: text
    value: text
    role: text; With or without AX, such as Button
    text: text; In label, identifier or value
    index: whole number 0 to 100000; The number in the tree of elements, which has at most 600
    exact: true or false; Whole text instead of a part. Case never counts; default false
    At least one of: label, identifier, value, role, text, index
  seconds: number 0 to 60; seconds; Longest time; default 10; old spelling timeout
Error timeout: no visible element matched in time. Read inspect describe with full true and compare the labels
Example: inspect {"action":"wait","token":"T","target":{"label":"Done"},"seconds":20}
Command: gesturectl ax wait (--label <value> | --identifier <value> | --value <value> | --role <value> | --text <value> | --index <value>)... [--exact] [--timeout <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect ax_action: Do an accessibility action on an element without a touch
Not to be confused with gesture tap, which touches the screen: a point, or the middle of an element that is visible
Needs lease: the token of device acquire
The result proves: the element accepted the action
  token: text; from device acquire; required
  target: object; An element of the accessibility tree, also outside the screen. All fields that are given must match, and an enabled one that offers the action is taken first; required
    label: text
    identifier: text
    value: text
    role: text; With or without AX, such as Button
    text: text; In label, identifier or value
    index: whole number 0 to 100000; The number in the tree of elements, which has at most 600
    exact: true or false; Whole text instead of a part. Case never counts; default false
    At least one of: label, identifier, value, role, text, index
  ax: one of press, increment, decrement, escape; The element must offer it; default press
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: inspect {"action":"ax_action","token":"T","target":{"label":"Volume"},"ax":"increment"}
Command: gesturectl ax action (--label <value> | --identifier <value> | --value <value> | --role <value> | --text <value> | --index <value>)... [--exact] [<action>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect logs: Collect the log or the console output of an app
Needs lease: the token of device acquire
The result proves: what the app wrote during the call, not before it
Leaves out: lines from before the call, other processes and a predicate of your own. Outside GestureHub, xcrun simctl spawn <udid> log show --last 5m reads older lines
Limits: lines, the first ones; later ones are left out: 200
  token: text; from device acquire; required
  bundle_id: text; Bundle identifier of the app; required
  seconds: number 0.5 to 15; seconds; Time to collect. The call lasts this long, or with console until the app ends; default 3
  filter: text; Only lines with this text
  debug: true or false; Adds the debug level; default false; not with console = true
  console: true or false; Starts the app again, reads its stdout and stderr, and ends the app with the call; default false
Example: inspect {"action":"logs","token":"T","bundle_id":"com.example.app","seconds":5}
Example: inspect {"action":"logs","token":"T","bundle_id":"com.example.app","console":true}
Command: gesturectl logs <bundle-id> [--seconds <value>] [--filter <value>] [--debug]
Command: gesturectl console <bundle-id> [--seconds <value>] [--filter <value>]: Read the stdout and stderr of an app. It ends the app, starts it again, and ends it when the command stops
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect ocr: Read the text in the picture of the screen, also from games and canvases
Needs lease: the token of device acquire
The result proves: text that was found in Korean, English and Japanese, with its confidence. x and y are the top left corner of the text
Not checked: that all visible text was found
center_x and center_y are the middle of the text, where a tap goes
  token: text; from device acquire; required
  languages: list of text, at least 1 items; Languages to read, such as de or zh-Hans, in order of preference. A wrong one lists all. Without it Korean, English and Japanese
Example: inspect {"action":"ocr","token":"T"}
Command: gesturectl ocr
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect audit: Check the accessibility of the screen: touch size, missing and repeated labels, cut frames
Needs lease: the token of device acquire
The result proves: problems of the visible, enabled controls that the front app reports: a side below 44 pt is a warning, below 28 pt an error; so is a control without a label and a value
Not checked: color contrast
Leaves out: color contrast and VoiceOver itself. XCTest has performAccessibilityAudit
  token: text; from device acquire; required
Example: inspect {"action":"audit","token":"T"}
Command: gesturectl ax audit
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect ps: List the processes inside the simulator
Needs lease: the token of device acquire
  token: text; from device acquire; required
  sort: one of cpu, rss, pid, name; rss is memory; default cpu
  filter: text; In the name, the command or the PID
Example: inspect {"action":"ps","token":"T","sort":"rss"}
Command: gesturectl ps [--sort <value>] [--filter <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect profile: Sample the call stacks of all threads of a process, also of threads that wait
Needs lease: the token of device acquire
Leaves out: memory, leaks, frame rate, energy and the other templates of Instruments. It uses sample, not xctrace. Outside GestureHub, xcrun xctrace record --template Leaks --device <udid> --attach <pid> finds leaks
  token: text; from device acquire; required
  process: text; Bundle identifier, name or PID. Without an exact match another process with a similar name can be taken: look at the name in the result; default SpringBoard; old spelling bundle_id, filter
  seconds: whole number 1 to 60; seconds; default 3
  format: one of text, speedscope, gecko; speedscope opens on speedscope.app; default speedscope
  path: text; Where the trace is written; replaces an existing file; Without it the hot functions are in the result. With format text the file has only these too
Example: inspect {"action":"profile","token":"T","process":"com.example.app","path":"/tmp/app.json"}
Command: gesturectl profile [<process>] [--secs <value>] [--format <value>] [--out <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect benchmark: Measure how fast GestureHub reads this simulator, not how fast an app is
Needs lease: the token of device acquire
  token: text; from device acquire; required
  samples: whole number 1 to 20; default 3; old spelling max_size
Example: inspect {"action":"benchmark","token":"T","samples":5}
Command: gesturectl benchmark [--samples <value>] [--freeze-test]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect compare: Compare the screen with a saved picture
Needs lease: the token of device acquire
The result proves: the part of the pixels that differ
No picture of the differences on MCP
Limits: ignored at the top, for the status bar: 6 % of the height; width of the compared picture: 360 px; difference of a color value that counts: 24
  token: text; from device acquire; required
  baseline_path: text; The saved picture, a PNG; required; old spelling path
  tolerance: number 0 to 1; 0 to 1; Part of the pixels that may differ; default 0.01
  record_baseline: true or false; Saves the screen as the baseline when the file does not exist, and passes. An existing one stays; default false; old spelling full
Error no_baseline: the file does not exist. Give record_baseline true once
Example: inspect {"action":"compare","token":"T","baseline_path":"/tmp/home.png","record_baseline":true}
Command: gesturectl compare --baseline <value> [--tolerance <value>] [--record-missing] [--threshold <value>] [--diff <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## inspect wait_gone (does not exist): Wait until an element is gone, disappears or is no longer visible
Reason: inspect wait ends when an element appears; no simulator action waits for the opposite, and neither does physical xctest_wait on a real device. In a chromium page browserctl wait can
Nearest: inspect {"action":"wait","token":"T","target":{"label":"what comes next"}}

## inspect long_picture (does not exist): Take one long picture of a whole scrolling screen
Reason: inspect screenshot shows what the screen shows. Take one picture, scroll with gesture swipe and take the next. Neither the simulator tools nor physical nor the Mac tools join pictures. chromium can: browserctl screenshot --full
Nearest: inspect {"action":"screenshot","token":"T"}

## inspect crash_reports (does not exist): Read the crash report or the crash log of an app
Reason: no action reads one. The reports of simulator apps and of Mac apps are files on this Mac in ~/Library/Logs/DiagnosticReports. For the reason in the log start the app with inspect logs and console true. gesturectl monkey tells that an app ended, crash or not, and gives the path of a new report if it finds one. A person can open that one after a monkey test in the window of GestureHub. For a real device see physical device_logs
Nearest: inspect {"action":"logs","token":"T","bundle_id":"com.example.app","console":true}

## inspect instruments (does not exist): Find memory leaks, or measure frame rate, launch time, energy or memory of an app
Reason: inspect profile samples call stacks, and inspect ps shows the memory and CPU load of each process at one moment. Leaks, frame rate, launch time and energy are not measured. Outside GestureHub, xcrun xctrace record with --template, --device and --attach uses the templates of Instruments
Nearest: inspect {"action":"ps","token":"T","sort":"rss"}

## inspect view_hierarchy (does not exist): Read the view hierarchy, view controllers, constraints or properties of an app
Reason: inspect describe reads the accessibility tree: labels, roles, values and frames of elements. Views without accessibility, classes, fonts and colors are not in it. For an app with a debug signature on an iPhone or iPad simulator a person sees them with 3D 뷰 검사 in GestureHub, or with Debug View Hierarchy in Xcode
Nearest: inspect {"action":"describe","token":"T","full":true}

## inspect app_audio (does not exist): Hear, record or check the sound of an app
Reason: no action of any area records or reads sound, and gesturectl record has none. input button changes the volume of the simulator
Nearest: input {"action":"button","token":"T","button":"volumeUp"}
