import HubCatalog

/// What a person says who wants an action and does not know its name. The search takes them like the words of the entry.
/// They stand here together, so that one glance shows whether two entries claim the same words.
enum UserWords {
    static func added(to entry: Entry) -> Entry {
        entry.with { own in
            own.phrases += all[entry.name] ?? []
            own.places = places(of: entry)
            if let text = AppleTools.leftOut[entry.name] { own.leavesOut = text }
        }
    }

    // MARK: Places

    private static let simulator = ["simulator", "simulators"], mac = ["Mac", "macOS", "MacBook"]
    private static let real = ["real", "physical", "USB"]

    private static func places(of entry: Entry) -> [String] {
        if let own = shared[entry.name] { return own }
        switch entry.tool {
        case "physical": return real
        case "webinspector": return simulator + real + ["web", "webview"]
        default: return entry.kind == .document ? [] : simulator
        }
    }

    /// Entries about more than their own tool. What they say about each place stands in them.
    private static let shared = [
        "app contacts": simulator + real, "app date_time": simulator + mac, "app memory_warning": simulator + real,
        "app root_certificate": simulator + real, "device other_systems": [], "gesture record_touches": simulator + real,
        "gesturectl mcp": [], "gesturectl serve start": [], "gesturectl serve status": [], "gesturectl serve link": [],
        "input clear_text": simulator + real, "input key_shortcut": simulator + real,
        "input pointer_hover": simulator + real, "inspect app_audio": [], "inspect crash_reports": simulator + mac,
        "inspect long_picture": simulator + real + mac, "inspect wait_gone": simulator + real, "app build_test": [],
        "app apple_account": simulator + real
    ]

    static let all = touches.merging(controls) { $1 }.merging(reading) { $1 }.merging(apps) { $1 }
        .merging(machines) { $1 }.merging(phones) { $1 }.merging(shell) { $1 }

    private static let touches = [
        "gesture tap": ["push a button", "hit OK", "tap twice", "finger", "open an item", "tick a switch", "tap on text"],
        "gesture long_press": ["press and hold", "peek", "preview", "right click", "jiggle mode", "touch and hold", "secondary click", "haptic"],
        "gesture drag": ["set a slider to the middle", "drag and drop", "slide", "swipe to delete", "move a slider", "reorder rows", "pull down", "two fingers"],
        "gesture swipe": ["scroll down a list", "scroll down", "scroll up", "next page", "carousel", "pull to refresh", "dismiss a sheet", "swipe left", "swipe right",
                          "scroll to the bottom"],
        "gesture pinch": ["zoom in on a map", "zoom out", "enlarge a photo", "two fingers", "spread fingers", "magnify"],
        "gesture rotate": ["rotate a picture", "rotate a map", "two finger rotation", "spin", "twist", "turn a photo"],
        "gesture edge_swipe": ["go home", "open Control Center", "go back a screen",
                               "lock screen notifications"],
        "gesture touch": ["tap with three fingers at once", "multi touch", "three fingers", "four fingers", "draw a signature", "finger down", "finger up", "freehand"],
        "gesture vision_tap": ["headset", "spatial", "look and pinch", "eye tracking", "visionOS"],
        "gesture vision_drag": ["headset", "spatial", "move a window in space", "scroll with the hand", "visionOS"],
        "gesture vision_zoom": ["headset", "spatial", "enlarge", "both hands", "visionOS"],
        "gesture vision_hover": ["headset", "spatial", "gaze highlight", "visionOS", "stare"],
        "gesture vision_camera": ["headset", "spatial", "walk around the room", "look left", "visionOS", "point of view"]
    ]

