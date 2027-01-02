# Commands of the shell

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

`browserctl browser <action>` is the older form of the tool `browser`. It takes `--backend` or `--engine`.

## gesturectl

```text
gesturectl <command> --help  Show the page for one command.
gesturectl --help --all  Show every page, file format and environment setting.

gesture
ax tap  Touch a point or an element, once or repeatedly, including a double tap
drag <x1> <y1> <x2> <y2>  Move fingers from one point to another
edge <edge>  Swipe in from an edge of the screen: home, Notification Center, back
longpress <x> <y>  Touch a point and hold
pinch <x> <y>  Pinch to zoom
rotate <x> <y>  Turn two fingers
swipe <direction>  Flick in a direction, to scroll or turn a page
tap <x> <y>  Touch a point or an element, once or repeatedly, including a double tap
touch <phase> <x,y>...  Send one state of the fingers, to build a path that no other action has
vision camera  Gives the last pose that was sent, not one that was read from the device
vision camera move [<right_m>] [<up_m>] [<forward_m>]  A step, seen from the head and level with the floor
vision camera orbit [<degrees>] [<pitch>]  Go around the point ahead and keep looking at it
vision camera reset  Back to the starting pose
vision camera set <right_m> <up_m> <z> [<degrees>] [<pitch>]  A place and a direction in the room
vision camera show  Gives the last pose that was sent, not one that was read from the device
vision camera turn [<degrees>] [<pitch>]  Turn the head in place
vision drag <x1> <y1> <x2> <y2>  On Apple Vision Pro, look at a point, pinch and move the hand: windows, objects, lists
vision hover <x> <y>  On Apple Vision Pro, look at a point without a pinch, to show the highlight
vision tap <x> <y>  On Apple Vision Pro, look at a point and pinch once
vision zoom <x> <y> <scale> [<degrees>]  On Apple Vision Pro, pinch with both hands to zoom

input
action-button  Press the action button of an iPhone or an Apple Watch Ultra
biometric <event>  Answer Face ID, Touch ID or Optic ID, or enroll the device
button <button>  Press a hardware button: home, lock, volume, Siri
camera-control  Press the camera control of an iPhone
crown [<steps>]  Turn the crown of an Apple Watch or an Apple Vision Pro
crown-press  Press the crown
hinge <position>  Fold or unfold an iPhone Duo
keyboard  Read the input language and the keyboards of the device
keyboard add <keyboard>  Add a keyboard to the device
keyboard hardware [<connected: on|off>]  Connect or disconnect the hardware keyboard, which hides or shows the software one
keyboard language <language>  Change the input language to one of the keyboards of the device
keyboard status  Read the input language and the keyboards of the device
keyboard toggle  Show or hide the software keyboard
orientation <orientation>  Rotate the device
pointer <mode>  Touches at a stored position
remote <button>  Press a button of the Apple TV remote
shake  Shake the device
side-button  Press the side button of an Apple Watch
trackpad <enabled: on|off>  Let the simulator capture the pointer of the Mac, and switch AssistiveTouch for it
type <text...>  Type text into the focused field
watch-gesture doubletap  Apple Watch: tap two fingers together
watch-gesture wristflick  Apple Watch: flick the wrist

inspect
ax  Read the elements on the screen as text: labels, roles, values, positions
ax action [<action>]  Do an accessibility action on an element without a touch
ax audit  Check the accessibility of the screen: touch size, missing and repeated labels, cut frames
ax describe  Read the elements on the screen as text: labels, roles, values, positions
ax wait  Wait until an element appears on the screen
benchmark  Measure how fast GestureHub reads this simulator, not how fast an app is
compare  Compare the screen with a saved picture
console <bundle-id>  Read the stdout and stderr of an app
logs <bundle-id>  Collect the log or the console output of an app
ocr  Read the text in the picture of the screen, also from games and canvases
profile [<process>]  Sample the call stacks of all threads of a process, also of threads that wait
ps  List the processes inside the simulator
screenshot <file>  Take a picture of the screen

app
app install <app>  Install an app that was built for the simulator
app-cache clear  Forget what was installed
app-cache diff <app>  Compare the code with that of the last install by this action
app-cache inspect <app>  Read the LC_UUID of every binary in the app
app-cache install <app>  Install an app, which replaces an installed one, always or only when its code changed
env  Change appearance, language and region in one call, or reset the keychain
fidelity [<graphics>]  Read or change the graphics quality of all simulators on this Mac
net  Read the requests that ended
net capture <bundle-id> <enabled: on|off>  Record the HTTP and HTTPS requests that an app sends with URLSession or NSURLConnection
net log  Read the requests that ended
net mock-add <url>  For an app under capture, answer requests without the server, or let them fail
net mock-clear  Remove all fake answers
net mock-list  List the fake answers
photos <file>...  Add pictures and videos to the photo library
run <scenario.json>  Run a file of steps and check the screen
sensor-replay <bundle-id> <timeline.json>  Give an app that contains the package SensorReplay a timeline of sensor values: motion, workout, location, microphone, camera
ui  Read appearance, text size and contrast of the device
ui appearance <appearance>  Switch between light and dark mode
ui content-size <size>  Change the text size, Dynamic Type
ui contrast <enabled: on|off>  Switch Increase Contrast on or off

gesturectl
app launch <bundle-id>  Start an app, and install the newest build first when it is missing
catalog clear  Remove the downloaded device catalog cache and reload the built-in profiles
catalog validate <file>  Check a device catalog JSON file without installing it
example <file>  Write an example scenario file
export-xctest <scenario>  Turn a scenario file into XCUITest code
handoff  Show handoff requests with their IDs and status, including recent replies
handoff list  Show handoff requests with their IDs and status, including recent replies
hid <page> <usage>  Press a key or button by its HID page and usage
keyboard caps  Press Caps Lock, which switches between Latin and the other language in a focused field if the setting for it is on
keyboard catalog  List common keyboards and their identifiers
keyboard next  Switch to the next input language of the device
keyboard remove <keyboard>  Remove a keyboard from the device
lease  List active simulator leases including owners and remaining seconds
lease list  List active simulator leases including owners and remaining seconds
lease renew  Extend a lease by its token
mcp  Serve MCP over standard input and output
monkey  Send random gestures to an app until it ends or the count is reached
ocr tap <text...>  Find text in the picture of the screen and tap its middle
pool list  List registered pool members and their creators
pool prune  Shut down and permanently delete unleased, unprotected pool simulators including their data
pool release [<device>]  Release a lease using --lease or GESTUREHUB_LEASE and try to freeze an unprotected pool member
pool take  Lease and try to thaw a matching warm simulator
protect [<device>]  Block agent leases and operations on this simulator, even if it is already leased
queue  Show simulator waiters and positions
record <file>  Record a video of the simulator screen
runtime add <image>  Add a local simulator runtime disk image to Xcode
selftest  Check the standard gestures with the test app GestureLab
serve  Run the simulator web hub and HTTP MCP endpoint /api/mcp until Ctrl-C
serve link  With a running gesturectl serve and a token of full access, request an expiring web link
serve start  Run the simulator web hub and HTTP MCP endpoint /api/mcp until Ctrl-C
serve status  Ask a web hub that gesturectl serve started, with its token, for its URLs
unprotect [<device>]  Remove simulator protection so agents may lease it again

device
boot  Start the leased simulator and wait until it is ready
budget  Check how many more simulators this Mac can boot
caps  Read simulator capabilities with devicectl
devices  Find simulators by model, runtime or family and see who uses them
displays  List simulator screens, pixel sizes and the current display
freeze  Pause the running simulator's processes
frozen  List the UDIDs of paused simulators
handoff decline <request_id>  Decline a pending request as the current holder
handoff notices  Read incoming handoff requests and replies to yours
handoff release  Release to a pending requester and notify them
handoff request  Ask the holder of a busy simulator to give it back
lease acquire  Lease one simulator exclusively by UDID or by filters
lease release  Give back a simulator without shutting it down
lease status  Look up the holder, protection and waiters of one simulator
list  Find simulators by model, runtime or family and see who uses them
pool  List members, holders and boot and freeze state
pool down  Shut down unprotected pool simulators and end their apps
pool status  List members, holders and boot and freeze state
pool up [<pool_size>]  Prepare matching pool devices
restart  Shut down and boot the leased simulator
saved  List snapshots with readable metadata, newest first
saved delete <snapshot>  Permanently remove the named snapshot from the Mac
saved list  List snapshots with readable metadata, newest first
saved restore <snapshot> [<to_udid>]  Copy saved data into a simulator
saved save <snapshot>  Copy simulator data to the Mac
sessions  List MCP connections, leases and queues
shutdown  Wake if frozen, then shut down the leased simulator
telemetry  Estimate the process count, resident memory (MiB), CPU percent and uptime of each booted simulator
thaw  Resume a paused simulator

library
catalog  Show device profile catalog status or resolve one simulator model
catalog resolve <device_type>  Show the profile and button usages for a model
catalog show  Show device profile catalog status or resolve one simulator model
catalog update  Fetch and apply the simulator device profile catalog
create <name> <device_type> <runtime>  Create a new simulator of a particular iPhone, iPad, Apple Watch, Apple TV or Apple Vision Pro model
devicetypes  List the iPhone, iPad, Apple Watch, Apple TV and Apple Vision Pro models for new simulators, with identifiers and profile features
pair  Show pair identifiers, members and active state
pair activate <pair_udid>  Make this the active pairing
pair create <watch_udid> <phone_udid>  Pair compatible simulators and return the pair ID
pair list  Show pair identifiers, members and active state
pair unpair <pair_udid>  Remove the pairing
runtime install <platform>  Download and install a simulator runtime with Xcode
runtimes  List installed simulator runtimes or Apple's downloads

webinspector
webinspector  Discover inspectable pages and connection errors without opening a page
webinspector console  Collect console messages of an inspectable web view
webinspector cookies  Read, but not change, the cookies of the page in an inspectable web view, including HttpOnly flags
webinspector eval <code...>  Run JavaScript in the live page of an inspectable web view
webinspector list  Discover inspectable pages and connection errors without opening a page
webinspector navigate <url>  Request navigation of an inspectable web view by assigning window.location.href
webinspector network  Collect web requests of an inspectable web view, with redirects, response status and failures
webinspector reload  Request a reload of the page in an inspectable web view
webinspector screenshot <file>  Capture the visible viewport of an inspectable web view, excluding native app controls

physical
physical  List real iPhones, iPads and Apple Watches visible to devicectl
physical button <device> <button>  Press or hold a hardware button of the allowed iPhone to change the volume, lock the phone or go home
physical list  List real iPhones, iPads and Apple Watches visible to devicectl
physical screenshot <device> <file>  Capture a single frame of the allowed iPhone, iPad or Apple Watch, even when locked
physical swipe <device> <x> <y> <x2> <y2>  Swipe between two points on the allowed iPhone or Apple Watch
physical tap <device> <x> <y>  Tap or hold one point on the allowed iPhone or Apple Watch
physical type <device> <text...>  Type US hardware keyboard characters into the focused field on the allowed iPhone
physical xctest_start <device> <bundle_id>  Start or reuse a signed XCTest runner on iPhone, iPad or Apple Watch and select the target app
physical xctest_swipe <session> <x> <y> <x2> <y2>  Swipe between two normalized points in the foreground app with XCTest
physical xctest_tap <session> <x> <y>  Tap one enabled, hittable element by identifier or label, or a normalized point in the foreground app with XCTest

Options of every command of gesturectl. They may stand before it, and so may its own.
  --name=value is the same as --name value, and after -- every word is an argument. In the text of a command that takes one, both are text.
  --udid <value>: text; Simulator UDID or name. A change needs one unambiguous match. Commands requiring a named target never choose one. Otherwise use the lease, GESTUREHUB_UDID or a free booted simulator. A read can use a busy one. Filters and restore destinations use only explicit targets
  --lease <value>: text; Token from lease acquire or a live MCP connection. Defaults to GESTUREHUB_LEASE. Operating commands without one take a temporary lease. Read-only commands and pairing need none
  --wait <value>: number 0 to 3600; seconds; Longest wait for a temporary lease. WebInspector refuses a busy simulator immediately. lease acquire defaults to zero; default 30
  --owner <value>: text; Name of the agent, or GESTUREHUB_AGENT
  --json: flag, no value; The result as JSON, where the command has one
  --no-app: flag, no value; Does not start GestureHub.app
  --apple-encoder: flag, no value; Touches of one or two fingers in the form of SimulatorKit
  --dump: flag, no value; Prints the last touch or Vision message that was sent
```

