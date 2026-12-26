# input

Buttons, text, keyboards, rotation, Face ID, hinge, crown and TV remote of a leased simulator. After rotation, gestures still use the portrait screen.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## input button: Press a hardware button: home, lock, volume, Siri
Not to be confused with input control, which is for the crown and the side and action buttons of an Apple Watch, the action button and camera control of an iPhone, and the TV remote
Needs lease: the token of device acquire
The result proves: it was delivered; not that the app reacted
home twice, one call right after the other, opens the app switcher
  token: text; from device acquire; required
  button: one of home, lock, side, siri, volumeUp, volumeDown, applePay; The button to press; required
  hold: number 0.05 to 3600; seconds; Time it stays down; default 0.1
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"button","token":"T","button":"home"}
Command: gesturectl button <button> [--hold <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: press_button (gesturectl mcp --legacy-tools)

## input control: Fold a hinge, turn a crown, press a side or action button, use the TV remote or a Watch gesture
Not to be confused with input button, which presses the buttons of an iPhone or iPad: home, lock, volume, Siri
Needs lease: the token of device acquire
The result proves: it was delivered
For a hinge, source motion is a reading, and last_command is the last position that was sent. A read that finds neither is an error. After a move, effect verified means a reading within 10 degrees of the target
  control: one of hinge, crown, crown_press, side_button, action_button, camera_control, remote, double_tap, wrist_flick; required; old spelling doubletap for double_tap, wristflick for wrist_flick
  token: text; from device acquire; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
  With control hinge: Fold or unfold an iPhone Duo. Without angle_degrees and posture the call reads the angle. A cancelled movement still goes to its end; then the error says that it was sent
    angle_degrees: number 0 to 180; degrees; 0 is closed, 180 is open; not with posture; old spelling value
    posture: one of closed, book, open; A named angle: closed 0, book 100, open 180 degrees
    Needs state: a foldable device, such as iPhone Duo
  With control crown: Turn the crown of an Apple Watch or an Apple Vision Pro
    steps: whole number -120000 to 120000, not 0; Negative turns down; required; old spelling value
    Needs device family: Apple Watch, Apple Vision Pro
  With control crown_press: Press the crown
    hold: number 0.05 to 3600; seconds; Time it stays down; default 0.1
    Needs device family: Apple Watch, Apple Vision Pro
  With control side_button: Press the side button of an Apple Watch
    hold: number 0.05 to 3600; seconds; Time it stays down; default 0.1
    Needs device family: Apple Watch
  With control action_button: Press the action button of an iPhone or an Apple Watch Ultra
    hold: number 0.05 to 3600; seconds; Time it stays down; default 0.1
    Needs state: a device with this button
  With control camera_control: Press the camera control of an iPhone
    Needs state: a device with this button
  With control remote: Press a button of the Apple TV remote
    remote: one of up, down, left, right, select, back, playPause, home; required; old spelling button
    Needs device family: Apple TV
  With control double_tap: Apple Watch: tap two fingers together. It also sends Space
    Needs device family: Apple Watch
  With control wrist_flick: Apple Watch: flick the wrist. It also sends Escape
    Needs device family: Apple Watch
Example: input {"action":"control","token":"T","control":"hinge","angle_degrees":90}
Example: input {"action":"control","token":"T","control":"crown","steps":-3}
Example: input {"action":"control","token":"T","control":"remote","remote":"select"}
Command: gesturectl hinge <position> [--duration <value>]
Command: gesturectl crown [<steps>]
Command: gesturectl crown-press [--hold <value>]
Command: gesturectl side-button [--hold <value>]
Command: gesturectl action-button [--hold <value>]
Command: gesturectl camera-control
Command: gesturectl remote <button>
Command: gesturectl watch-gesture doubletap
Command: gesturectl watch-gesture wristflick
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: device_control (gesturectl mcp --legacy-tools)

## input type: Type text into the focused field
Needs lease: the token of device acquire
Changes: pasted text replaces the pasteboard of the simulator. The input language changes while it types, and goes back at the end when the first one is known; otherwise the new one stays
The result proves: it was delivered; not that the app reacted
Not checked: whether a field has the focus. Tap it first
  token: text; from device acquire; required
  text: text; required
  method: one of auto, keys; auto types Latin letters, digits and signs as keys and pastes the rest; keys also types Hangul as keys of the 2-set layout (Dubeolsik), to test the input method. Keys need a keyboard of the device for their letters, Latin or ko_KR; add a missing one first; default auto; old spelling mode
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"type","token":"T","text":"hello"}
Command: gesturectl type <text...> [--keys]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: type_text (gesturectl mcp --legacy-tools)

## input keyboard_status: Read the input language and the keyboards of the device
Needs lease: the token of device acquire
  token: text; from device acquire; required
Example: input {"action":"keyboard_status","token":"T"}
Command: gesturectl keyboard status
Command: gesturectl keyboard
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: keyboard_status (gesturectl mcp --legacy-tools)

## input hardware_keyboard: Connect or disconnect the hardware keyboard, which hides or shows the software one
Needs lease: the token of device acquire
The result proves: it was delivered; not that the app reacted
  token: text; from device acquire; required
  connected: true or false; A connected one hides the software keyboard; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"hardware_keyboard","token":"T","connected":false}
