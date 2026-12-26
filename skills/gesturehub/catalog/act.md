# act

Operates a Mac app with clicks, text, keys, menus, scrolling and dragging, in the background when possible.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## act: Operate a Mac app: click, type, press keys, scroll, choose menu items, drag. In the background unless you ask for the foreground or the person chose that mode
Not to be confused with tutor start, which shows the person what to do and operates nothing
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; approval: the person allows each app once for each session, or for always; permission: Screen Recording, only for screenshot true
Changes: what the actions change in the app. In the background the pointer and the keyboard of the person stay as they are. An app that comes to the front all the same is put back; the answer says when that failed
The result proves: that every action was handed to the app, not what the app did with it. (verified) after set_value or select_text says that it was read back and is right; without it the value or the selection is not confirmed and can be different. When a foreground action put another window of the app in front or closed its last one, the answer names the window that is in front now, or says that there is none: read the app before the next action. After an error: completed, skipped and failedStep. See help {"tool":"mac_result"}
Not checked: whether the app did what you want. Compare the tree or the picture in the answer with your aim before you go on. Never send the actions again only because nothing confirms them
Any key (also Esc), click, scroll or pointer move of the person, and another app in front, stop input in the foreground. Tell the person before you use it
What a call needs for the foreground, by the mode (mac-cu --mode). auto is the default:
  auto, first call of all: neither foreground nor chain
  auto, second try: foreground true + receipt + expected + observed, and the same single action. Before it, get_app_state without query
  auto, first call of a chain: the same as the second try, plus chain begin
  auto or foreground, next calls of the chain: only chain with its ID, any actions
  foreground, single call: nothing
  foreground, first call of a chain: only chain begin
  background, every call: foreground true and chain are refused