    private static let controls = [
        "input button": ["home button", "lock the screen", "turn the screen off", "volume up", "volume down", "power button", "sleep button", "wake", "hey Siri",
                         "Apple Pay", "louder", "quieter", "open recent apps", "multitasking", "app switcher", "switch apps"],
        "input control": ["Digital Crown", "remote control", "Action button", "Camera Control", "play pause", "menu button", "fold the phone", "double tap wrist",
                          "Apple TV", "scroll the watch", "arrow keys of the remote", "focus"],
        "input type": ["fill in the search field", "fill in a field", "enter my name", "fill a form", "search field", "emoji", "insert text", "keystrokes", "Chinese"],
        "input keyboard_status": ["which keyboard", "current input language", "active keyboard", "input source", "list keyboards"],
        "input hardware_keyboard": ["show the on-screen keyboard", "keyboard does not appear", "Mac keyboard", "physical keyboard", "bluetooth keyboard"],
        "input toggle_keyboard": ["hide the on-screen keyboard", "close the keyboard", "keyboard covers", "bring up the keyboard", "virtual keyboard", "keypad"],
        "input input_language": ["type in another language", "switch keyboard language", "globe key", "input method", "layout"],
        "input add_keyboard": ["install a keyboard", "new keyboard language", "Korean keyboard", "Japanese keyboard", "emoji keyboard"],
        "input orientation": ["landscape mode", "turn the phone sideways", "upside down", "horizontal", "vertical", "tilt"],
        "input shake": ["shake gesture", "shake to undo", "jolt", "shaking", "accelerometer"],
        "input biometric": ["Face ID login", "scan my face", "finger scan", "biometrics", "simulate a failed Face ID", "sign in with Touch ID"],
        "input trackpad": ["mouse support", "pointer capture", "iPad cursor", "external mouse", "AssistiveTouch"]
    ]

    private static let reading = [
        "inspect screenshot": ["what is on the screen", "take a photo of the screen", "screen capture", "App Store screenshot", "snapshot", "png", "screen grab"],
        "inspect describe": ["which buttons does the screen have", "which buttons are on the screen", "what is on the screen", "list the buttons", "UI tree", "element positions", "view tree", "read the screen", "is the button enabled"],
        "inspect wait": ["wait for a button", "wait for text", "wait until loading is done", "sleep until", "spinner", "element shows up"],
        "inspect ax_action": ["press without touching", "increase a slider", "custom action", "activate off-screen element", "accessibility press"],
        "inspect logs": ["read the log of an app", "console output", "debug messages", "print statements", "error messages", "what did the app log", "os_log", "Console app"],
        "inspect ocr": ["text in an image", "read words in a picture", "text recognition", "no accessibility", "find text"],
        "inspect audit": ["check my app for accessibility problems", "accessibility problems", "accessibility check", "missing labels", "small buttons", "WCAG", "touch target size", "screen reader support"],
        "inspect ps": ["is the app running", "running apps", "memory use", "process id", "task manager", "activity monitor", "RAM"],
        "inspect profile": ["measure the CPU use of an app", "why is my app slow", "CPU profiler", "hot spots", "time profiler", "flame graph", "call stack", "performance test"],
        "inspect benchmark": ["speed of GestureHub", "tool latency", "how long does a screenshot take", "overhead", "round trip"],
        "inspect compare": ["visual regression", "did the screen change", "image diff", "golden image", "screenshot comparison", "pixel perfect"]
    ]

    private static let apps = [
        "app launch": ["start my app", "open the app", "bring to the front", "relaunch", "launch application", "foreground"],
        "app terminate": ["force quit", "end the app", "shut the app", "exit the app", "swipe away the app"],
        "app install": ["put my app on the simulator", "load an ipa", "side load", "deploy build", "run my build", "install application"],
        "app open_url": ["open a website in Safari", "test a universal link", "URL scheme", "go to a web page", "open link", "deep link"],
        "app location": ["pretend to be in Paris", "fake location", "simulate GPS", "change city", "latitude and longitude", "spoof", "where am I"],
        "app push": ["fake a push", "test notifications", "APNS payload", "silent notification", "remote notification", "banner"],
        "app privacy": ["allow camera access", "allow location", "grant photo access", "permission dialog", "deny contacts", "microphone permission",
                        "skip the permission prompt"],
        "app status_bar": ["clean status bar for screenshots", "9:41", "full battery", "marketing screenshot", "App Store pictures", "hide the clock"],
        "app ui_get": ["is dark mode active", "current text size", "read display settings", "which appearance", "accessibility settings"],
        "app ui_appearance": ["turn on dark mode", "dark mode", "light mode", "night mode", "dark theme", "color scheme"],
        "app ui_content_size": ["larger text", "font size", "bigger font", "smaller font", "Dynamic Type", "large print"],
        "app ui_contrast": ["high contrast", "increase contrast", "low vision", "stronger colors", "accessibility display"],
        "app photos": ["add a photo to the library", "put pictures in the camera roll", "import images", "test photos", "add a video", "album"],
        "app scenario": ["run a test script", "automated UI test", "repeat steps", "regression test", "playback", "test flow", "end to end test"],
        "app sensor_replay": ["fake heart rate", "simulate a workout", "step count", "simulate walking", "motion data", "HealthKit data", "fake camera input"],
        "app net": ["see API calls", "fake a server error", "mock an API", "network traffic", "inspect HTTP requests", "simulate a 500 error", "block a request",
                    "sniff"],
        "app app_cache": ["skip reinstall", "faster install", "same build", "install only if changed", "did the binary change"],
        "app env": ["change the language", "change the region", "switch to German", "run in Arabic", "right to left", "delete saved passwords",
                    "localisation test"],
        "app fidelity": ["reduce motion", "turn off animations", "speed up the simulator", "lower graphics quality", "less GPU", "disable animations"]
    ]

