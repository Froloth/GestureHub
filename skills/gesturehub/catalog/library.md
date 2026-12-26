# library

Xcode runtimes, simulator models and profiles, new simulators and Watch pairing.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## library runtimes: List installed simulator runtimes or Apple's downloads
Not checked: that each runtime can be installed or booted
Leaves out: a check, an unmount or the deletion of a runtime. Outside GestureHub, xcrun simctl runtime verify, unmount and delete do that
size is there only with available:true. It is the size of the download in bytes, not the disk space of an installed runtime.
Limits: download index request timeout: 30 s
  available: true or false; Fetch Apple's mobile asset index for this Mac instead. Groups by build and marks installed builds; default false
  include_beta: true or false; Include beta, release candidate and seed downloads. Without it they are absent; default false; when true, needs available = true
Example: library {"action":"runtimes","available":true,"include_beta":true}
Command: gesturectl runtimes [--available] [--beta]
Options of every gesturectl command: --json (The result as JSON, where the command has one)
Old names: list_runtimes (gesturectl mcp --legacy-tools)

## library device_types: List the iPhone, iPad, Apple Watch, Apple TV and Apple Vision Pro models for new simulators, with identifiers and profile features
Not checked: whether a device exists or input works. An empty compatibility list gives no models.
  family: one of iPhone, iPad, watch, tv, vision; Simulator family; old spelling phone for iPhone, 폰 for iPhone, pad for iPad, 패드 for iPad, Apple Watch for watch, apple watch for watch, 워치 for watch, Apple TV for tv, apple tv for tv, appletv for tv, 티비 for tv, Apple Vision Pro for vision, Apple Vision for vision, apple vision for vision, vision pro for vision, 비전 for vision
  runtime: text; Full installed runtime name or identifier, or platform for its latest available version. Only models listed as supported by that runtime
Example: library {"action":"device_types","family":"watch"}
Command: gesturectl devicetypes [--family <value>] [--runtime <value>]
Options of every gesturectl command: --json (The result as JSON, where the command has one)
Old names: list_device_types (gesturectl mcp --legacy-tools)

## library create_device: Create a new simulator of a particular iPhone, iPad, Apple Watch, Apple TV or Apple Vision Pro model
Needs state: an available runtime compatible with the device type
Changes: The new simulator is not leased. No action deletes this simulator later. A boot waits until the simulator starts, with no time limit. A failed boot can leave the new device in the list.
The result proves: simctl returned a UDID
Not checked: whether an app can launch
Leaves out: an upgrade of a simulator to a newer runtime. Outside GestureHub, xcrun simctl upgrade <udid> <runtime-id> does that
Booting requires room in the boot budget.
  name: text; New simulator name. Surrounding whitespace is removed; required
  device_type: text; Simulator model by full identifier, name ignoring case, or identifier suffix. Spaces can stand for hyphens. The first suffix match wins.; required
  runtime: text; Full installed runtime name or identifier, or platform for its latest available version; required
  boot: true or false; Start the device after creating it; default false
Example: library {"action":"create_device","name":"QA","device_type":"iPhone 16","runtime":"iOS"}
Command: gesturectl create <name> <device_type> <runtime> [--boot]
Options of every gesturectl command: --json (The result as JSON, where the command has one)
Old names: create_device (gesturectl mcp --legacy-tools)

## library install_runtime: Download and install a simulator runtime with Xcode
Changes: Unless previewed, downloads files and installs a runtime on this Mac. The download needs network access and several GB.
Not checked: that a preview command will succeed
Leaves out: Xcode itself and its components. Outside GestureHub, xcodebuild -downloadComponent has metaltoolchain and devicesupport
Returns a job ID immediately unless dry_run is true. The installation continues while GestureHub.app serves it. With mcp --no-app, keep the session open. See the size first with library runtimes and available:true. Read progress with library job_status.
  platform: one of iOS, watchOS, tvOS, visionOS; Platform to download; required; old spelling iphone for iOS, ipad for iOS, watch for watchOS, tv for tvOS, appletv for tvOS, xros for visionOS, vision for visionOS
  build: text; Apple build number. Omit for the latest selected by Xcode
  dry_run: true or false; Show the command without running it; default false
