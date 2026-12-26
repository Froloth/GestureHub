# gesture

Touches on a leased simulator: tap, swipe, drag, pinch, rotate; eyes, hands and head on Apple Vision Pro. Screen fractions use the portrait screen.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## gesture tap: Touch a point or an element, once or repeatedly, including a double tap
Not to be confused with inspect ax_action, which presses an element without a touch, also outside the screen
Needs lease: the token of device acquire
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad, Apple Watch. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_tap and vision_drag
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the portrait screen, not pixels
  y: number 0 to 1; fraction 0-1 of the portrait screen, not pixels
  target: object; An element of the accessibility tree. All fields that are given must match, and a match wholly on the screen is taken before one partly visible
    label: text
    identifier: text
    value: text
    role: text; With or without AX, such as Button
    text: text; In label, identifier or value
    index: whole number 0 to 100000; The number in the tree of elements, which has at most 600
    exact: true or false; Whole text instead of a part. Case never counts; default false
    At least one of: label, identifier, value, role, text, index
  fingers: whole number 1 to 10; More than 1 is made for iPhone, iPad; default 1; not with target
  taps: whole number 1 to 20; 2 is a double tap; default 1; not with target
  seconds: number 0 to 3600; seconds; Time on the screen; default 0.06; not with target
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
  Exactly one of: x and y, or target