    private static let machines = [
        "device list": ["which simulators are on this Mac", "already taken by somebody", "which simulators are there", "find an iPhone simulator", "show devices", "booted simulators", "available devices", "udid of a simulator"],
        "device acquire": ["a simulator for myself", "get a simulator", "reserve a device", "book a simulator", "start working with a simulator", "lock a simulator for me", "token"],
        "device release": ["I am done with the simulator", "let others use it", "hand back", "unlock the simulator", "end my lease", "finish"],
        "device lease_status": ["who is using this simulator", "is it taken", "who holds the lease", "is the device free", "occupied"],
        "device sessions": ["which agents are connected", "active sessions", "who is working", "other agents", "connections"],
        "device budget": ["how many simulators can I run", "enough memory", "too many simulators", "can I boot another one", "RAM"],
        "device handoff_request": ["ask another agent for the simulator", "I need this device", "please release", "swap", "borrow"],
        "device handoff_decline": ["say no to a request", "keep my simulator", "not now", "deny a request", "still busy"],
        "device handoff_release": ["give the simulator to the other agent", "accept a request", "pass on", "hand it over", "agree"],
        "device notices": ["did someone ask for my simulator", "messages from agents", "pending requests", "inbox", "replies"],
        "device displays": ["screen size", "how many pixels", "screen resolution", "external display", "cover screen", "scale factor"],
        "device caps": ["features of a model", "what can this device do", "hardware features", "supported features", "capability"],
        "device freeze": ["pause a simulator", "save CPU", "stop using the processor", "suspend", "hibernate", "put to sleep"],
        "device thaw": ["wake a simulator", "continue a paused simulator", "unpause", "unfreeze", "resume"],
        "device frozen": ["which simulators are paused", "sleeping simulators", "suspended devices", "list frozen", "paused"],
        "device telemetry": ["how much memory do simulators use", "CPU load", "resource usage", "RAM usage", "heavy simulators", "uptime"],
        "device saved": ["save the state", "restore a snapshot", "checkpoint", "back up a simulator", "go back to an earlier state", "roll back", "saved state"],
        "device pool": ["warm simulators", "ready simulators", "prebooted", "shared simulators", "keep simulators ready", "standby"],
        "device boot": ["turn on the simulator", "start a simulator", "power up", "open the simulator", "launch the simulator", "cold start"],
        "device shutdown": ["turn off the simulator", "close the simulator", "quit the simulator", "power down", "stop a simulator"],
        "device restart": ["reboot the simulator", "restart the device", "turn off and on again", "reset a stuck simulator", "respring"],
        "library runtimes": ["which iOS versions are installed", "iOS version", "available OS versions", "simulator runtimes", "SDK", "list of versions"],
        "library device_types": ["which models are available", "new iPhone model", "list of device models", "hardware models", "screen class"],
        "library create_device": ["add a simulator", "make a new iPhone", "new simulator", "set up a simulator", "create an iPad"],
        "library install_runtime": ["download iOS", "install an older iOS version", "get iOS 18", "add watchOS", "missing runtime", "platform download"],
        "library job_status": ["is the download finished", "download progress", "how far is the installation", "percent", "still installing"],
        "library cancel_job": ["stop the download", "abort the installation", "cancel a download", "interrupt", "halt"],
        "library catalog": ["which buttons does a model have", "device profile", "model database", "screen shape", "profile of an iPhone"],
        "library update_catalog": ["get the newest device profiles", "new model is unknown", "refresh profiles", "sync the catalog", "latest models"],
        "library pair": ["connect a watch to a phone", "pair Apple Watch", "companion app", "watch and phone together", "unpair a watch"],
        "webinspector list": ["web view in my app", "find the web page", "debug a web view", "hybrid app", "Capacitor", "Cordova", "React Native web view"],
        "webinspector eval": ["run code in the web view", "query the DOM", "read HTML of a web view", "click a link in a web view", "querySelector"],
        "webinspector navigate": ["load another page in the web view", "browse", "open a page in the app", "redirect", "open another page in the web view"],
        "webinspector reload": ["refresh the web view", "load the page again", "hard reload", "restart the page", "F5"],
        "webinspector change_cookies": ["delete a cookie in the web view", "log out of the web page", "remove session cookie"],
        "device delete": ["delete an old simulator", "too many simulators", "remove a simulator", "start over with a clean simulator"],
        "webinspector full_page": ["whole web page inside an app", "below the visible area", "long web page"],
        "webinspector screenshot": ["picture of the web view", "capture the web content", "web page image", "snapshot of a page", "only the web part"],
        "webinspector console": ["what does the web page log", "console.log of a web view", "JavaScript errors in the app", "web view log", "warnings"],
        "webinspector network": ["requests of a web view", "AJAX calls", "API calls of the web page", "failed requests", "status codes"],
        "webinspector cookies": ["is the user logged in", "session cookie of a web view", "list cookies", "cookie value", "site data"]
    ]

