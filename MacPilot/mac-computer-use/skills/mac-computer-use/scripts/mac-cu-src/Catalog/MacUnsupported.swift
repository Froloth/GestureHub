#if canImport(HubCatalog)
import HubCatalog
#endif

/// What agents look for in the Mac tools and do not find. Each one was searched for in all areas and commands.
enum MacUnsupported: String, CaseIterable, Sendable {
    case fullText = "full_text"
    case chooseWindow = "choose_window"
    case wholeDisplay = "whole_display"
    case listApps = "list_apps"
    case betweenApps = "between_apps"
    case modifierClick = "modifier_click"
    case hold
    case hover
    case waitFor = "wait_for"
    case clipboard
    case shadowDOM = "shadow_dom"
    case video, audio
    case compare = "compare_pictures"
    case diagnostics = "app_diagnostics"
    case openFile = "open_file"
    case windowFrame = "window_frame"
    case settings = "system_settings"
    case credentials
    case contacts, certificate, orientation
    case trackpad = "trackpad_gestures"
    case macro
    case systemUI = "system_ui"
    case conditions = "app_conditions"

    var entry: Entry {
        switch self {
        case .fullText, .chooseWindow, .wholeDisplay, .listApps: reading
        case .contacts, .certificate, .orientation: system
        case .shadowDOM: Self.page
        case .video, .audio, .compare, .diagnostics: watching
        case .openFile, .windowFrame, .settings, .credentials, .trackpad, .macro, .systemUI, .conditions: operating
        default: acting
        }
    }

    // MARK: get_app_state