Limits: text of one title, description, value or placeholder in the tree: 160 characters
Rule: end takes the ID of the chain, not begin. The names in key are checked before the first action
  app: text; Name or bundle identifier. An app that is not running is started; required
  actions: list of object, at least 1 items; Done in this order. The first failure stops the rest
    type: one of click, set_value, type_text, press_key, select_text, scroll, perform, menu, click_at, drag, wait; required
    With type click: Press an element by its accessibility action, or select its row. With count 2 and the left button, and for an element that has no such action or refuses it, mouse events go to its middle. They are refused when it is scrolled out of view: scroll its area first. When the app does not answer the action in time, the answer says sent, and no other way of clicking is tried. The next actions still run. Read the window before you click again
      element: whole number at least 0; Its number in the latest tree of this app; required
      count: whole number at least 1; 2 is a double click with the left button; default 1
      button: one of left, right; right opens the context menu; default left
    With type set_value: Replace the whole value of a field at once. In the background it is read back where the app allows it: the old value still there is an error, another value is only reported and the next action goes on
      element: whole number at least 0; Its number in the latest tree of this app; required
      text: text, may be empty; required
    With type type_text: Type into the field that has the keyboard focus, key by key. Click or select the field first
      text: text, may be empty; A line break is the key Return; required
    With type press_key: Press one key, alone or with modifiers. Behind another app macOS turns off Copy, Paste, Save and others. When a menu says so and the focus is not in a web page, nothing is sent; in auto, with a receipt, error foreground_readback_required. Else only the sending is known
      key: text; One character, or one of: f1, f2, f3, f4, f5, f6, f7, f8, f9, up, end, esc, f10, f11, f12, tab, down, home, left, enter, right, space, delete, escape, pageup, return, pagedown, backspace, forwarddelete. In front of it, with +, any of: alt, cmd, command, control, ctrl, fn, opt, option, shift. For example cmd+shift+s. delete is the key Backspace, forwarddelete deletes to the right. Capitals of the names do not count; required
    With type select_text: Select the first place in a field that has this text. It is read back where the app allows it, and another selection is an error
      element: whole number at least 0; Its number in the latest tree of this app; required
      text: text; Capitals count; required
    With type scroll: Scroll the area around an element. When it has a scroll bar and all is visible, that is an error. At its end there is none: the answer has the same number twice, or says only that a wheel event was sent
      element: whole number at least 0; Its number in the latest tree of this app; required
      direction: one of up, down, left, right; down shows what is further down; default down
      pages: number at least 0.1; visible heights or widths of the area; How far. Without a usable scroll bar the size of the element counts; default 1
    With type perform: Do any accessibility action of an element
      element: whole number at least 0; Its number in the latest tree of this app; required
      action: text; Its name in the brackets [ ] of the tree, with or without AX, such as Increment. Every element may also have ShowMenu and ScrollToVisible, which the tree does not show; required
    With type menu: Choose an item of the menu bar, without a click on the screen. An item that says it is off is an error
      path: list of text, at least 1 items; Titles in the language of the app, from the menu bar down. Whole titles with their …, in any case; required
    With type click_at: Click a place in the front window with mouse events. Places are pixels of the latest picture of this window. Without one, or after a later answer with guides and no picture, they are points of the window
      x_px: number at least 0; pixels or points from the top left; required; old spelling x
      y_px: number at least 0; pixels or points from the top left; required; old spelling y
      count: whole number at least 1; 2 is a double click with the left button; default 1
      button: one of left, right; right opens the context menu; default left
      capture_id: text; From the answer with the picture of the place. The action is refused when the window moved, changed its size, is another one, or was read or used again. New content alone is not noticed
    With type drag: Drag with the left button in 10 quick steps, without a hold and without modifier keys. Both places are in the same front window, and they count as in click_at
      x_px: number at least 0; pixels or points from the top left; required; old spelling x
      y_px: number at least 0; pixels or points from the top left; required; old spelling y
      to_x_px: number at least 0; pixels or points from the top left; required; old spelling to_x
      to_y_px: number at least 0; pixels or points from the top left; required; old spelling to_y
      capture_id: text; As in click_at
    With type wait: Rest for a fixed time. It does not look for anything
      seconds: number 0 to 10; seconds; default 1
  queue_seconds: number 0 to 120; seconds; How long to wait for each, the app and the desktop focus, when another session holds it. While a call of another session runs in the same place, the call can wait up to 120 s more; that time is fixed; default 15; old spelling wait
  foreground: true or false; Brings the app to the front for the actions and then puts the app before it back. When a click on a status item, outside of a chain, opens its popover, that popover keeps the desktop focus until it closes: the next act calls on this app need no foreground, receipt or chain, the same is refused meanwhile as during a chain, and end cannot end it; default false
  receipt: text, may be empty; From the answer to the background action, in the mode auto, when one single action gave no error, or its command was only off behind another app: with element, on a status item or an enabled element of the front window; press_key and type_text with the keyboard focus in that window; click_at and drag on its elements, also disabled ones; menu while the app has a window. wait gives none. Good once, for 30 s from the start of the action, until your next act on this app or an action of another session on it; a refusal before that does not count. When it is gone, never repeat input to get a new one; needs foreground = true
  expected: text, may be empty; What the action should have done; needs foreground = true
  observed: text, may be empty; What the read showed instead. It must differ from expected; needs foreground = true
  chain: text; Keeps the app in front over several calls. begin starts it, and the answer has its ID in chain. Give that ID in the next calls, and end it with end. It ends 30 awake seconds (plus any in-flight call) after the last action that is not wait, and at once when an action fails, the input is cancelled, another window of the app comes to the front or its last one closes. While it lasts, approvals of other apps are refused, also yours; so are changes in a browser with the engine apple_events
  end: true or false; true ends the chain and puts the app before it back; default false; when true, needs chain; when true, not with actions; when true, not with tree; when true, not with screenshot; when true, not with guides; when true, not with goal
  tree: one of delta, full; delta answers with the changed lines when they are few; default delta
  screenshot: true or false; Adds a picture of the window. Without the permission Screen Recording a text comes instead, and System Settings can open once for the person; default false
  guides: true or false; As in get_app_state: @x,y w×h at the elements, in the unit of click_at, and numbered boxes on the picture. The answer has the full tree; default false
  goal: text, may be empty; One line about your aim. The person sees it in the mode show=steps, with the plugin for Claude Code
  At least one of: actions, end