Example: library {"action":"install_runtime","platform":"iOS","dry_run":true}
Command: gesturectl runtime install <platform> [--build <value>] [--dry-run]
Options of every gesturectl command: --json (The result as JSON, where the command has one)
Old names: install_runtime (gesturectl mcp --legacy-tools)

## library job_status: Read installation progress. Omit job_id for running jobs and the last 20 finished jobs on this server, newest first
Needs state: Use a job ID from this server. Another process or CLI cannot look it up.
The result proves: the latest reported state. Progress is a fraction or null. Check finished and succeeded. message has the last output line or failure reason. A cancelled job has finished true and succeeded false
Not checked: that a simulator can boot
  job_id: text; Identifier returned when the installation started
Example: library {"action":"job_status"}
Command: none, MCP only
Old names: runtime_job_status (gesturectl mcp --legacy-tools)

## library cancel_job: Request cancellation of a runtime installation
Needs state: Use a job ID from this server. Another process or CLI cannot look it up.
Changes: Only the session that started the job can cancel it while that session lives. Afterwards any session can. An already finished job reports that nothing was cancelled.
Not checked: that the job stopped or downloaded files were removed
  job_id: text; Identifier returned when the installation started; required
Example: library {"action":"cancel_job","job_id":"abc12345"}
Command: none, MCP only
Old names: cancel_runtime_job (gesturectl mcp --legacy-tools)

## library catalog: Show device profile catalog status or resolve one simulator model
Not checked: hardware support. Profiles describe expected features.
Unknown device types are refused. The error gives near names. Omit device_type for status. The status gives the address in use.
  device_type: text; Simulator model by full identifier, name ignoring case, or identifier suffix. Spaces can stand for hyphens. The first suffix match wins.
Example: library {"action":"catalog"}
Command: gesturectl catalog
Command: gesturectl catalog show [--builtin]
Command: gesturectl catalog resolve <device_type>: Show the profile and button usages for a model
Options of every gesturectl command: --json (The result as JSON, where the command has one)
Old names: device_catalog (gesturectl mcp --legacy-tools)

## library update_catalog: Fetch and apply the simulator device profile catalog
Changes: Records the check even on failure. A valid download replaces the cached file even if older. Only a revision above the built-in one takes precedence.
Not checked: that running processes reloaded the profiles
library catalog without device_type gives the address in use.
Limits: remote request timeout: 20 s
Example: library {"action":"update_catalog"}
Command: gesturectl catalog update [--url <value>]
Options of every gesturectl command: --json (The result as JSON, where the command has one)
Old names: update_device_catalog (gesturectl mcp --legacy-tools)

## library pair: Manage Watch and iPhone simulator pairings
Changes: Except for list, changes Xcode pairing state. Neither device may be protected or leased by another caller. You need no lease.
Not checked: whether apps have synced
  op: one of list, create, unpair, activate; required
  With op list: Show pair identifiers, members and active state
  With op create: Pair compatible simulators and return the pair ID
    watch_udid: text; Apple Watch simulator UDID or unique name; required; old spelling udid
    phone_udid: text; iPhone simulator UDID or unique name; required; old spelling name
  With op unpair: Remove the pairing
    pair_udid: text; Pair ID from the pair list, distinct from either device ID; required; old spelling udid
  With op activate: Make this the active pairing
    pair_udid: text; Pair ID from the pair list, distinct from either device ID; required; old spelling udid
Example: library {"action":"pair","op":"list"}
Example: library {"action":"pair","op":"create","watch_udid":"W","phone_udid":"P"}
Example: library {"action":"pair","op":"unpair","pair_udid":"A"}
Command: gesturectl pair
Command: gesturectl pair list
Command: gesturectl pair create <watch_udid> <phone_udid>
Command: gesturectl pair unpair <pair_udid>
Command: gesturectl pair activate <pair_udid>
Options of every gesturectl command: --lease <value> (Token from lease acquire or a live MCP connection), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one)

## library delete_runtime (does not exist): Delete or uninstall a simulator runtime to free disk space
Reason: No action deletes a runtime. Outside GestureHub, xcrun simctl runtime list gives its identifier. xcrun simctl runtime delete <identifier> deletes it. Ask the person first.
Nearest: library {"action":"runtimes"}