Command: gesturectl keyboard hardware [<connected: on|off>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: set_hardware_keyboard (gesturectl mcp --legacy-tools)

## input toggle_keyboard: Show or hide the software keyboard
Needs lease: the token of device acquire
The result proves: it was delivered; not that the app reacted
Not checked: whether it is shown or hidden now
  token: text; from device acquire; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"toggle_keyboard","token":"T"}
Command: gesturectl keyboard toggle
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: toggle_software_keyboard (gesturectl mcp --legacy-tools)

## input input_language: Change the input language to one of the keyboards of the device
Needs lease: the token of device acquire
The result proves: the change was sent. The call waits about 1 s, because apps take it late
Not checked: the language of the focused field
  token: text; from device acquire; required
  language: text; ko, en, ja, a mode such as ko_KR, or the identifier of a keyboard of the device, but not emoji. One that is not there is an error; add it first; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"input_language","token":"T","language":"ko"}
Command: gesturectl keyboard language <language>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: set_input_language (gesturectl mcp --legacy-tools)

## input add_keyboard: Add a keyboard to the device
Needs lease: the token of device acquire
The result proves: on MCP effect verified: the setting of the device lists the keyboard
Not checked: whether iOS has a keyboard of that name
  token: text; from device acquire; required
  keyboard: text; Such as ko_KR or ja_JP-Romaji; gesturectl keyboard catalog lists common ones; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"add_keyboard","token":"T","keyboard":"ko_KR"}
Command: gesturectl keyboard add <keyboard>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: add_keyboard (gesturectl mcp --legacy-tools)

## input orientation: Rotate the device
Needs lease: the token of device acquire
Changes: the app rotates only when it allows this orientation. x and y of every gesture, the direction of a swipe and the edge of a swipe from an edge stay those of the portrait screen
The result proves: on MCP effect verified: the display shows the new orientation. sent: it could not be read, or it did not change
Not checked: that the app turned
  token: text; from device acquire; required
  orientation: one of portrait, landscapeLeft, landscapeRight, portraitUpsideDown; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"orientation","token":"T","orientation":"landscapeLeft"}
Command: gesturectl orientation <orientation>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)
Old names: set_orientation (gesturectl mcp --legacy-tools)

## input shake: Shake the device
Needs lease: the token of device acquire
The result proves: it was delivered; not that the app reacted
  token: text; from device acquire; required
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"shake","token":"T"}
Command: gesturectl shake
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## input biometric: Answer Face ID, Touch ID or Optic ID, or enroll the device
Needs lease: the token of device acquire
The result proves: the event was sent; not that an app was asking for it
  token: text; from device acquire; required
  event: one of enroll, unenroll, match, nomatch; match lets the person in, nomatch refuses; required; when match, needs sensor; when nomatch, needs sensor; old spelling mode, text
  sensor: one of face, touch, optic; For match and nomatch: touch sends only Touch ID; face and optic send Face ID and Touch ID; not with event = enroll, because it is about the device, not about one sensor; not with event = unenroll, because it is about the device, not about one sensor; old spelling keyboard
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"biometric","token":"T","event":"enroll"}
Example: input {"action":"biometric","token":"T","event":"match","sensor":"face"}
Command: gesturectl biometric <event> [--kind <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## input trackpad: Let the simulator capture the pointer of the Mac, and switch AssistiveTouch for it
Needs lease: the token of device acquire
Changes: only two settings: pointer capture of Simulator on this Mac, for every device, and the mouse switch of AssistiveTouch on this device
The result proves: both settings were written
  token: text; from device acquire; required
  enabled: true or false; required; old spelling connected
  describe: true or false; Adds the accessibility tree 0.25 s after the action: what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, when more than 40% changed, or when the changes are not shorter; default false
Example: input {"action":"trackpad","token":"T","enabled":true}
Command: gesturectl trackpad <enabled: on|off>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --owner <value> (Name of the agent, or GESTUREHUB_AGENT), --json (The result as JSON, where the command has one), --no-app (Does not start GestureHub), --apple-encoder (Touches of one or two fingers in the form of SimulatorKit), --dump (Prints the last touch or Vision message that was sent)

## input pointer_hover (does not exist): Hover a pointer, mouse or cursor over an element
Reason: the simulator tools send touches, which have no hover. On an iPhone or iPad a tap or a drag comes closest; on Apple Vision Pro gesture vision_hover shows the highlight
Nearest: gesture {"action":"tap","token":"T","x":0.5,"y":0.5}

## input clipboard (does not exist): Read, set, copy or paste the clipboard
Reason: no action reads the pasteboard of the simulator, and input type only replaces it when it pastes. Outside GestureHub, xcrun simctl pbpaste <udid> reads it and xcrun simctl pbcopy <udid> sets it
Nearest: input {"action":"type","token":"T","text":"hello"}

## input key_shortcut (does not exist): Press a keyboard shortcut with Command, Control or Option on a simulator
Reason: gesturectl hid presses one key, and input type only types text. Use the menu of the app or a gesture. A person can press shortcuts with Control or Option, not Command, on the keyboard of the Mac in the window of GestureHub. For a Mac app act has press_key, for a page browser key
Nearest: gesturectl hid 7 40

## input clear_text (does not exist): Clear a text field or replace its text on a simulator or a real device
Reason: input type and physical type only add text. Tap the clear button of the field when inspect describe shows one, or press Backspace once for each character with gesturectl hid 7 42. A person can replace the text of a field on a simulator in the accessibility tab of GestureHub. act set_value and browser fill replace text on the Mac and in a page
Nearest: gesturectl hid 7 42
