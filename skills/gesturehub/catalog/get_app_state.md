# get_app_state

Reads the front window of a Mac app: numbered elements, and a picture if you ask for it.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## get_app_state: Read the front window of a Mac app as numbered elements, with a picture when you ask for one
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; approval: the person allows each app once for each session, or for always; permission: Screen Recording, only for screenshot true
Changes: starts the app in the background when it is not running. Gives numbers for act; they stay the same while this window is in front, and a different window starts again at 0
The result proves: what accessibility says about one window: the open popover of a status item, else the focused, else the main, else the first window; and the status items of the app on the right of the menu bar. The titles of its menus, such as File, are there only when it has no window and no status items
Not checked: what the app draws without telling accessibility: it is missing in the tree, but it is in the picture. A longer text ends with …. Line breaks are shown as spaces. The value of a secure field is never read
Limits: elements in the tree: 1500; depth of the tree: 60; text of one title, description, value or placeholder: 160 characters; numbered boxes: 50; width of the picture, at most: 1280 pixels
  app: text; Name or bundle identifier. An app that is not running is started; required
  query: text, may be empty; Shows only elements whose line has this text, in any case. It does not find what comes after the 160 characters of a text. Such a read does not count as the check before a second try in the foreground
  screenshot: true or false; Adds a picture of the window. Needs the permission Screen Recording: without it a text comes instead of the picture. System Settings opens once for the person, not while another session holds the desktop focus; the text says which. That call can take up to 3 s longer; default false
  guides: true or false; Adds the place and size as @x,y w×h to the elements that have them, and numbered boxes for up to 50 of them on the picture and, with the plugin for Claude Code and not with the mode show=off, for a few seconds on the real window. The numbers are pixels of the picture, and without a picture points of the window, from its top left. act then gives the full tree. Status items have none; default false
  chain: text; The ID of your chain, to read while it holds the front. A read does not make it longer; begin: only act begins a chain. In the mode auto its first call needs receipt, expected and observed of a background try; the page of act has the table, act {"app":"Notes","chain":"begin","foreground":true,"receipt":"R","expected":"the next field has the focus","observed":"nothing changed","actions":[{"type":"press_key","key":"tab"}]}
  queue_seconds: number 0 to 120; seconds; Only for the question about a permission or the approval of the app: how long to wait when another session holds the desktop focus. While a call of another session runs in the same place, the call can wait up to 120 s more; that time is fixed; default 15; old spelling wait
Error accessibility_required: the permission Accessibility is missing. Ask the user to enable GestureHub in System Settings > Privacy & Security > Accessibility or pause. Check permission before resuming.
Error approval_denied: the person did not allow the app. Tell the user which task stopped. Do not retry, request approval again or use a workaround.
Error approval_timeout: nobody answered the question for 180 s. Tell the user which task stopped. Do not retry, request approval again or use a workaround.
Error protected_surface: the app is System Settings, Keychain Access, Passwords or another security surface of macOS. Only tutor may point at it. Ask the user to perform this step directly. Offer Tutor or pause. After confirmation, check the outcome outside the protected surface.
Error resource_busy: a call of another session on this app ran for more than 120 s, or a question to the person could not open because another session uses the desktop focus or waits for it. Wait for the current owner to finish. Check the target again before continuing.
Error refused: the app is Simulator, iPhone Mirroring or an iPhone, iPad, Apple Watch, Apple TV or Vision Pro. Use the tools for simulators and physical devices of GestureHub
Example: get_app_state {"app":"TextEdit"}
Example: get_app_state {"app":"com.apple.finder","query":"invoice","screenshot":true}
Command: none, MCP only

## get_app_state full_text (does not exist): Read the full text of a long document or field
Reason: each value in the tree ends after 160 characters. If the document is a file, read the file. Else click into the text, press cmd+a, and copy it with cmd+c in the foreground. The copy replaces what the clipboard had; pbpaste in a shell only reads it. In the mode auto a call as below comes first and gives a receipt; the page of act has the second one. A copy that was refused or did nothing leaves the old clipboard, so confirm that the copy worked before you read it with pbpaste
Nearest: act {"app":"TextEdit","actions":[{"type":"press_key","key":"cmd+c"}]}

## get_app_state choose_window (does not exist): Read or use a chosen window of an app that has several
Reason: get_app_state and act choose the window themselves: an open popover of a status item, else the focused, else the main, else the first window. The menu Window brings another one to the front of its app, which changes the order of the windows. tutor start can choose one by its title, only to point at it. For files in a folder use a shell
Nearest: act {"app":"Finder","actions":[{"type":"menu","path":["Window","Invoices"]}]}

## get_app_state whole_display (does not exist): Take a screenshot of the whole screen or display, or of several apps
Reason: a picture shows one window of one app. Read each app by itself
Nearest: get_app_state {"app":"Finder","screenshot":true}

## get_app_state list_apps (does not exist): List the running or installed apps, or all open windows
Reason: every call takes one app by its name. A name that no app has gives an error with the names of the running apps that have an icon in the Dock. In a shell, osascript or lsappinfo list lists them
Nearest: get_app_state {"app":"Finder"}

## get_app_state video (does not exist): Record a video of a Mac app or of the screen of the Mac
Reason: the Mac tools take still pictures of one window. In a shell, screencapture -v <file.mov> records the screen; ask the person first. gesturectl record is for a simulator
Nearest: get_app_state {"app":"Finder","screenshot":true}

## get_app_state compare_pictures (does not exist): Compare a window with a saved picture, read text in a picture or check the accessibility of a Mac app
Reason: inspect compare, inspect ocr and inspect audit work on a simulator only. Ask for a picture with screenshot true and look at it. The tree has titles, descriptions and values, not all that VoiceOver reads
Nearest: get_app_state {"app":"Finder","screenshot":true}

## get_app_state app_diagnostics (does not exist): Read logs, crash reports, network requests, CPU or memory of a Mac app
Reason: the Mac tools see only windows. In a shell, log show --last 5m --predicate 'process == "<name>"' reads logs, sample <pid> shows where a process spends its time, and ps its CPU and memory. Crash reports are in ~/Library/Logs/DiagnosticReports
Nearest: get_app_state {"app":"Activity Monitor"}
