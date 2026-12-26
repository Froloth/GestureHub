# device

Find, lease, start, stop or pause simulators. Sessions, queues, handoff, budget, saved states and warm pool.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## device list: Find simulators by model, runtime or family and see who uses them
Not checked: availability when you try to lease it
  name: text; Part of the device name or model, ignoring case
  runtime: text; Full installed runtime name or identifier, or platform for its latest available version
  family: one of iPhone, iPad, watch, tv, vision; Simulator family; old spelling phone for iPhone, 폰 for iPhone, pad for iPad, 패드 for iPad, Apple Watch for watch, apple watch for watch, 워치 for watch, Apple TV for tv, apple tv for tv, appletv for tv, 티비 for tv, Apple Vision Pro for vision, Apple Vision for vision, apple vision for vision, vision pro for vision, 비전 for vision
Example: device {"action":"list","family":"iPhone"}
Command: gesturectl list
Command: gesturectl devices
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)
Old names: list_devices (gesturectl mcp --legacy-tools)

## device acquire: Lease one simulator exclusively by UDID or by filters
Needs state: an unprotected simulator
Changes: Prefers a free running match. Creation leaves a pool device even after release. If boot fails, a new lease ends.
Not checked: app readiness
A token from a gesturectl command or another connection is refused. A command can use this token with --lease. A second acquire by UDID of a simulator that you hold extends the lease and gives the same token. This session renews the lease until release or session end. The simulator stays on. Over the web hub a disconnect does not release it. With boot:false a simulator that is off does not count as free. Then create can make another one. For a specific UDID, protection fails at once. The boot budget counts only for a start, after the lease is free. When it is full, a call with udid fails, and one with filters waits for room. Filters that match no simulator fail immediately with nearby names. Only a wait by UDID appears in the queue. Boot time is extra and has no time limit. A lease from a command also blocks device acquire until it ends. A simulator made by create joins the pool. device pool with op down and delete:true can delete it after its lease ends. To choose another model use library create_device.
  udid: text; Simulator identifier; not with name; not with runtime; not with family; not with create = true
  boot: true or false; May start an existing device if needed. With filters and without a start, only running devices qualify; default true
  create: true or false; If none is free, create and boot a pool simulator with the model and runtime of a match, even without boot. Copies no data. A pool cleanup can delete it; default false
  ttl_seconds: number 5 to 86400; seconds; Lease lifetime between renewals; default 900
  wait_seconds: number 0 to 3600; seconds; Wait for availability. Zero tries once; default 60
  purpose: text; Visible to other agents in lists, sessions and queues; old spelling note
  name: text; Part of the device name or model, ignoring case
  runtime: text; Full installed runtime name or identifier, or platform for its latest available version
  family: one of iPhone, iPad, watch, tv, vision; Simulator family; old spelling phone for iPhone, 폰 for iPhone, pad for iPad, 패드 for iPad, Apple Watch for watch, apple watch for watch, 워치 for watch, Apple TV for tv, apple tv for tv, appletv for tv, 티비 for tv, Apple Vision Pro for vision, Apple Vision for vision, apple vision for vision, vision pro for vision, 비전 for vision
Example: device {"action":"acquire","udid":"U","boot":false}
Command: gesturectl lease acquire [--boot] [--create] [--ttl <value>] [--purpose <value>] [--pid <value>] [--name <value>] [--runtime <value>] [--family <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)
Old names: acquire_device (gesturectl mcp --legacy-tools)

## device release: Give back a simulator without shutting it down
Changes: Ends the lease and its input session if still held. Another caller can acquire immediately. In JSON released is false when the lease had already ended. If the person put idleShutdownSeconds in coordination/budget.json, the app can shut the idle simulator down later. No action writes it.
  token: text; from device acquire; required
Example: device {"action":"release","token":"T"}
Command: gesturectl lease release [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)
Old names: release_device (gesturectl mcp --legacy-tools)

## device lease_status: Look up the holder, protection and waiters of one simulator
Not checked: that the lease will still be available
  udid: text; Simulator identifier; required
Example: device {"action":"lease_status","udid":"U"}
Command: gesturectl lease status
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)
Old names: lease_status (gesturectl mcp --legacy-tools)