    private var reading: Entry {
        switch self {
        case .fullText: missing("get_app_state", "Read the full text of a long document or field", [
            "complete", "whole", "entire", "long", "all", "letter", "page", "pages", "contents", "document", "open",
            "truncated", "cut", "limit", "mac", "textedit", "single"
        ], because: """
            each value in the tree ends after \(MacLimits.treeText) characters. If the document is a file, read the \
            file. Else click into the text, press cmd+a, and copy it with cmd+c in the foreground. The copy replaces \
            what the clipboard had; pbpaste in a shell only reads it. \(Self.front). \(Self.pasted)
            """, nearest: Self.act("TextEdit", Self.press("cmd+c")))
            .with { $0.earlier = Earlier("""
                each value in the tree ends after \(MacLimits.treeText) characters. If the document is a file, read the \
                file. Else click into the text, select all and copy it with act, and read the clipboard with pbpaste in \
                a shell; that replaces what the clipboard had
                """, nearest: Self.act("TextEdit", Self.press("cmd+a"), Self.press("cmd+c"))) }
        case .chooseWindow: missing("get_app_state", "Read or use a chosen window of an app that has several", [
            "behind", "background", "other", "second", "title", "named", "name", "several", "two", "windows", "list",
            "pick", "select", "switch", "finder", "order", "specific", "mac", "one", "front"
        ], because: """
            get_app_state and act choose the window themselves: an open popover of a status item, else the focused, else the \
            main, else the first window. The menu Window brings another one to \
            the front of its app, which changes the order of the windows. tutor start can choose one by its title, \
            only to point at it. For files in a folder use a shell
            """, nearest: Self.act("Finder", #"{"type":"menu","path":["Window","Invoices"]}"#))
        case .wholeDisplay: missing("get_app_state", """
            Take a screenshot of the whole screen or display, or of several apps
            """, [
            "entire", "full", "desktop", "display", "monitor", "picture", "capture", "all", "mac"
        ], because: "a picture shows one window of one app. Read each app by itself", nearest: Self.picture)
        default: missing("get_app_state", "List the running or installed apps, or all open windows", [
            "running", "installed", "applications", "apps", "processes", "which", "open", "windows", "mac", "frontmost",
            "names"
        ], because: """
            every call takes one app by its name. A name that no app has gives an error with the names of the running \
            apps that have an icon in the Dock. In a shell, osascript or lsappinfo list lists them
            """, nearest: .call(Call("get_app_state", #"{"app":"Finder"}"#)))
        }
    }

    // MARK: act

    private var acting: Entry {
        switch self {
        case .betweenApps: missing("act", "Drag something from one app or window and drop it on another", [
            "drop", "between", "across", "onto", "other", "file", "attach", "attachment", "finder", "mail", "message",
            "window", "windows", "apps", "app", "move", "mouse", "mac"
        ], because: """
            both ends of a drag must be in the same front window. Copy in the first app with cmd+c, and paste in the \
            second one with cmd+v, each in the foreground, when an answer or a read confirms the copy; or use the open \
            panel of the second app. \(Self.front)
            """, nearest: Self.act("Mail", Self.press("cmd+v")))
            .with { $0.earlier = Earlier("""
                both ends of a drag must be in the same front window. Copy in the first app with cmd+c, and paste in \
                the second one with cmd+v; or use the open panel of the second app
                """, nearest: Self.act("Mail", Self.press("cmd+v"))) }
        case .modifierClick: missing("act", """
            Click or drag while a modifier key such as shift, cmd, option or ctrl is held
            """, [
            "modifier", "shift", "cmd", "command", "option", "alt", "ctrl", "control", "hold", "holding", "held",
            "down", "while", "several", "multiple", "items", "range", "mouse", "extend", "selection", "mac"
        ], because: """
            mouse events are sent without modifiers. To select a range, click the first row and then press shift+down \
            for each further one; cmd+a in the foreground selects all; a context menu needs button right, not ctrl
            """, nearest: Self.act("Finder", Self.click, Self.press("shift+down")))
            .with { $0.earlier = Earlier("""
                mouse events are sent without modifiers. To select a range, click the first row and then press \
                shift+down for each further one; cmd+a selects all; a context menu needs button right, not ctrl
                """, nearest: Self.act("Finder", Self.click, Self.press("shift+down"))) }
        case .hold: missing("act", "Hold a key or the mouse button for a time: a long press", [
            "long", "press", "keep", "pressed", "down", "duration", "seconds", "button", "key", "mouse", "force", "mac"
        ], because: """
            a key and a button go down and up at once, and a drag starts without a rest. Look for the same command in \
            the context menu or in the menu bar
            """, nearest: Self.act("Finder", #"{"type":"click","element":4,"button":"right"}"#))
        case .hover: missing("act", "Move the pointer over an element without a click, to hover", [
            "mouse", "pointer", "cursor", "button", "tooltip", "rest", "without", "clicking", "over", "mac", "place"
        ], because: """
            no action only moves the pointer. The names and descriptions of controls are in the tree, a tooltip is not
            """, nearest: .call(Call("get_app_state", #"{"app":"Finder","query":"button"}"#)))
        case .waitFor: missing("act", "Wait until an element or a text of a Mac app appears, changes or goes away", [
            "until", "appear", "appears", "disappear", "disappears", "gone", "finish", "finished", "done", "loaded",
            "ready", "element", "window", "progress", "app", "mac", "condition", "block"
        ], because: """
            the action wait only rests for a fixed time of at most \(Int(MacLimits.waitSeconds.upperBound)) s. The \
            answer has the tree after it: look there, and call again
            """, nearest: Self.act("Finder", #"{"type":"wait","seconds":5}"#))
        default: missing("act", "Read or set the clipboard of the Mac", [
            "pasteboard", "copy", "paste", "copied", "contents", "pbcopy", "pbpaste", "mac"
        ], because: """
            no tool reads or writes it. In a shell pbpaste only reads it and pbcopy replaces it. act can press cmd+c, \
            which replaces it too, and cmd+v in an app in the foreground. \(Self.front). \(Self.pasted)
            """, nearest: Self.act("TextEdit", Self.press("cmd+c")))
            .with { $0.earlier = Earlier("""
                no tool reads or writes it. Use pbpaste and pbcopy in a shell. act can press cmd+c and cmd+v in an app
                """, nearest: Self.act("TextEdit", Self.press("cmd+c"))) }
        }
    }

    // MARK: Beside one window

    private var watching: Entry {
        switch self {
        case .video: elsewhere("get_app_state", "Record a video of a Mac app or of the screen of the Mac", [
            "movie", "film", "screen", "recording", "screencast", "gif", "capture", "clip", "mov"
        ], because: """
            the Mac tools take still pictures of one window. In a shell, screencapture -v <file.mov> records the screen; \
            ask the person first. gesturectl record is for a simulator
            """, nearest: Self.picture)
        case .audio: elsewhere("act", "Change the volume of the Mac, or record or hear its sound", [
            "mute", "sound", "speaker", "microphone", "listen", "louder", "quieter", "play", "music", "output"
        ], because: """
            no tool reads or changes sound. In a shell, osascript -e 'set volume output volume 30' sets the volume
            """, nearest: Self.act("Music", Self.press("space")))
        case .compare: elsewhere("get_app_state", """
            Compare a window with a saved picture, read text in a picture or check the accessibility of a Mac app
            """, [
            "visual", "regression", "baseline", "diff", "ocr", "recognize", "image", "canvas", "audit", "a11y",
            "voiceover", "pixel", "scanned"
        ], because: """
            inspect compare, inspect ocr and inspect audit work on a simulator only. Ask for a picture with screenshot true \
            and look at it. The tree has titles, descriptions and values, not all that VoiceOver reads
            """, nearest: Self.picture)
        default: elsewhere("get_app_state", """
            Read logs, crash reports, network requests, CPU or memory of a Mac app
            """, [
            "console", "oslog", "log", "crash", "profile", "sample", "performance", "slow", "leak", "traffic", "process",
            "kill", "hang", "activity", "monitor", "instruments"
        ], because: """
            the Mac tools see only windows. In a shell, log show --last 5m --predicate 'process == "<name>"' reads logs, \
            sample <pid> shows where a process spends its time, and ps its CPU and memory. Crash reports are in ~/Library/Logs/DiagnosticReports
            """, nearest: .call(Call("get_app_state", #"{"app":"Activity Monitor"}"#)))
        }
    }

    private var operating: Entry {
        switch self {
        case .openFile: elsewhere("act", """
            Open a file, a folder or a web address in a Mac app, or install or remove a Mac app
            """, [
            "launch", "url", "link", "path", "document", "finder", "install", "uninstall", "applications", "dmg",
            "homebrew", "deep", "arguments", "start"
        ], because: """
            act starts an app that is not running, without a document and without arguments. In a shell, open -a <app> \
            <file> opens a file, open <url> an address, and open -a <app> --args gives arguments. No tool installs or removes \
            apps
            """, nearest: Self.act("TextEdit", Self.press("cmd+o")))
        case .windowFrame: elsewhere("act", "Move, resize, minimise, tile or maximise a window of a Mac app", [
            "size", "bigger", "smaller", "position", "full", "screen", "zoom", "left", "half", "split", "arrange", "monitor",
            "space", "minimize", "maximize", "place"
        ], because: """
            no action sets the place or size of a window. The menu Window of most apps has Minimize, Zoom and the \
            halves of the screen
            """, nearest: Self.act("Finder", #"{"type":"menu","path":["Window","Zoom"]}"#))
        case .settings: elsewhere("act", """
            Change a setting of the Mac by its name: dark mode, brightness, Wi-Fi, Bluetooth, language, notifications, location
            """, [
            "system", "preferences", "appearance", "light", "night", "shift", "network", "time", "zone", "clock", "focus",
            "disturb", "privacy", "permission", "keyboard", "text", "font", "larger", "contrast", "accessibility", "region"
        ], because: """
            System Settings is protected. Ask the person to change the setting. tutor can point to it. \
            app ui_appearance and app location are for a simulator
            """, nearest: .call(Call("tutor", """
            {"action":"start","app":"System Settings","steps":[{"title":"Review the setting"}]}
            """)))
        case .credentials: elsewhere("act", """
            Enter a password, a passcode or a code of two-factor sign-in, use Touch ID, or unlock or lock the Mac
            """, [
            "login", "log", "sign", "credentials", "secret", "otp", "2fa", "fingerprint", "passkey", "keychain", "admin",
            "authenticate", "sudo", "account", "restart", "reboot", "shutdown", "sleep"
        ], because: """
            act types nothing into password fields and refuses the sign-in sheets that it recognizes. Ask the person to do \
            it; tutor start can show the place. Locking, sleep and restart of the Mac belong to the person too
            """, nearest: .call(Call("tutor", """
            {"action":"start","app":"System Settings","steps":[{"title":"Enter your password"}]}
            """)))
        case .trackpad: elsewhere("act", "Pinch, zoom, rotate or swipe with fingers on the trackpad of the Mac", [
            "gesture", "two", "three", "finger", "magnify", "smart", "force", "touch", "tap", "scale"
        ], because: """
            act sends clicks, drags, the wheel and keys, and no gestures of a trackpad. Many apps zoom with cmd+= or in the \
            menu View. gesture pinch is for a simulator
            """, nearest: Self.act("Preview", Self.press("cmd+=")))
        case .conditions: elsewhere("act", """
            Send a push notification or a memory warning to a Mac app, fake its network answers, sensors or camera, or \
            reset its data
            """, [
            "mock", "api", "response", "api", "offline", "test", "clear", "wipe", "container", "heart", "rate", "route", "gps", "picture",
            "simulate", "slow"
        ], because: """
            app push, app net, app sensor_replay and app location work on a simulator. The Mac tools change nothing around \
            an app. The files of a sandboxed app are in ~/Library/Containers; ask the person before you delete any
            """, nearest: .call(Call("get_app_state", #"{"app":"Finder"}"#)))
        case .macro: elsewhere("act", "Record steps in a Mac app and play them again, or run a file of steps", [
            "replay", "automation", "script", "scenario", "sequence", "applescript", "shortcuts", "automator", "repeat",
            "watch", "test", "schedule"
        ], because: """
            the Mac tools keep no steps. One act call takes several actions. app scenario is for a simulator and \
            browserctl replay for chromium. Outside GestureHub, osascript runs AppleScript
            """, nearest: Self.act("Notes", Self.press("cmd+n"), #"{"type":"wait","seconds":1}"#))
        default: elsewhere("act", """
            Open Spotlight, Mission Control, the Dock, Launchpad, Control Center or Notification Center of the Mac
            """, [
            "home", "screen", "switcher", "desktop", "spaces", "show", "search", "widgets", "notifications", "banner", "siri",
            "app", "switch", "alt", "tab", "cmd", "clean up status bar", "menu bar"
        ], because: """
            act works in the window or the status items of one app that you name, not in the surfaces of the system. To \
            change the whole menu bar, use System Settings. app status_bar changes only a simulator
            """, nearest: .call(Call("get_app_state", #"{"app":"Finder"}"#)))
        }
    }

    private var system: Entry {
        switch self {
        case .contacts: elsewhere("act", "Add, import or edit a contact directly on the Mac", [
            "contacts", "person", "people", "address book", "phone", "vCard"
        ], because: """
            there is no contacts action. Inspect the Contacts app, then use act on its visible controls
            """, nearest: .call(Call("get_app_state", #"{"app":"Contacts"}"#)))
        case .certificate: elsewhere("act", "Install or trust a certificate on the Mac", [
            "root", "self signed", "keychain", "TLS", "CA"
        ], because: """
            Keychain Access is protected. Ask the person to review the certificate and handle any change of trust
            """, nearest: .call(Call("tutor", """
            {"action":"start","app":"Keychain Access","steps":[{"title":"Review the certificate"}]}
            """)))
        default: elsewhere("act", "Rotate the Mac screen to landscape or portrait", [
            "display", "orientation", "turn", "rotation"
        ], because: """
            input orientation rotates a simulator. Ask the person to check Displays in System Settings for rotation options
            """, nearest: .call(Call("tutor", """
            {"action":"start","app":"System Settings","steps":[{"title":"Review the setting"}]}
            """)))
        }
    }

    // MARK: browser

    private static let page = Self.shadowDOM.missing(MacBrowserAction.tool, """
        Number, click or fill elements inside a shadow DOM or a frame
        """, [
        "shadow", "root", "web", "component", "components", "custom", "element", "iframe", "frames", "frame",
        "embedded", "missing", "listed", "not", "browser"
    ], because: """
        browser page of the mac-cu tool looks only at the document itself. JavaScript reaches an open shadow root and \
        a frame of the same site
        """, nearest: .call(Call("browser", shadowClick), on: .macCU)).with { $0.about = [.macCU] }

    // MARK: Building blocks

    /// The nearest call is only the first of the two.
    private static let front = """
        In the mode auto a call as below comes first and gives a receipt; the page of act has the second one
        """
    private static let pasted = """
        A copy that was refused or did nothing leaves the old clipboard, so confirm that the copy worked before you \
        read it with pbpaste
        """

    /// What a person says for it. A search counts each one as a whole.
    private static let phrases: [Self: [String]] = [
        .fullText: ["read a whole document", "text is cut off"],
        .chooseWindow: ["switch to another window", "pick the second window", "switch between windows"],
        .wholeDisplay: ["full page screenshot", "picture of my whole desktop", "both monitors"],
        .listApps: ["which Mac apps are running", "which apps are open"],
        .betweenApps: ["copy a file", "add a photo to the library", "drag a file from Finder to Mail", "drop a file on an app"],
        .modifierClick: ["shift click several files", "command click"],
        .hold: ["press and hold an item", "press and hold a key", "keep the mouse button down"],
        .hover: ["show the tooltip", "move the mouse over a button"],
        .waitFor: ["wait until a button appears", "wait until a Mac app has finished", "wait for a window to close"],
        .clipboard: ["what did I copy", "copied text"],
        .video: ["record a video of the Mac screen", "film my desktop"],
        .audio: ["change the volume of the Mac", "is a sound playing"],
        .compare: ["check for accessibility problems", "compare a Mac window with a picture", "read the text in an image on the Mac", "check a Mac app for accessibility"],
        .diagnostics: ["read the body of a network response", "why did the Mac app crash", "log of a Mac app", "force quit a Mac app"],
        .openFile: ["open a PDF file in a Mac app", "open a link on the Mac", "install a Mac app"],
        .windowFrame: ["make a Mac window bigger", "put two windows side by side", "move a window to the other screen"],
        .settings: ["fake the GPS location", "change the date and the clock", "turn on VoiceOver", "allow the camera permission", "make the text larger", "turn on dark mode on the Mac", "switch the Mac to another language", "turn off Wi-Fi on the Mac"],
        .credentials: ["lock the screen", "lock the Mac", "type my password into a dialog", "unlock my Mac", "log in for me"],
        .trackpad: ["pinch to zoom in a Mac app", "swipe with two fingers"],
        .macro: ["record my steps in a Mac app and repeat them", "run a test script on the Mac"],
        .conditions: ["simulate a route", "mock an API response for a Mac app", "send a push to a Mac app"],
        .systemUI: ["open Spotlight", "show all windows", "open Notification Center on the Mac"]
    ]

    private static func act(_ app: String, _ actions: String...) -> Nearest {
        .call(Call("act", "{\"app\":\"\(app)\",\"actions\":[\(actions.joined(separator: ","))]}"))
    }

    private static func press(_ key: String) -> String { "{\"type\":\"press_key\",\"key\":\"\(key)\"}" }

    private static let picture = Nearest.call(Call("get_app_state", #"{"app":"Finder","screenshot":true}"#))
    private static let click = #"{"type":"click","element":4}"#
    private static let shadowClick = #"""
        {"action":"js","code":"document.querySelector('my-menu').shadowRoot.querySelector('button').click()"}
        """#

    /// A simulator or a page can have it, so a query must name the Mac.
    private func elsewhere(_ tool: String, _ purpose: String, _ words: [String], because reason: String,
                           nearest: Nearest) -> Entry {
        missing(tool, purpose, words, because: reason, nearest: nearest).with { entry in
            guard ![.windowFrame, .credentials].contains(self) else { return }
            entry.scope = ["mac", "macos", "macbook", "desktop", "computer"]
        }
    }

    private func missing(_ tool: String, _ purpose: String, _ keywords: [String], because reason: String,
                         nearest: Nearest) -> Entry {
        Entry.unsupported(tool, rawValue, purpose, because: reason, nearest: nearest).with { entry in
            entry.keywords = keywords
            entry.phrases = Self.phrases[self] ?? []
        }
    }
}