    private static let phones = [
        "input key_shortcut": ["shift click several items"],
        "input clear_text": ["clear the text field"],
        "app location_route": ["simulate a GPS route"],
        "inspect long_picture": ["take a full page screenshot"],
        "physical device_files": ["add a photo to the library"],
        "physical device_compare": ["check for accessibility problems", "compare with a saved picture"],
        "physical device_logs": ["read the log of an app on a real iPhone", "read the log of an app", "find memory leaks", "measure the CPU use of an app"],
        "physical device_settings": ["make the text larger", "change the date and the clock", "turn on VoiceOver"],
        "physical device_location": ["fake the GPS location"],
        "physical unlock": ["sign in to an account", "enter the password"],
        "physical multi_touch": ["shift click several items", "select several items", "turn a real iPhone to landscape", "rotate a real iPad", "zoom on a real iPhone"],
        "physical app_control": ["clear the data of an app", "run on my iPhone", "list installed apps of my phone", "deep link on a real device", "kill an app on my phone",
                                 "launch arguments on a real device", "deploy to my iPhone"],
        "physical list": ["who else is using my iPhone", "see who is using it", "my iPhone", "connected phone", "plugged in", "which real devices", "hardware device", "UDID of my phone"],
        "physical allow": ["use my own iPhone", "connect to my phone", "let the agent use my phone", "give access to a device", "grant", "start with a real device"],
        "physical release": ["stop using my phone", "take access away", "I am done with my iPhone", "end access", "unselect"],
        "physical screenshot": ["picture of my phone", "see my iPhone screen", "capture my iPad", "what is on my phone", "screen of a real device"],
        "physical ocr": ["read the text on my iPhone screen", "read the text in a picture", "text recognition on a real device"],
        "physical tap": ["open the context menu of an item", "touch my iPhone screen", "tap on a real phone", "press on my watch", "finger", "hardware device"],
        "physical swipe": ["open Notification Center", "scroll on my iPhone", "swipe on a real phone", "flick", "swipe up", "swipe on my watch"],
        "physical button": ["lock the screen of a real iPhone", "volume of my iPhone", "home button of a real phone", "turn off the screen of my phone", "sleep", "mute"],
        "physical type": ["write on my iPhone", "enter text on a real phone", "send keystrokes", "fill a field", "letters"],
        "physical sensor_replay": ["simulate a workout on my watch", "fake heart rate on a real device", "sensor data", "motion data", "HealthKit"],
        "physical xctest_start": ["automate my iPad", "UI test on a real device", "element access on a phone", "UI automation", "test session"],
        "physical xctest_status": ["is the runner ready", "is the test session running", "wait for the runner", "state", "check"],
        "physical xctest_ping": ["keep the runner alive", "is the runner still there", "heartbeat", "respond", "idle"],
        "physical xctest_activate": ["open the app on my iPad", "bring the app forward", "start the app on a real device", "front", "switch"],
        "physical xctest_describe": ["what is on my iPad screen", "read elements of a real device", "list buttons on my phone", "hierarchy", "labels"],
        "physical xctest_wait": ["wait for a button on my iPad", "until text appears on a real device", "appear", "exists", "loaded"],
        "physical xctest_tap": ["tap by name on my iPad", "hit an element on a real device", "click", "touch", "select"],
        "physical xctest_swipe": ["scroll on a real iPad", "drag in a game", "swipe with the physical XCTest runner"],
        "physical xctest_ocr": ["find a text to tap in a game on my iPad", "text recognition in an app on a real device"],
        "physical xctest_type": ["write into a field on my iPad", "enter text on a real iPad", "fill a form", "input", "keyboard"],
        "physical xctest_stop": ["end the test session", "quit the runner", "clean up the runner", "finish", "cancel"]
    ]