Example: gesture {"action":"tap","token":"T","target":{"label":"Continue"},"describe":true}
Example: gesture {"action":"tap","token":"T","x":0.5,"y":0.9}
Command: gesturectl tap <x> <y> [--fingers <value>] [--taps <value>] [--spacing <value>]
Command: gesturectl ax tap (--label <value> | --identifier <value> | --value <value> | --role <value> | --text <value> | --index <value>)... [--exact] [--timeout <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: tap (gesturectl mcp --legacy-tools)

## gesture long_press: Touch a point and hold
Needs lease: the token of device acquire
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad, Apple Watch. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_tap and vision_drag
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; required
  y: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; required
  seconds: number 0 to 3600; seconds; Time on the screen; default 1
  fingers: whole number 1 to 10; More than 1 is made for iPhone, iPad; default 1
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"long_press","token":"T","x":0.5,"y":0.4,"seconds":1.5}
Command: gesturectl longpress <x> <y> [--duration <value>] [--fingers <value>] [--spacing <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: long_press (gesturectl mcp --legacy-tools)

## gesture drag: Move fingers from one point to another
Needs lease: the token of device acquire
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad, Apple Watch. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_tap and vision_drag
Limits: rest at the end, so that a list does not go on by itself: 0.15 s
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Start; required; old spelling x1
  y: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Start; required; old spelling y1
  x2: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; End; required
  y2: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; End; required
  fingers: whole number 1 to 10; More than 1 is made for iPhone, iPad; default 1
  seconds: number 0 to 3600; seconds; Time of the movement; default 0.6
  hold_before_move: number 0 to 3600; seconds; Holds first, which picks up an item; default 0
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"drag","token":"T","x":0.5,"y":0.7,"x2":0.5,"y2":0.3}
Example: gesture {"action":"drag","token":"T","x":0.3,"y":0.4,"x2":0.7,"y2":0.6,"hold_before_move":0.8}
Command: gesturectl drag <x1> <y1> <x2> <y2> [--fingers <value>] [--duration <value>] [--hold <value>] [--spacing <value>] [--easing <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: drag (gesturectl mcp --legacy-tools)

## gesture swipe: Flick in a direction, to scroll or turn a page
Needs lease: the token of device acquire
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad, Apple Watch. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_tap and vision_drag
  token: text; from device acquire; required
  direction: one of up, down, left, right; Where the finger moves on the portrait screen, also after a rotation. up shows what is further down; required
  x: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Middle of the path, not its start; default 0.5
  y: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Middle of the path, not its start; default 0.5
  distance: number at least 0; fraction of the screen width; Length of the path, also up and down; default 0.5
  fingers: whole number 1 to 10; More than 1 is made for iPhone, iPad; default 1
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
  Together: x, y
Example: gesture {"action":"swipe","token":"T","direction":"up"}
Command: gesturectl swipe <direction> [--at <value> <value>] [--distance <value>] [--fingers <value>] [--duration <value>] [--spacing <value>] [--easing <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: swipe (gesturectl mcp --legacy-tools)

## gesture pinch: Pinch to zoom
Needs lease: the token of device acquire
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_zoom
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Middle; required
  y: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Middle; required
  from: number at least 0; distance of each finger from the middle, fraction of the screen width; At the start; required
  to: number at least 0; distance of each finger from the middle, fraction of the screen width; At the end. Larger than from zooms in; required
  fingers: whole number 2 to 10; default 2
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"pinch","token":"T","x":0.5,"y":0.5,"from":0.08,"to":0.28}
Command: gesturectl pinch <x> <y> [--from <value>] [--to <value>] [--fingers <value>] [--duration <value>] [--easing <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: pinch (gesturectl mcp --legacy-tools)

## gesture rotate: Turn two fingers
Needs lease: the token of device acquire
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_zoom
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Middle; required
  y: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; Middle; required
  degrees: number; degrees; Positive is clockwise; required
  fingers: whole number 2 to 10; default 2
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"rotate","token":"T","x":0.5,"y":0.5,"degrees":90}
Command: gesturectl rotate <x> <y> [--degrees <value>] [--fingers <value>] [--radius <value>] [--duration <value>] [--easing <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: rotate_gesture (gesturectl mcp --legacy-tools)

## gesture edge_swipe: Swipe in from an edge of the screen: home, Notification Center, back
Needs lease: the token of device acquire
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad, Apple Watch. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_tap and vision_drag. The app switcher does not open this way: use input button home twice. On an iPhone or iPad a person can click 앱 전환기 in the device tab of GestureHub
  token: text; from device acquire; required
  edge: one of top, bottom, left, right; Where the finger starts on the portrait screen, also after a rotation; required
  at: number 0 to 1; fraction of the edge; Place along the edge, from the left or the top; default 0.5
  distance: number at least 0; fraction of the screen width; Length of the path, also up and down; default 0.45
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"edge_swipe","token":"T","edge":"bottom"}
Command: gesturectl edge <edge> [--at <value>] [--distance <value>] [--duration <value>] [--easing <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: edge_swipe (gesturectl mcp --legacy-tools)

## gesture touch: Send one state of the fingers, to build a path that no other action has
Needs lease: the token of device acquire
Changes: the fingers stay on the screen until ended
The result proves: the touches were delivered; not that the app reacted. Use describe true or inspect wait
Made for iPhone, iPad, Apple Watch. Apple TV: input control with control remote. Apple Vision Pro: gesture vision_tap and vision_drag
  token: text; from device acquire; required
  phase: one of began, moved, ended; began, then moved, then ended; required
  points: list of object, 1 to 10 items; One for each finger. More than 1 is made for iPhone, iPad; required
    x: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; required
    y: number 0 to 1; fraction 0-1 of the portrait screen, not pixels; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"touch","token":"T","phase":"began","points":[{"x":0.4,"y":0.5},{"x":0.6,"y":0.5}]}
Command: gesturectl touch <phase> <x,y>... [--edge-raw <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: touch (gesturectl mcp --legacy-tools)

## gesture vision_tap: On Apple Vision Pro, look at a point and pinch once
Needs lease: the token of device acquire; device family: Apple Vision Pro
The result proves: the look and the hands were delivered; not that the app reacted
Limits: look before a pinch: 0.3 s
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; required
  y: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; required
  seconds: number 0.03 to 3600; seconds; Time of the pinch; 0.5 and more is a long press; default 0.1
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"vision_tap","token":"T","x":0.5,"y":0.5}
Command: gesturectl vision tap <x> <y> [--hold <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesture vision_drag: On Apple Vision Pro, look at a point, pinch and move the hand: windows, objects, lists
Needs lease: the token of device acquire; device family: Apple Vision Pro
The result proves: the look and the hands were delivered; not that the app reacted
Limits: look before a pinch: 0.3 s
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; Start; required; old spelling x1
  y: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; Start; required; old spelling y1
  x2: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; End; required
  y2: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; End; required
  scroll: true or false; true moves the hand so that a list follows; false so that a window or object does; default false
  seconds: number 0 to 3600; seconds; Time of the movement; default 0.5
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"vision_drag","token":"T","x":0.5,"y":0.7,"x2":0.5,"y2":0.4,"scroll":true}
Command: gesturectl vision drag <x1> <y1> <x2> <y2> [--scroll] [--duration <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesture vision_zoom: On Apple Vision Pro, pinch with both hands to zoom
Needs lease: the token of device acquire; device family: Apple Vision Pro
The result proves: the look and the hands were delivered; not that the app reacted
Not checked: two-hand rotation on Vision Pro is not confirmed
Limits: look before a pinch: 0.3 s
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; required
  y: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; required
  scale: number at least 0.05; factor; 2 doubles the size; required
  degrees: number; degrees; Turns the hands too, positive is clockwise. Not confirmed: no test has shown that an app turns with it; default 0
  seconds: number 0 to 3600; seconds; Time of the movement; default 0.6
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"vision_zoom","token":"T","x":0.5,"y":0.5,"scale":1.5}
Command: gesturectl vision zoom <x> <y> <scale> [<degrees>] [--duration <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesture vision_hover: On Apple Vision Pro, look at a point without a pinch, to show the highlight
Needs lease: the token of device acquire; device family: Apple Vision Pro
The result proves: the look and the hands were delivered; not that the app reacted
  token: text; from device acquire; required
  x: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; required
  y: number 0 to 1; fraction 0-1 of the view, from the top left, not pixels; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: gesture {"action":"vision_hover","token":"T","x":0.5,"y":0.5}
Command: gesturectl vision hover <x> <y>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesture vision_camera: On Apple Vision Pro, move or turn the head in the room
Needs lease: the token of device acquire; device family: Apple Vision Pro
Changes: a pose that was sent stays until the next one, also in the next session
The result proves: the pose was delivered
Not checked: the pose of the device cannot be read
Limits: pitch after turn and orbit, up and down: 85 degrees
  op: one of show, reset, set, move, turn, orbit; default show
  token: text; from device acquire; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
  With op show: Gives the last pose that was sent, not one that was read from the device
  With op reset: Back to the starting pose
  With op set: A place and a direction in the room
    right_m: number; meters; From the starting place. Negative is left; required; old spelling x
    up_m: number; meters; From the starting place. Negative is down; required; old spelling y
    forward_m: number; meters; From the starting place. Negative is back. The old z and the z of the command have the other sign; required; old spelling z
    degrees: number; degrees; Positive looks to the left; required
    pitch: number; degrees; Positive looks up; required
  With op move: A step, seen from the head and level with the floor
    right_m: number; meters; Negative is left; default 0; old spelling x
    up_m: number; meters; Negative is down; default 0; old spelling y
    forward_m: number; meters; Negative is back; default 0; old spelling z
    At least one of: right_m, up_m, forward_m
  With op turn: Turn the head in place
    degrees: number; degrees; Positive looks to the left; default 0
    pitch: number; degrees; Positive looks up; default 0
    At least one of: degrees, pitch
  With op orbit: Go around the point ahead and keep looking at it
    degrees: number; degrees; Positive goes to the right; default 0
    pitch: number; degrees; Positive goes up and looks down; default 0
    distance: number at least 0.1; meters; To the point ahead; default 1.5
    At least one of: degrees, pitch
Example: gesture {"action":"vision_camera","token":"T"}
Example: gesture {"action":"vision_camera","token":"T","op":"move","forward_m":0.5}
Example: gesture {"action":"vision_camera","token":"T","op":"turn","degrees":-30}
Command: gesturectl vision camera show
Command: gesturectl vision camera
Command: gesturectl vision camera reset
Command: gesturectl vision camera set <right_m> <up_m> <z> [<degrees>] [<pitch>]
Command: gesturectl vision camera move [<right_m>] [<up_m>] [<forward_m>]
Command: gesturectl vision camera turn [<degrees>] [<pitch>]
Command: gesturectl vision camera orbit [<degrees>] [<pitch>] [--distance <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## gesture pinch_rotate (does not exist): Pinch and rotate in one movement
Reason: gesture pinch and gesture rotate are two calls. A gesture step of kind pinchRotate in a scenario file does both at once; help {"tool":"scenario_file"} has the format. A person can run 핀치·회전 in the gesture tab of GestureHub
Nearest: app {"action":"scenario","token":"T","path":"/tmp/pinch-rotate.json"}

## gesture record_touches (does not exist): Record what a person does on the screen and play it again
Reason: no action records touches. A person can record touches on a simulator in the window of GestureHub (⇧⌘R) and save them as a scenario file, which app scenario plays. gesturectl record records only a video. browserctl record saves the commands of a chromium session
Nearest: app {"action":"scenario","token":"T","path":"/tmp/demo.json"}
