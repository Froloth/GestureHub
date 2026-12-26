# gesturectl

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## gesturectl ocr tap (command): Find text in the picture of the screen and tap its middle
Not in this list. Served by command: gesturectl ocr tap
  <text...>: text; required; every word that is no option, also one after a flag
  --exact: flag, no value; the whole line must be the text, not a part of it
Example: gesturectl ocr tap Continue --exact
Command: gesturectl ocr tap <text...> [--exact]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl hid (command): Press a key or button by its HID page and usage
Not in this list. Served by command: gesturectl hid
Not to be confused with gesturectl type, which types a text into the focused field
Limits: start of the helper and the press together: 10 s
  <page>: whole number 0 to 65535; 7 is the keyboard page, 12 the consumer page; required
  <usage>: whole number 0 to 65535; On page 7: Return 40, Escape 41, Backspace 42, Tab 43, Right 79, Left 80, Down 81, Up 82; required
  --hold <value>: number 0 to 3600; seconds; Time it stays down; default 0.1
Example: gesturectl hid 12 233 --hold 0.1
Command: gesturectl hid <page> <usage> [--hold <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl keyboard next (command): Switch to the next input language of the device
Not in this list. Served by command: gesturectl keyboard next
Example: gesturectl keyboard next
Command: gesturectl keyboard next
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl keyboard caps (command): Press Caps Lock, which switches between Latin and the other language in a focused field if the setting for it is on
Not in this list. Served by command: gesturectl keyboard caps
Limits: start of the helper and the press together: 10 s
Example: gesturectl keyboard caps
Command: gesturectl keyboard caps
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl keyboard remove (command): Remove a keyboard from the device
Not in this list. Served by command: gesturectl keyboard remove
  <keyboard>: text; Such as ko_KR; required
Example: gesturectl keyboard remove ko_KR
Command: gesturectl keyboard remove <keyboard>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl keyboard catalog (command): List common keyboards and their identifiers
Not in this list. Served by command: gesturectl keyboard catalog
Example: gesturectl keyboard catalog
Command: gesturectl keyboard catalog
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl app launch (command): Start an app, and install the newest build first when it is missing
Not in this list. Served by command: gesturectl app launch
Not to be confused with MCP app launch, which starts an installed app and waits until it is on the screen
  <bundle-id>: text; Bundle identifier of the app; required
  --scheme <value>: text; The Xcode scheme of the build
  --build-root <value>: list of text; Folder with builds, may repeat. GESTUREHUB_BUILD_ROOTS and the DerivedData of Xcode are searched too
  --reinstall: flag, no value; Installs also when the app is there
Example: gesturectl app launch com.example.app --reinstall
Command: gesturectl app launch <bundle-id> [--scheme <value>] [--build-root <value>]... [--reinstall]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl record (command): Record a video of the simulator screen
Not in this list. Served by command: gesturectl record
Needs state: a booted simulator
Leaves out: sound, GIF and a mask of the rounded corners
  <file>: text; Goes as it is to simctl io recordVideo, which writes a QuickTime movie; replaces an existing file; required
  --seconds <value>: number 0.5 to 600; Ctrl-C ends it earlier; default 10
  --codec <value>: one of hevc, h264; default hevc
  --display <value>: text; The screen_id of a display. Without it the lit one of a foldable
Example: gesturectl record /tmp/screen.mov --seconds 5
Command: gesturectl record <file> [--seconds <value>] [--codec <value>] [--display <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl monkey (command): Send random gestures to an app until it ends or the count is reached. It checks after every 5 gestures
Not in this list. Served by command: gesturectl monkey
Rule: --seed is an integer from 0 to 18446744073709551615
  --app <value> or --bundle <value>: text; required
  --count <value>: whole number at least 1; Number of gestures; default 100
  --seed <value>: text; A whole number, 0 or more. The same one gives the same gestures
  --out <value>: text; Scenario file that repeats the gestures. Without it monkey-<seed>.json in the current folder; replaces an existing file
Example: gesturectl monkey --app com.example.app --count 200 --seed 42
Command: gesturectl monkey --app <value> [--count <value>] [--seed <value>] [--out <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl example (command): Write an example scenario file
Not in this list. Served by command: gesturectl example
  <file>: text; replaces an existing file; required
Example: gesturectl example /tmp/demo.json
Command: gesturectl example <file>
Options of every gesturectl command: --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl export-xctest (command): Turn a scenario file into XCUITest code. Steps that XCUITest cannot do become comments, and pictures are attached, not compared
Not in this list. Served by command: gesturectl export-xctest
  <scenario>: text; required; its format is scenario_file, below
  --bundle <value> or --app <value>: text
  --out <value>: text; Without it the code is printed; replaces an existing file
Example: gesturectl export-xctest /tmp/demo.json --bundle com.example.app --out /tmp/Demo.swift
Command: gesturectl export-xctest <scenario> [--bundle <value>] [--out <value>]
Options of every gesturectl command: --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl selftest (command): Check the standard gestures with the test app GestureLab
Not in this list. Served by command: gesturectl selftest
Needs state: the app GestureLab (dev.gesturehub.GestureLab) on the simulator
  --only <value>: text; Only cases with this text in the name. The names are Korean, such as 탭 (tap), 드래그 (drag), 스와이프 (swipe), 핀치 (pinch), 회전 (rotate)
Example: gesturectl selftest --only '핀치'
Command: gesturectl selftest [--only <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesturectl lease list (command): List active simulator leases including owners and remaining seconds
Not in this list. Served by command: gesturectl lease list, command: gesturectl lease
Example: gesturectl lease list
Example: gesturectl lease
Command: gesturectl lease list
Command: gesturectl lease
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl lease renew (command): Extend a lease by its token. It never becomes shorter. A lease that has ended cannot be renewed. Give --lease or GESTUREHUB_LEASE
Not in this list. Served by command: gesturectl lease renew
  --ttl <value>: number 5 to 86400; seconds; Lease lifetime between renewals; default 900
Example: gesturectl lease renew --lease T --ttl 600
Command: gesturectl lease renew [--ttl <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl queue (command): Show simulator waiters and positions. Give --udid to limit to one device
Not in this list. Served by command: gesturectl queue
Example: gesturectl queue --udid U
Command: gesturectl queue
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl protect (command): Block agent leases and operations on this simulator, even if it is already leased. An agent must not use this without the consent of the person. Give the simulator as an argument or with --udid. This command does not choose one. An unknown or ambiguous name is refused.
Not in this list. Served by command: gesturectl protect
  <device>: text; Simulator UDID or name. Alternatively give --udid
  --note <value>: text; Reason for protection
Example: gesturectl protect U --note Personal
Command: gesturectl protect [<device>] [--note <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl unprotect (command): Remove simulator protection so agents may lease it again. An agent must not use this without the consent of the person. Give the simulator as an argument or with --udid. This command does not choose one. An unknown or ambiguous name is refused.
Not in this list. Served by command: gesturectl unprotect
  <device>: text; Simulator UDID or name. Alternatively give --udid
Example: gesturectl unprotect U
Command: gesturectl unprotect [<device>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl pool list (command): List registered pool members and their creators. Use pool status for live state
Not in this list. Served by command: gesturectl pool list
Example: gesturectl pool list
Command: gesturectl pool list
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl pool take (command): Lease and try to thaw a matching warm simulator. May boot a stopped member, fall back to a non-pool simulator or create and boot a new pool member. Wait up to --wait seconds (default 30). Return the token with pool release. A failed boot returns the lease. This command does not read --udid. A wait has no queue position. Boot time is extra and unlimited. Each call leases one more simulator, also with the same owner name. Give each agent its own name with --owner or GESTUREHUB_AGENT. Pass the token with --lease in later commands. The lease ends --ttl seconds after its last renewal. Extend it with lease renew. The MCP tools refuse this token. To use them, end this lease with pool release and then call device acquire. Starting a stopped pool member skips the budget check. Booting or creating a simulator outside the pool checks the budget.
Not in this list. Served by command: gesturectl pool take
Not checked: that the device was already warm or all processes resumed
  --name <value>: text; Part of the device name or model, ignoring case
  --runtime <value>: text; Part of the runtime name, ignoring case
  --family <value>: one of iPhone, iPad, watch, tv, vision; Simulator family
  --ttl <value>: number 5 to 86400; seconds; Lease lifetime between renewals; default 900
Example: gesturectl pool take --family iPhone
Command: gesturectl pool take [--name <value>] [--runtime <value>] [--family <value>] [--ttl <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl pool release (command): Release a lease using --lease or GESTUREHUB_LEASE and try to freeze an unprotected pool member. Returning by UDID requires --force, including when given with --udid. With --udid and --force, GESTUREHUB_LEASE is not used. A token for a different simulator is refused. Use handoff request first. Forcing release ends the other agent's lease. Its token stops working at once and its next call fails. The simulator stays on.
Not in this list. Served by command: gesturectl pool release
Not checked: that freezing succeeded
  <device>: text; Simulator UDID or name. Alternatively give --udid
  --force: flag, no value; Only the person may take a simulator from another caller. This ends the other lease and invalidates its token immediately. Try handoff first. Never force as an agent. Protection still applies
Example: gesturectl pool release --lease T
Command: gesturectl pool release [<device>] [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl pool prune (command): Shut down and permanently delete unleased, unprotected pool simulators including their data. This ends their apps. The pool includes simulators made by other agents with lease acquire --create. This acts on the whole pool and takes no --udid. Use pool list to check members first
Not in this list. Served by command: gesturectl pool prune
Example: gesturectl pool prune
Command: gesturectl pool prune
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl handoff list (command): Show handoff requests with their IDs and status, including recent replies
Not in this list. Served by command: gesturectl handoff list, command: gesturectl handoff
Limits: retention from request or resolution: 1800 s
Example: gesturectl handoff list
Example: gesturectl handoff
Command: gesturectl handoff list
Command: gesturectl handoff
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl runtime add (command): Add a local simulator runtime disk image to Xcode. Waits for completion. Ctrl-C requests cancellation. No job ID is issued.
Not in this list. Served by command: gesturectl runtime add
  <image>: text; Path to an existing .dmg; required
  --dry-run: flag, no value; Show the command without running it
Example: gesturectl runtime add Runtime.dmg --dry-run
Command: gesturectl runtime add <image> [--dry-run]
Options of every gesturectl command: --json (The result as JSON, where the command has one)

## gesturectl catalog clear (command): Remove the downloaded device catalog cache and reload the built-in profiles
Not in this list. Served by command: gesturectl catalog clear
Example: gesturectl catalog clear
Command: gesturectl catalog clear
Options of every gesturectl command: --json (The result as JSON, where the command has one)

## gesturectl catalog validate (command): Check a device catalog JSON file without installing it
Not in this list. Served by command: gesturectl catalog validate
  <file>: text; Local catalog path; required
Example: gesturectl catalog validate catalog.json
Command: gesturectl catalog validate <file>
Options of every gesturectl command: --json (The result as JSON, where the command has one)

## gesturectl serve start (command): Run the simulator web hub and HTTP MCP endpoint /api/mcp until Ctrl-C. Loopback has no token by default. Full access allows control and link creation. gesturectl-remote controls this hub from another computer. /api/mcp serves the old eight simulator tools and help like mcp --areas simulator. Each client must send its own name in the X-GestureHub-Owner header. Clients with the same name share one session and its leases. The remote bridge closes its session at EOF or SIGTERM. A killed bridge can leave leases until the hub stops. A person can run gesturectl lease release --udid U --force. Stopping ends the web sessions and their leases. A pool_take lease stays until its time ends.
Not in this list. Served by command: gesturectl serve start, command: gesturectl serve
  --port <value>: whole number 0 to 65535; HTTP port. Zero requests a free port; default 8080
  --token <value>: text; Web hub access token. Keep it and URLs containing it private
  --lan: flag, no value; Listen on all interfaces over plain HTTP. Without --token it makes a full access token
Example: gesturectl serve start --port 8080
Example: gesturectl serve
Command: gesturectl serve start [--port <value>] [--token <value>] [--lan]
Command: gesturectl serve [--port <value>] [--token <value>] [--lan]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl serve status (command): Ask a web hub that gesturectl serve started, with its token, for its URLs. A negative result can also mean a wrong token or connection failure. With --json a running hub gives ok:true. running:false means that no usable answer came. The exit status is 0 in both cases.
Not in this list. Served by command: gesturectl serve status
  --port <value>: whole number 1 to 65535; HTTP port; default 8080
  --token <value>: text; Web hub access token. Keep it and URLs containing it private
Example: gesturectl serve status
Command: gesturectl serve status [--port <value>] [--token <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl serve link (command): With a running gesturectl serve and a token of full access, request an expiring web link. The link grants viewing of all devices unless scoped. Give --device or --udid to restrict it to one simulator. Neither --lease nor GESTUREHUB_UDID limits it. A scoped link cannot run commands for several devices. Keep the URL private.
Not in this list. Served by command: gesturectl serve link
Limits: wait for link response: 5 s
Rule: --ttl is a whole number of seconds, or a number with s, m, h or d, from 30s to 7d
  --port <value>: whole number 1 to 65535; HTTP port; default 8080
  --token <value>: text; Web hub access token. Keep it and URLs containing it private
  --control: flag, no value; Also grant control within the link scope
  --device <value>: text; Simulator UDID or name to share
  --ttl <value>: text; Link lifetime; default 30m
Example: gesturectl serve link --device U --ttl 2h
Command: gesturectl serve link [--port <value>] [--token <value>] [--control] [--device <value>] [--ttl <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## gesturectl mcp (command): Serve MCP over standard input and output. Use --no-app to keep simulator tools and help in this process. The default list uses the new spellings. Closing the connection releases its leases. Without --no-app, gesturectl from GestureHub.app starts that app and the app does the work. --legacy-tools wins over --areas.
Not in this list. Served by command: gesturectl mcp
  --areas <value>: one of simulator; Use the old eight simulator tools plus help
  --legacy-tools: flag, no value; Use the legacy 41 tools plus help
Example: gesturectl mcp --no-app
Command: gesturectl mcp [--areas <value>] [--legacy-tools]
Options of every gesturectl command: --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## pointer

gesturectl pointer <mode> [--nx <value>] [--ny <value>] [--dx <value>] [--dy <value>]
Touches at a stored position. It moves no pointer and shows no hover
Not to be confused with gesturectl trackpad, which gives the pointer of the Mac to the simulator
Changes: a stored position for this device, 0.5 and 0.5 at first
 For a hold across commands, give the same --udid or --lease each time.
  <mode>: one of at, move, click, down, up, scroll, remove; required
  With mode at: Stores a position. Sends nothing
    --nx <value>: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Without both the stored position
    --ny <value>: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Without both the stored position
  With mode move: Moves the stored position. Sends nothing
    --dx <value>: number; device pixels, not a fraction; Without it 0
    --dy <value>: number; device pixels, not a fraction; Without it 0
  With mode click: One tap
    --nx <value>: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Without both the stored position
    --ny <value>: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Without both the stored position
    Together: --nx, --ny
  With mode down: A finger goes down and stays
    --nx <value>: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Without both the stored position
    --ny <value>: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Without both the stored position
    Together: --nx, --ny
  With mode up: The finger goes up at the stored position
  With mode scroll: A drag from the stored position
    --dx <value>: number; device pixels, not a fraction; default 0
    --dy <value>: number; device pixels, not a fraction; Negative moves the finger up, which shows what is further down; default -180
  With mode remove: Forgets the stored position. Sends nothing
Example: gesturectl pointer click --nx 0.5 --ny 0.5