    private static let shell = [
        "gesturectl ocr tap": ["tap on words in a picture", "click visible text", "no accessibility label", "press a word", "read and tap"],
        "gesturectl hid": ["press Return", "press Escape", "arrow keys", "delete key", "key code", "media key"],
        "gesturectl keyboard next": ["globe key", "other language", "cycle keyboards", "toggle language", "change layout"],
        "gesturectl keyboard caps": ["capital letters", "upper case", "caps lock", "language key", "shift lock"],
        "gesturectl keyboard remove": ["uninstall a keyboard", "fewer keyboards", "drop a layout", "remove a language", "delete keyboard"],
        "gesturectl keyboard catalog": ["which keyboards exist", "keyboard identifiers", "supported languages", "all layouts", "keyboard list"],
        "gesturectl app launch": ["run my Xcode project", "start the latest build", "build products", "newest build", "without Xcode"],
        "gesturectl record": ["screen recording", "make a clip", "app preview", "record the screen", "demo video", "capture an animation"],
        "gesturectl monkey": ["monkey test", "random taps", "crash test", "stability test", "gorilla", "robustness"],
        "gesturectl example": ["sample test file", "how do I write a scenario", "blank script", "boilerplate", "first test"],
        "gesturectl export-xctest": ["generate a UI test", "code generation", "turn steps into Swift", "XCTest source", "Xcode test"],
        "gesturectl selftest": ["is GestureHub working", "check my installation", "health check", "doctor", "test the tool"],
        "gesturectl lease list": ["who has simulators", "all reservations", "current leases", "taken devices", "time left"],
        "gesturectl lease renew": ["I need more time", "keep my simulator", "prolong", "longer reservation", "heartbeat"],
        "gesturectl queue": ["how long do I have to wait", "who is next", "waiting list", "position in line", "waiters"],
        "gesturectl protect": ["keep agents away from my simulator", "do not touch", "exclude a device", "hands off", "my own device"],
        "gesturectl unprotect": ["let agents use it again", "remove the lock", "make available", "allow agents", "open up"],
        "gesturectl pool list": ["pool members", "who made pool simulators", "shared simulators", "inventory", "warm simulators"],
        "gesturectl pool take": ["get a ready simulator", "quick simulator", "grab a warm simulator", "fast start", "any free device"],
        "gesturectl pool release": ["return a pool simulator", "give back a warm simulator", "put back", "done with the pool", "hand back"],
        "gesturectl pool prune": ["clean up old simulators", "free disk space", "remove unused simulators", "empty the pool", "tidy"],
        "gesturectl handoff list": ["who asked for my simulator", "open requests", "request history", "pending handoffs", "answers"],
        "gesturectl runtime add": ["install a runtime from a file", "local disk image", "no internet", "simruntime", "copy a runtime"],
        "gesturectl catalog clear": ["go back to built-in profiles", "forget downloaded profiles", "broken catalog", "undo the update", "cache"],
        "gesturectl catalog validate": ["is my catalog file valid", "test a profile file", "lint", "check json", "syntax"],
        "gesturectl serve start": ["watch simulators in a browser", "web interface", "remote access", "see the screen from another computer", "dashboard",
                                   "HTTP server"],
        "gesturectl serve status": ["is the web hub running", "is the web server running", "address of the web hub", "find the link", "url", "dashboard"],
        "gesturectl serve link": ["share my simulator screen", "send a link to a colleague", "temporary access", "guest", "invite"],
        "gesturectl mcp": ["connect an AI agent", "add to Claude", "add to Cursor", "tool server", "Model Context Protocol", "configure a client"]
    ]
}
