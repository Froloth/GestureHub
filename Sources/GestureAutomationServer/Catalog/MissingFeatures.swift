import HubCatalog

/// Features that a person knows by a name of their own and that no action has. Each one was searched for in the entries of all
/// areas. An entry that stands for several areas names them.
enum MissingFeatures {
    static let simulator: [Entry] = apps + settings + data + screen
    static let devices: [Entry] = machines + phones

    // MARK: Apps of a simulator

    private static let apps = [
        missing("app", "list_apps", "List the installed apps of a simulator, or read the version or folder of one",
                ["installed apps", "bundle identifiers", "which apps", "app version", "container path", "find bundle id"],
                because: "inspect ps lists only what runs. Outside GestureHub, xcrun simctl listapps <udid> lists the installed "
                    + "apps, and xcrun simctl get_app_container <udid> <bundle-id> data gives the folder of one",
                "inspect", #"{"action":"ps","token":"T"}"#),
        missing("app", "app_files", "Copy files into or out of the container of an app, or read its database and UserDefaults",
                ["container", "documents folder", "sqlite", "core data", "user defaults", "plist", "download file", "upload file",
                 "transfer", "sandbox", "drag file into simulator", "Files app"],
                because: "no action reads or writes the files of an app, except sensor_replay with its timeline. The files of a simulator "
                    + "are on this Mac: outside GestureHub, xcrun simctl get_app_container <udid> <bundle-id> data gives the folder. For "
                    + "a real device see physical device_files",
                "app", #"{"action":"photos","token":"T","paths":["/tmp/a.png"]}"#).with { entry in
                    entry.scope = ["app", "simulator", "iPhone", "iPad", "sandbox", "container", "documents", "sqlite",
                                   "database", "plist", "UserDefaults", "core data"]
                },
        missing("app", "build_test", "Build an Xcode project, run unit tests or UI tests, or attach a debugger",
                ["compile", "xcodebuild", "swift test", "unit tests", "XCUITest", "test plan", "breakpoint", "lldb", "debugger", "swift build",
                 "archive", "code coverage"],
                because: "GestureHub does not build and has no debugger. Outside it, xcodebuild with -scheme and -destination builds and tests, and "
                    + "xcrun simctl launch --wait-for-debugger waits for lldb. gesturectl app launch <bundle-id> --reinstall installs the newest "
                    + "build, and app scenario runs steps with checks without a test target",
                "app", #"{"action":"install","token":"T","path":"/tmp/Demo.app"}"#),
        missing("app", "apple_account", "Sign in with an Apple Account, sync iCloud, use the App Store or make a test purchase",
                ["sign in with an Apple ID", "icloud", "app store", "in-app purchase", "storekit", "subscription", "sandbox account", "sign in",
                 "testflight", "game center"],
                because: "no action signs in or buys, and GestureHub never enters the password of an account. Ask the person to sign in. "
                    + "Outside GestureHub, xcrun simctl icloud_sync <udid> starts a sync of a simulator that is signed in, and Xcode "
                    + "tests purchases with a StoreKit configuration file",
                "app", #"{"action":"open_url","token":"T","url":"https://example.com"}"#),
        missing("app", "deny_dialog", "Answer all system alerts and permission dialogs by themselves",
                ["auto accept", "alert", "popup", "allow button", "system dialog", "dismiss", "automatically", "permission prompt"],
                because: "no action watches for alerts. app privacy gives a permission before the app asks, but not the one for notifications. An open alert is in inspect "
                    + "describe, and gesture tap on its button answers it",
                "gesture", #"{"action":"tap","token":"T","target":{"label":"Allow"}}"#)
    ]

    // MARK: Settings and conditions

    private static let settings = [
        missing("app", "location_route", "Move the simulated location along a route, a path or a scenario such as a city run",
                ["play a GPX file", "gpx", "drive", "walk", "moving", "freeway", "city bicycle ride", "speed", "waypoints", "navigation", "track", "travel"],
                because: "app location sets one place. app sensor_replay plays a route only in an app with the package SensorReplay. Outside "
                    + "GestureHub, xcrun simctl location <udid> start --speed=15 <lat,lon> <lat,lon> moves the place, list names the "
                    + "scenarios of Apple and run starts one. simctl reads no GPX file",
                "app", #"{"action":"location","token":"T","latitude":37.5665,"longitude":126.978}"#),
        missing("app", "permission_reset", "Reset a permission so that the app asks again, or read which permissions it has",
                ["privacy", "prompt again", "first run", "not determined", "current permissions", "status", "undecided", "forget", "tcc"],
                because: "app privacy only gives a permission or takes it away. Outside GestureHub, xcrun simctl privacy <udid> reset "
                    + "<service> <bundle-id> does it, with all for every service. Neither reads the present state",
                "app", #"{"action":"privacy","token":"T","service":"photos","bundle_id":"com.example.app","grant":false}"#),
        missing("app", "status_bar_values", "Show another time, battery level, carrier or network in the status bar",
                ["low battery", "10 percent", "carrier name", "5G", "LTE", "no signal", "operator", "bars", "charging", "clock"],
                because: "app status_bar has one fixed set for pictures. Outside GestureHub, xcrun simctl status_bar <udid> override "
                    + "--time 10:00 --batteryLevel 20 --batteryState discharging --dataNetwork 5g sets others. Only the picture of the "
                    + "bar changes: an app still reads the real battery",
                "app", #"{"action":"status_bar","token":"T","enabled":true}"#),
        missing("app", "date_time", "Change the date, the time, the time zone or the clock of a device or of the Mac",
                ["set clock", "tomorrow", "time travel", "future", "midnight", "calendar date", "year", "system time", "fake", "timezone", "set time zone"],
                because: "a simulator has the clock of this Mac, and no action changes that one. app status_bar draws 9:41. "
                    + "Outside GestureHub, SIMCTL_CHILD_TZ=Asia/Seoul xcrun simctl launch <udid> <bundle-id> starts one app in another "
                    + "time zone. For a test give the app its own source of time",
                "app", #"{"action":"status_bar","token":"T","enabled":true}"#),
        missing("app", "throttle", "Slow the network down, go offline or switch on airplane mode",
                ["throttle", "no internet", "bad connection", "3G", "edge", "packet loss", "bandwidth", "wifi off", "airplane",
                 "network link conditioner", "disconnect", "slow connection", "offline"],
                because: "a simulator uses the network of this Mac, and no action limits it. app net mock_add can fail the "
                    + "requests of captured apps with offline or timeout. latency_ms delays only these errors and fake answers, not real ones. The Network Link Conditioner of Apple slows down "
                    + "the whole Mac, so ask the person first. A real device has it in Settings, Developer",
                "app", #"{"action":"net","token":"T","op":"mock_add","url":"*","fail":"offline"}"#),
        missing("app", "root_certificate", "Install a root certificate, or let a device trust a proxy",
                ["ssl", "tls", "https proxy", "mitmproxy", "charles", "proxyman", "self signed", "trust", "ca", "certificate", "decrypt",
                 "configuration profile", "vpn"],
                because: "no action adds a certificate, a profile, a VPN or a proxy. Outside GestureHub, xcrun simctl keychain <udid> add-root-cert "
                    + "<file> adds one to a simulator. For the requests of one app, app net capture needs no certificate",
                "app", #"{"action":"net","token":"T","op":"log"}"#),
        missing("app", "accessibility_settings",
                "Switch on VoiceOver, bold text, inverted colors, button shapes or another setting for accessibility",
                ["turn on VoiceOver", "turn on bold text", "invert", "smart invert", "grayscale", "color filter", "reduce transparency", "differentiate",
                 "voice control", "switch control", "zoom", "screen reader"],
                because: "GestureHub has actions for text size, Increase Contrast and, with the graphics quality, Reduce Motion. The others are "
                    + "in the app Settings, which gesture can operate. For a real device see physical device_settings",
                "app", #"{"action":"ui_contrast","token":"T","enabled":true}"#)
    ]

    // MARK: Data that an app meets

    private static let data = [
        missing("app", "contacts", "Add contacts, calendar events, reminders, health records or messages to a device",
                ["address book", "vcard", "vcf", "appointment", "seed data", "healthkit", "test data", "imessage", "note"],
                because: "no action writes them. Outside GestureHub, xcrun simctl addmedia <udid> <file.vcf> adds contacts to a simulator. "
                    + "app sensor_replay gives heart rate and steps only to an app with the package SensorReplay",
                "app", #"{"action":"photos","token":"T","paths":["/tmp/a.png"]}"#),
        missing("app", "incoming_call", "Receive a phone call, a text message or a FaceTime call on a simulator",
                ["sms", "ring", "callkit", "voip push", "interruption", "dial", "telephone", "message arrives"],
                because: "no action and no simctl command makes a call or a message arrive. app push sends an ordinary notification. "
                    + "simctl push does not send VoIP messages",
                "app", #"{"action":"push","token":"T","bundle_id":"com.example.app","payload":{"aps":{"alert":"Hello"}}}"#),
        missing("app", "camera_feed", "Give the camera of a simulator a picture or a video, or its microphone a sound",
                ["webcam", "live camera", "scan qr code", "barcode", "photo capture", "fake camera", "audio input", "voice", "speak", "record audio"],
                because: "no action feeds the system camera or microphone. app sensor_replay gives both to an app that contains the package "
                    + "SensorReplay. app photos adds a picture that an app can pick from the library",
                "app", #"{"action":"photos","token":"T","paths":["/tmp/qr.png"]}"#),
        missing("app", "memory_warning", "Send a memory warning, start a background fetch or suspend an app",
                ["low memory", "background task", "bgtask", "refresh", "lifecycle", "background app", "jetsam", "oom", "thermal state"],
                because: "no action does it. input button home sends the app to the background, and app terminate ends it. The person can "
                    + "choose Simulate Memory Warning in the menu Debug of Simulator. For a real device, outside GestureHub, xcrun "
                    + "devicectl device process sendMemoryWarning --device <UUID> --pid <pid> does it",
                "input", #"{"action":"button","token":"T","button":"home"}"#)
    ]

    // MARK: Reading, measuring and typing

    private static let screen = [
        missing("inspect", "long_picture", "Take one long picture of a whole scrolling screen",
                ["full page", "entire", "long screenshot", "below the fold", "stitch", "scroll capture", "whole list"],
                because: "inspect screenshot shows what the screen shows. Take one picture, scroll with gesture swipe and take the next. "
                    + "Neither the simulator tools nor physical nor the Mac tools join pictures. chromium can: browserctl screenshot --full",
                "inspect", #"{"action":"screenshot","token":"T"}"#),
        missing("inspect", "crash_reports", "Read the crash report or the crash log of an app",
                ["crashed", "ips file", "stack trace", "backtrace", "why did it crash", "exception", "symbolicate", "diagnostic report"],
                because: "no action reads one. The reports of simulator apps and of Mac apps are files on this Mac in "
                    + "~/Library/Logs/DiagnosticReports. For the reason in the log start the app with inspect logs and console true. "
                    + "gesturectl monkey tells that an app ended, crash or not, and gives the path of a new report if it finds one. A person can "
                    + "open that one after a monkey test in the window of GestureHub. For a real device see physical device_logs",
                "inspect", #"{"action":"logs","token":"T","bundle_id":"com.example.app","console":true}"#),
        missing("inspect", "instruments", "Find memory leaks, or measure frame rate, launch time, energy or memory of an app",
                ["leak", "fps", "hitches", "animation hitch", "memory graph", "allocations", "xctrace", "time profiler", "battery drain",
                 "startup time", "retain cycle", "disk writes", "metrickit", "gpu"],
                because: "inspect profile samples call stacks, and inspect ps shows the memory and CPU load of each process at one moment. "
                    + "Leaks, frame rate, launch time and energy are not measured. "
                    + "Outside GestureHub, xcrun xctrace record with --template, --device and --attach uses the templates of Instruments",
                "inspect", #"{"action":"ps","token":"T","sort":"rss"}"#),
        missing("inspect", "view_hierarchy", "Read the view hierarchy, view controllers, constraints or properties of an app",
                ["uiview", "swiftui view", "auto layout", "view debugger", "reveal", "lookin", "font name", "color value", "frame of a view",
                 "superview", "padding"],
                because: "inspect describe reads the accessibility tree: labels, roles, values and frames of elements. Views without "
                    + "accessibility, classes, fonts and colors are not in it. For an app with a debug signature on an iPhone or iPad "
                    + "simulator a person sees them with 3D 뷰 검사 in GestureHub, or with Debug View Hierarchy in Xcode",
                "inspect", #"{"action":"describe","token":"T","full":true}"#),
        missing("inspect", "app_audio", "Hear, record or check the sound of an app",
                ["audio", "music", "speaker", "mute", "listen", "volume level", "sound output", "transcribe"],
                because: "no action of any area records or reads sound, and gesturectl record has none. input button changes the volume of "
                    + "the simulator",
                "input", #"{"action":"button","token":"T","button":"volumeUp"}"#),
        missing("input", "key_shortcut", "Press a keyboard shortcut with Command, Control or Option on a simulator",
                ["press command s", "command key", "ctrl", "key combination", "hotkey", "modifier", "select all", "copy shortcut", "undo shortcut"],
                because: "gesturectl hid presses one key, and input type only types text. Use the menu of the app or a gesture. A person can press "
                    + "shortcuts with Control or Option, not Command, on the keyboard of the Mac in the window of GestureHub. For a Mac "
                    + "app act has press_key, for a page browser key",
                command: ["hid", "7", "40"]),
        missing("input", "clear_text", "Clear a text field or replace its text on a simulator or a real device",
                ["empty the field", "erase text", "delete text", "backspace", "overwrite", "remove characters", "select all"],
                because: "input type and physical type only add text. Tap the clear button of the field when inspect describe shows one, "
                    + "or press Backspace once for each character with gesturectl hid 7 42. A person can replace the text of a field on a "
                    + "simulator in the accessibility tab of GestureHub. act set_value and browser fill replace text on the Mac and in a page",
                command: ["hid", "7", "42"]).with { $0.scope = ["simulator", "device", "iPhone", "iPad", "watch", "real", "phone"] },
        missing("gesture", "record_touches", "Record what a person does on the screen and play it again",
                ["macro", "capture my taps", "record steps", "replay touches", "teach", "learn", "recorder", "watch me"],
                because: "no action records touches. A person can record touches on a simulator in the window of GestureHub (⇧⌘R) and save them "
                    + "as a scenario file, which app scenario plays. gesturectl record records only a video. browserctl record saves the "
                    + "commands of a chromium session",
                "app", #"{"action":"scenario","token":"T","path":"/tmp/demo.json"}"#)
    ]
}