## device sessions: List MCP connections, leases and queues
A session is an open MCP connection, also an idle one. state says what it does now. An agent that uses only commands, or a person in the app, is not in sessions. See leases and queues. Includes pending handoff requests and your notices.
Example: device {"action":"sessions"}
Command: gesturectl sessions
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device budget: Check how many more simulators this Mac can boot
Not checked: owners when process or ownership data is missing
This call reserves nothing. The limit depends on memory and free disk space and is at most 12 booted simulators. The person can set another limit from 1 to 12 as ceilingOverride in coordination/budget.json. The app has no setting for it; its window shows the file when it refuses to start a simulator for the limit. No action writes it. Simulators of Xcode Previews count too. Simulators outside Previews also have their own limit. The result gives both limits. Leased simulators that are off count too, so it can be full although yours can still start.
Example: device {"action":"budget"}
Command: gesturectl budget [--would-boot] [--set <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device handoff_request: Ask the holder of a busy simulator to give it back
Needs state: a simulator leased by someone else
Changes: Creates or refreshes a pending request from this session. No queue position or lease is granted.
The holder sees the request in notices of device list, acquire, release and sessions, and as a Handoff line in other tool results. On the simulator list the line appears in gesture, input, inspect, app and help. A holder on the old 41 tools sees nothing. Nothing forces the holder to release. A holder that uses only commands sees it only with gesturectl handoff notices or handoff list. Read the answer with device notices. A plain release gives none; device lease_status shows it.
Limits: handoff request retention: 1800 s
  udid: text; Simulator identifier; required
  note: text; Reason the holder will see; old spelling reason
Example: device {"action":"handoff_request","udid":"U","note":"run tests"}
Command: gesturectl handoff request [--note <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device handoff_decline: Decline a pending request as the current holder
Changes: Marks the request declined and keeps the lease
Limits: handoff request retention: 1800 s
  request_id: text; ID of the handoff request; required
  note: text; Reason the requester will see
Example: device {"action":"handoff_decline","request_id":"R","note":"still testing"}
Command: gesturectl handoff decline <request_id> [--note <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device handoff_release: Release to a pending requester and notify them
Changes: Releases only on a match. A name releases all matching requests. The requester must still acquire the device and can lose the race.
Give from.sessionID of the request. The requests are in handoffs of device sessions. A requester that uses only commands is not in sessions. The id of a request is for handoff_decline.
Limits: handoff request retention: 1800 s
  token: text; from device acquire; required
  to: text; Requester's session ID, agent name or label. Prefer the session ID; required
Example: device {"action":"handoff_release","token":"T","to":"session-id"}
Command: gesturectl handoff release --recipient <value>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device notices: Read incoming handoff requests and replies to yours
The result proves: what is pending now
Not checked: that nobody answered before, when the list is empty
Limits: handoff request retention: 1800 s
Example: device {"action":"notices"}
Command: gesturectl handoff notices
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device displays: List simulator screens, pixel sizes and the current display
Needs lease: the token of device acquire; state: a booted simulator
Not checked: whether every input will work
  token: text; from device acquire; required
Example: device {"action":"displays","token":"T"}
Command: gesturectl displays [--brightness] [--debug]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)
Old names: list_displays (gesturectl mcp --legacy-tools)

## device caps: Read simulator capabilities with devicectl
Needs lease: the token of device acquire; state: a booted simulator
Not checked: whether every input will work
Leaves out: a full report for Apple. Outside GestureHub, xcrun simctl diagnose writes one
  token: text; from device acquire; required
Example: device {"action":"caps","token":"T"}
Command: gesturectl caps
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device freeze: Pause the running simulator's processes. It remains booted
Needs lease: the token of device acquire; state: a booted, unprotected simulator
The result proves: how many processes received the signal
Not checked: that all processes changed state
The simulator stays paused after release and after a disconnect. The next call that needs the simulator wakes it. Other tools such as simctl can hang on a paused simulator.
  token: text; from device acquire; required
Example: device {"action":"freeze","token":"T"}
Command: gesturectl freeze [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device thaw: Resume a paused simulator. A simulator that is off must be booted first
Needs lease: the token of device acquire; state: a booted, unprotected simulator
The result proves: how many processes received the signal
Not checked: that all processes changed state
  token: text; from device acquire; required
Example: device {"action":"thaw","token":"T"}
Command: gesturectl thaw [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device frozen: List the UDIDs of paused simulators
Not checked: that every process is stopped. Simulator commands can wake a device.
Example: device {"action":"frozen"}
Command: gesturectl frozen
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device telemetry: Estimate the process count, resident memory (MiB), CPU percent and uptime of each booted simulator
Not checked: full attribution. Unreadable processes can be missing. CPU can exceed 100% across cores. The buffers field is fixed text.
CPU is null until there are two usable samples.
Example: device {"action":"telemetry"}
Command: gesturectl telemetry
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device saved: Manage named simulator data snapshots on this Mac
Changes: All agents on this Mac share the copies. Nobody owns one. Replacement and deletion can remove another agent's copy. Choose a name that others do not use.
Not checked: that a copy can run or that the copy saved disk space. A full copy can replace APFS cloning.
Leaves out: a copy as another simulator in one step. Outside GestureHub, xcrun simctl clone <udid> <name> makes one
  op: one of list, save, restore, delete; default list
  With op list: List snapshots with readable metadata, newest first. Unfinished operations from ended processes and unrecognized temporary folders appear separately. Includes logical data sizes in MiB.
  With op save: Copy simulator data to the Mac. If running, it shuts down first and boots again after copying. Apps end. Failure, cancellation or disconnect can leave it off. Replacement keeps the old copy until the new data and metadata are complete. A running simulator is started again afterwards. When the others fill the boot budget, its save is refused before anything changes. One that is off needs no room.
    snapshot: text; Saved copy name, not the device. Use letters, digits, hyphen, underscore or dot. Empty names, . and .. are refused; Any other character is refused.; required; old spelling name
    token: text; from device acquire; required
    overwrite: true or false; Replace an existing snapshot, destroying the previous contents; default false; true deletes or overwrites; old spelling create
    Needs lease: the token of device acquire; state: an unprotected simulator in the default device set
  With op restore: Copy saved data into a simulator. Without a destination creates a new device of the saved model and runtime. Replacing an existing device stops it and ends its apps. The model and runtime must match. Restore erases old data only after copying finishes. A failed restore onto a new simulator can leave that simulator behind. Another caller's lease blocks restore. A boot counts against the budget. Without a destination each call makes a new simulator. You hold no lease on a new simulator. Call device acquire with the udid of the result.
    snapshot: text; Saved copy name, not the device. Use letters, digits, hyphen, underscore or dot. Empty names, . and .. are refused; Any other character is refused.; required; old spelling name
    to_udid: text; Destination; Existing simulator UDID. Requires overwrite:true.; needs overwrite = true; old spelling udid, to
    overwrite: true or false; Replace the existing destination, destroying the previous contents; default false; when true, needs to_udid; true deletes or overwrites
    boot: true or false; Start the restored device. Otherwise it stays off; default false
    Needs state: the saved runtime and model for a new device, or an unprotected destination you may operate
  With op delete: Permanently remove the named snapshot from the Mac
    snapshot: text; Saved copy name, not the device. Use letters, digits, hyphen, underscore or dot. Empty names, . and .. are refused; Any other character is refused.; required; old spelling name
Example: device {"action":"saved","op":"list"}
Example: device {"action":"saved","op":"save","snapshot":"Clean","token":"T"}
Example: device {"action":"saved","op":"restore","snapshot":"Clean"}
Command: gesturectl saved
Command: gesturectl saved list [--sizes]
Command: gesturectl saved save <snapshot> [--force] [--replace]
Command: gesturectl saved restore <snapshot> [<to_udid>] [--replace] [--boot] [--force]
Command: gesturectl saved delete <snapshot>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)
Old names: device saved_list (gesturectl mcp --areas simulator), device saved_save (gesturectl mcp --areas simulator), device saved_restore (gesturectl mcp --areas simulator), device saved_delete (gesturectl mcp --areas simulator)

## device pool: Manage the pool of warm simulators that GestureHub made and that all agents share
To use one, call device acquire.
  op: one of status, up, down; default status
  With op status: List members, holders and boot and freeze state. Idle warm counts booted members without a lease, even if not frozen
  With op up: Prepare matching pool devices. Create missing devices using an existing model and runtime, boot them and try to pause idle ones. Never shrinks the pool. No matching model is an error. A failure can leave newly created simulators in the pool.. Each boot counts against the boot budget.
    pool_size: whole number 1 to 8; Total matching devices wanted, including existing and leased ones; default 1; old spelling count
    name: text; Part of the device name or model, ignoring case
    runtime: text; Full installed runtime name or identifier, or platform for its latest available version
    family: one of iPhone, iPad, watch, tv, vision; Simulator family; default iPhone; old spelling phone for iPhone, 폰 for iPhone, pad for iPad, 패드 for iPad, Apple Watch for watch, apple watch for watch, 워치 for watch, Apple TV for tv, apple tv for tv, appletv for tv, 티비 for tv, Apple Vision Pro for vision, Apple Vision for vision, apple vision for vision, vision pro for vision, 비전 for vision
  With op down: Shut down unprotected pool simulators and end their apps. Another agent's lease blocks the operation. Your own leases on pool members end. Without explicit deletion the devices and data remain. The pool includes simulators other agents made with device acquire and create.
    delete: true or false; After shutdown permanently delete these simulators with their apps and data; default false; true deletes or overwrites; old spelling create
Example: device {"action":"pool","op":"status"}
Example: device {"action":"pool","op":"up","pool_size":2}
Example: device {"action":"pool","op":"down"}
Command: gesturectl pool
Command: gesturectl pool status
Command: gesturectl pool up [<pool_size>] [--name <value>] [--runtime <value>] [--family <value>]
Command: gesturectl pool down [--delete] [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)
Old names: device pool_status (gesturectl mcp --areas simulator), device pool_up (gesturectl mcp --areas simulator), device pool_down (gesturectl mcp --areas simulator)

## device boot: Start the leased simulator and wait until it is ready
Needs lease: the token of device acquire; state: an unprotected simulator
The result proves: simctl reports the device booted
Not checked: the state of any app
Leaves out: a choice of the architecture and of disabled services. Outside GestureHub, xcrun simctl boot has them
Booting requires room in the boot budget.
  token: text; from device acquire; required
Example: device {"action":"boot","token":"T"}
Command: gesturectl boot [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device shutdown: Wake if frozen, then shut down the leased simulator. Running apps end. The lease can still take a boot slot until release
Needs lease: the token of device acquire; state: an unprotected simulator
The result proves: simctl accepted shutdown
Not checked: the state of any app
  token: text; from device acquire; required
Example: device {"action":"shutdown","token":"T"}
Command: gesturectl shutdown [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device restart: Shut down and boot the leased simulator. It keeps its boot slot. Apps end. Cancellation or disconnect after shutdown can leave it off
Needs lease: the token of device acquire; state: an unprotected simulator
The result proves: bootstatus succeeded
Not checked: the state of any app
Booting requires room in the boot budget.
  token: text; from device acquire; required
Example: device {"action":"restart","token":"T"}
Command: gesturectl restart [--force]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub)

## device delete (does not exist): Delete, erase, reset or rename one chosen simulator, also one that you created
Reason: No action does this. device pool down and gesturectl pool prune act on pool simulators, including those of other agents. Outside GestureHub, xcrun simctl delete <udid> deletes a simulator with its data. xcrun simctl erase <udid> empties one that is shut down. xcrun simctl rename <udid> <name> renames it. These commands do not check leases. Ask the person first.
Nearest: device {"action":"list"}

## device clone (does not exist): Copy a simulator as a second one in one step, or move it to another Mac
Reason: device saved keeps and restores named copies of the data of one simulator. op save and then op restore without to_udid make a second simulator with that data. Outside GestureHub, one step does it for a simulator that is shut down: xcrun simctl clone <udid> <name>
Nearest: library {"action":"create_device","name":"QA","device_type":"iPhone 16","runtime":"iOS"}

## device other_systems (does not exist): Control Android, Windows, Linux or another Mac
Reason: GestureHub works with Apple simulators, real iPhone, iPad and Apple Watch, the apps of this Mac and browsers on this Mac. It has no driver for other systems and uses neither Appium nor adb
Nearest: device {"action":"list"}