## browserctl

```text
browserctl <command> --help  Show the page for one command.
browserctl --help --all  Show every page, file format and environment setting.

browserhub
browser back  Go to the previous history entry.
browser capabilities  Read the old backend capability table.
browser click <element>  Click the center of a numbered page element.
browser close_tab <tab>  Close the specified tab.
browser console  Always refuses; for Chromium run browserctl console capture on, reload the page, then browserctl console list.
browser control [<op>]  Check who controls a browser session.
browser cookies  Inspect cookies of the selected page.
browser fill <element> <text>  Replace a numbered text field
browser forward  Go to the next history entry.
browser js <code>  Evaluate JavaScript in the selected tab.
browser key <key>  Send one keystroke or shortcut to the focused control.
browser navigate <url>  Load a URL in the current tab.
browser network  List recent network requests, newest matches last.
browser open <url>  Open a URL in a new tab and wait for readiness.
browser page  Read numbered elements and visible page text.
browser quit  Close an owned browser or session.
browser reload  Reload the selected page.
browser response_body <request_id>  Read one retained network response by request ID.
browser screenshot  Capture a JPEG of the browser view.
browser select <tab>  Switch to the tab whose ID from tabs you give as tab.
browser select_tab <tab>  Switch to the tab whose ID from tabs you give as tab.
browser tabs  List browser windows and tabs with their IDs.
browser wait  Wait for document.readyState complete and optionally a CSS match.

browserctl
--batch  Send one browser action per JSON line on stdin.
--help  Choose a browserctl command and its environment.
--native-host  Bridge Chrome extension native messaging.
--version  Print the client version.
-h  Choose a browserctl command and its environment.
back  Go back in this tab.
bookmarks add <url>  Save an HTTP/HTTPS bookmark to ab-bookmarks.json.
bookmarks list  List Chromium and agent-managed bookmarks for the profile.
bookmarks remove  Remove an agent-managed bookmark by id or url.
browser --batch  Send one browser action per JSON line on stdin.
click <target>  Click a target, including right or double click.
clipboard read  Read text from the active tab's clipboard scope.
clipboard write <text>  Write text into the active tab's clipboard scope.
connect <endpoint>  Attach a session to an existing loopback DevTools endpoint.
console capture <state>  Enable or disable console capture in this tab.
console clear  Discard recorded console messages.
console list  Read retained Chromium console messages.
cookie clear  Clear browser cookies.
cookie delete <name>  Delete a named cookie.
cookie list  List cookies across all sites and tabs.
cookie set <name> <value>  Write a cookie.
daemon  Start the browser service.
daemon status  Inspect daemon PID, build and sessions.
daemon stop  Close all browser sessions.
dialog accept  Accept a pending dialog, optionally answering a prompt.
dialog dismiss  Cancel a pending dialog.
dialog status  Read a pending alert, confirm, prompt or beforeunload dialog.
download list  List known downloads and their states.
download start  Download a direct file or adaptive media stream.
drag <source> <destination>  Drag from one page target to another.
emulate reset  Clear viewport and User-Agent overrides.
emulate ua <user-agent>  Override the User-Agent for this tab.
emulate viewport <width> <height>  Resize the Chromium viewport and optionally emulate mobile.
eval <expression>  Evaluate a script in isolation or in the page's main world.
events  Read session events or watch a live stream as NDJSON.
feed [<op>]  Scroll, expand, and collect deduplicated items from feeds or comments.
fill <target> <value>  Replace a field or choose an option in a select.
forward  Go forward in history.
frames  Seek a video element and save timestamped PNG keyframes.
get <property> [<target>] [<attribute-arg>]  Read a page property or target attribute.
handback  Return control to the agent.
help  Choose a browserctl command and its environment.
history  List tab navigation history or read-only profile SQLite history.
hover <target>  Move the mouse over a target without clicking.
install  Install or inspect the managed Chrome for Testing build.
mcp  Serve the browser tool on standard input and output.
media [<op>]  Inspect or control HTML5 video and audio elements.
network clear  Discard retained network records.
network har  Export the tab's recorded requests as HAR 1.2.
network list  List retained HTTP requests, optionally filtering by status and URL.
open <url>  Navigate to a URL, opening a missing automation session.
pdf  Print a page as PDF.
permissions geolocation  Override or clear geolocation coordinates.
permissions grant <permissions>...  Grant CDP browser permissions for an origin.
permissions reset  Reset granted permissions and geolocation overrides.
portal  Open a foreground window for a person to resolve a gate in a running automation session.
press <key>  Press a key combination, optionally on a target.
read  Read structured Reader and Semantic JSON with @eN refs and media state.
record start  Start recording replayable automation actions.
record status  Inspect the current recording.
record stop  Finish recording to a JSON file.
reload  Reload the tab.
remote --help  Show phone bridge usage.
remote -h  Show phone bridge usage.
remote devices  List paired phones.
remote help  Show phone bridge usage.
remote pair  Pair a phone with this Mac.
remote revoke <id>  Revoke a paired device.
remote serve  Run a bridge for paired phones.
replay <path>  Run the actions in a recording against this session.
request-human  Ask a person to handle a gate.
route add <pattern>  Intercept matching requests in this tab
route clear  Remove all interception rules in this tab.
route list  List interception rules in order.
route remove <id>  Remove one interception rule by ID.
schema  Print the command and JSON-RPC schema.
screenshot  Capture a PNG of the viewport or full page.
scroll [<target>]  Turn the wheel at a target, a point or the viewport center.
select <target> <values>...  Choose one or more HTML select options by value, label or text.
session close  Close a session.
session list  List running or crashed Chromium sessions.
session open  Start or reuse an automation session.
session relaunch  Restart an owned browser with optional mode change.
session resume [<id>]  Restore a journaled session with a named profile.
snapshot  Read an accessibility snapshot and @eN element or @fN frame refs.
status  Report the browser write queue and holders.
storage clear  Clear this origin's selected Web Storage area.
storage delete <key>  Remove one Web Storage key.
storage get <key>  Read a Web Storage value.
storage list  List Web Storage keys and values for the origin.
storage set <key> <value>  Set a Web Storage value.
tab close [<tab>]  Close a tab.
tab list  List automation tabs.
tab new [<url>]  Create a tab, optionally loading a URL.
tab switch <tab>  Select a tab from tab list.
takeover  Take control as a person.
trace start  Start a Chromium performance trace.
trace stop  Stop tracing and write a JSON artifact.
transcript  Extract timed captions and chapters for the active media.
tui [<url>]  Open the interactive terminal browser for a person.
type <target> <text>  Type into the target without clearing first.
upload <target> <files>...  Set files on a file input without the native chooser.
wait [<target>]  Wait for page conditions, a completed download or handback.
```