Error stale_target: an element, the window or its place changed after the read, or the mouse would miss an element that is out of view. Read the window again with get_app_state and use its current numbers, capture_id and coordinates.
Error foreground_readback_required: foreground came without a read of the same window after the background action, or in auto a single press_key or menu is off behind another app, with a receipt. Read the same window with get_app_state without query. Check the prior effect before considering a reversible retry.
Error foreground_explanation_required: expected or observed is missing, or they are the same. Supply distinct expected and observed results only if the readback shows the action failed. Never invent a difference or repeat an uncertain action.
Error receipt_invalid: the receipt is missing, used, too old or not of this action. Check what happened in the intended window. Never repeat input just to obtain a receipt.
Error target_changed: the second try differs from the background action, or the app put another of its windows in front, or closed its last one, before the last action was done; the rest was not sent. Check what happened in the intended window. Never repeat input just to obtain a receipt.
Error authentication_required: a password field or a sign-in sheet has the focus or is the target. Ask the user to authenticate directly in the app. Offer Tutor or pause. Never request secrets in chat. After confirmation, check a non-sensitive success signal.
Error cancelled: the person took over, another app came to the front, it became unclear what has the focus, or the call itself was cancelled. An action that failed meanwhile has this reason too, and its text stays. Without the permission Input Monitoring for the app that runs the Mac tools only a change of the app or the window is seen, and a window that your own action opened or closed stops it too; the answer says when the permission is missing. Tell the user which task stopped. Do not retry, request approval again or use a workaround.
Error partial_execution: an action failed after an earlier one, or it, may have changed something. Check completed and uncertain effects before continuing. Never replay the batch.
Error accessibility_required: the permission Accessibility is missing. Ask the user to enable GestureHub in System Settings > Privacy & Security > Accessibility or pause. Check permission before resuming.
Error approval_denied: the person did not allow the app. Tell the user which task stopped. Do not retry, request approval again or use a workaround.
Error approval_timeout: nobody answered the question for 180 s. Tell the user which task stopped. Do not retry, request approval again or use a workaround.
Error protected_surface: the app is System Settings, Keychain Access, Passwords or another security surface of macOS. Only tutor may point at it. Or the target is the app that runs the Mac tools, or one of its windows that takes clicks lies above the place of a click, scroll or drag; get_app_state and tutor work on that app. Ask the user to perform this step directly. Offer Tutor or pause. After confirmation, check the outcome outside the protected surface.
Error resource_busy: another session holds the app, the browser or the desktop focus. Wait for the current owner to finish. Check the target again before continuing.
Error refused: the app is Simulator, iPhone Mirroring or an iPhone, iPad, Apple Watch, Apple TV or Vision Pro. Use the tools for simulators and physical devices of GestureHub
Example: act {"app":"TextEdit","actions":[{"type":"menu","path":["File","New"]}]}
Example: act {"app":"TextEdit","actions":[{"type":"click","element":12},{"type":"type_text","text":"Hello\n"}]}
Example: act {"app":"Preview","actions":[{"type":"drag","x_px":9,"y_px":8,"to_x_px":90,"to_y_px":8,"capture_id":"C"}]}
Command: none, MCP only

## act between_apps (does not exist): Drag something from one app or window and drop it on another
Reason: both ends of a drag must be in the same front window. Copy in the first app with cmd+c, and paste in the second one with cmd+v, each in the foreground, when an answer or a read confirms the copy; or use the open panel of the second app. In the mode auto a call as below comes first and gives a receipt; the page of act has the second one
Nearest: act {"app":"Mail","actions":[{"type":"press_key","key":"cmd+v"}]}

## act modifier_click (does not exist): Click or drag while a modifier key such as shift, cmd, option or ctrl is held
Reason: mouse events are sent without modifiers. To select a range, click the first row and then press shift+down for each further one; cmd+a in the foreground selects all; a context menu needs button right, not ctrl
Nearest: act {"app":"Finder","actions":[{"type":"click","element":4},{"type":"press_key","key":"shift+down"}]}

## act hold (does not exist): Hold a key or the mouse button for a time: a long press
Reason: a key and a button go down and up at once, and a drag starts without a rest. Look for the same command in the context menu or in the menu bar
Nearest: act {"app":"Finder","actions":[{"type":"click","element":4,"button":"right"}]}

## act hover (does not exist): Move the pointer over an element without a click, to hover
Reason: no action only moves the pointer. The names and descriptions of controls are in the tree, a tooltip is not
Nearest: get_app_state {"app":"Finder","query":"button"}

## act wait_for (does not exist): Wait until an element or a text of a Mac app appears, changes or goes away
Reason: the action wait only rests for a fixed time of at most 10 s. The answer has the tree after it: look there, and call again
Nearest: act {"app":"Finder","actions":[{"type":"wait","seconds":5}]}

## act clipboard (does not exist): Read or set the clipboard of the Mac
Reason: no tool reads or writes it. In a shell pbpaste only reads it and pbcopy replaces it. act can press cmd+c, which replaces it too, and cmd+v in an app in the foreground. In the mode auto a call as below comes first and gives a receipt; the page of act has the second one. A copy that was refused or did nothing leaves the old clipboard, so confirm that the copy worked before you read it with pbpaste
Nearest: act {"app":"TextEdit","actions":[{"type":"press_key","key":"cmd+c"}]}

## act audio (does not exist): Change the volume of the Mac, or record or hear its sound
Reason: no tool reads or changes sound. In a shell, osascript -e 'set volume output volume 30' sets the volume
Nearest: act {"app":"Music","actions":[{"type":"press_key","key":"space"}]}

## act open_file (does not exist): Open a file, a folder or a web address in a Mac app, or install or remove a Mac app
Reason: act starts an app that is not running, without a document and without arguments. In a shell, open -a <app> <file> opens a file, open <url> an address, and open -a <app> --args gives arguments. No tool installs or removes apps
Nearest: act {"app":"TextEdit","actions":[{"type":"press_key","key":"cmd+o"}]}

## act window_frame (does not exist): Move, resize, minimise, tile or maximise a window of a Mac app
Reason: no action sets the place or size of a window. The menu Window of most apps has Minimize, Zoom and the halves of the screen
Nearest: act {"app":"Finder","actions":[{"type":"menu","path":["Window","Zoom"]}]}

## act system_settings (does not exist): Change a setting of the Mac by its name: dark mode, brightness, Wi-Fi, Bluetooth, language, notifications, location
Reason: System Settings is protected. Ask the person to change the setting. tutor can point to it. app ui_appearance and app location are for a simulator
Nearest: tutor {"action":"start","app":"System Settings","steps":[{"title":"Review the setting"}]}

## act credentials (does not exist): Enter a password, a passcode or a code of two-factor sign-in, use Touch ID, or unlock or lock the Mac
Reason: act types nothing into password fields and refuses the sign-in sheets that it recognizes. Ask the person to do it; tutor start can show the place. Locking, sleep and restart of the Mac belong to the person too
Nearest: tutor {"action":"start","app":"System Settings","steps":[{"title":"Enter your password"}]}

## act contacts (does not exist): Add, import or edit a contact directly on the Mac
Reason: there is no contacts action. Inspect the Contacts app, then use act on its visible controls
Nearest: get_app_state {"app":"Contacts"}

## act certificate (does not exist): Install or trust a certificate on the Mac
Reason: Keychain Access is protected. Ask the person to review the certificate and handle any change of trust
Nearest: tutor {"action":"start","app":"Keychain Access","steps":[{"title":"Review the certificate"}]}

## act orientation (does not exist): Rotate the Mac screen to landscape or portrait
Reason: input orientation rotates a simulator. Ask the person to check Displays in System Settings for rotation options
Nearest: tutor {"action":"start","app":"System Settings","steps":[{"title":"Review the setting"}]}

## act trackpad_gestures (does not exist): Pinch, zoom, rotate or swipe with fingers on the trackpad of the Mac
Reason: act sends clicks, drags, the wheel and keys, and no gestures of a trackpad. Many apps zoom with cmd+= or in the menu View. gesture pinch is for a simulator
Nearest: act {"app":"Preview","actions":[{"type":"press_key","key":"cmd+="}]}

## act macro (does not exist): Record steps in a Mac app and play them again, or run a file of steps
Reason: the Mac tools keep no steps. One act call takes several actions. app scenario is for a simulator and browserctl replay for chromium. Outside GestureHub, osascript runs AppleScript
Nearest: act {"app":"Notes","actions":[{"type":"press_key","key":"cmd+n"},{"type":"wait","seconds":1}]}

## act system_ui (does not exist): Open Spotlight, Mission Control, the Dock, Launchpad, Control Center or Notification Center of the Mac
Reason: act works in the window or the status items of one app that you name, not in the surfaces of the system. To change the whole menu bar, use System Settings. app status_bar changes only a simulator
Nearest: get_app_state {"app":"Finder"}

## act app_conditions (does not exist): Send a push notification or a memory warning to a Mac app, fake its network answers, sensors or camera, or reset its data
Reason: app push, app net, app sensor_replay and app location work on a simulator. The Mac tools change nothing around an app. The files of a sandboxed app are in ~/Library/Containers; ask the person before you delete any
Nearest: get_app_state {"app":"Finder"}
