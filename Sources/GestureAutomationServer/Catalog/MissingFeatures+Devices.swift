import HubCatalog

/// What the tools for machines and for real devices do not have.
extension MissingFeatures {
    static let machines = [
        missing("device", "clone", "Copy a simulator as a second one in one step, or move it to another Mac",
                ["duplicate", "clone", "export", "import", "backup", "template", "transfer", "same data", "twin"],
                because: "device saved keeps and restores named copies of the data of one simulator. op save and then op restore without "
                    + "to_udid make a second simulator with that data. Outside GestureHub, one step does it for a "
                    + "simulator that is shut down: xcrun simctl clone <udid> <name>",
                "library", #"{"action":"create_device","name":"QA","device_type":"iPhone 16","runtime":"iOS"}"#),
        missing("device", "other_systems", "Control Android, Windows, Linux or another Mac",
                ["android", "emulator", "adb", "pixel", "galaxy", "windows", "linux", "pc", "remote mac", "vnc", "ssh", "virtual machine",
                 "cloud device", "browserstack", "appium", "flutter driver"],
                because: "GestureHub works with Apple simulators, real iPhone, iPad and Apple Watch, the apps of this Mac and browsers on this "
                    + "Mac. It has no driver for other systems and uses neither Appium nor adb",
                "device", #"{"action":"list"}"#)
    ]

    /// Another action does it on a simulator, so the query must name a real device.
    static let phones = realDevice.map { entry in
        entry.with { $0.scope = ["real", "physical", "actual", "hardware", "USB", "cable", "connected", "plugged"] }
    }

    private static let realDevice = [
        missing("physical", "device_location", "Fake the GPS location of a real iPhone, iPad or Apple Watch",
                ["position", "spoof", "simulate", "route", "coordinates", "latitude", "move", "place"],
                because: "app location is for simulators. physical sensor_replay gives a place only to an app with the package SensorReplay. "
                    + shell + "device simulate location coordinate --device <UUID> --latitude <n> --longitude <n> sets it for every app, and "
                    + "clear in place of coordinate ends it",
                "physical", #"{"action":"list"}"#),
        missing("physical", "device_settings",
                "Change dark mode, text size, contrast, VoiceOver, language, status bar or orientation of a real iPhone or iPad",
                ["appearance", "light mode", "dynamic type", "landscape", "rotate", "locale", "time zone", "brightness", "wifi",
                 "bluetooth", "airplane mode", "clean status bar", "settings"],
                because: "the actions of app for settings are for simulators. " + shell + "device settings appearance has --mode, --text-size and "
                    + "--increase-contrast. device settings voiceover --enable, device simulate statusBar and device orientation set landscapeLeft "
                    + "do others, if the device supports them. Language, "
                    + "time zone and networks are in Settings; ask the person",
                "physical", #"{"action":"screenshot"}"#),
        missing("physical", "device_permissions", "Grant or reset a permission of an app on a real device, or answer its alert",
                ["allow the camera on a real iPhone", "privacy", "camera access", "photos access", "notification permission", "prompt", "system alert", "dialog"],
                because: "app privacy is for simulators, and no tool changes permissions on a real device. The person decides in the alert or in Settings. "
                    + "On an iPhone physical tap can press a button that you see in a picture; do that only when the person agreed",
                "physical", #"{"action":"screenshot"}"#),
        missing("physical", "device_files", "Copy files, photos or the clipboard to or from a real iPhone, iPad or Apple Watch",
                ["transfer", "pasteboard", "container", "documents", "upload", "download", "airdrop", "pull", "push file", "paste", "copy"],
                because: "only the timeline of physical sensor_replay is copied. " + shell + "device copy from or copy to with --domain-type "
                    + "appDataContainer --domain-identifier <bundle-id> copies files of a development app, and device pasteboard copy or paste "
                    + "uses the clipboard. There is no way to add photos",
                "physical", #"{"action":"list"}"#),
        missing("physical", "device_logs",
                "Read logs, crash reports, network requests, processes or CPU use of a real device, or record its screen as a video",
                ["record a video of a real iPhone", "console", "oslog", "crash log", "profile", "instruments", "traffic", "syslog", "screen recording", "movie", "running apps",
                 "memory", "leaks", "xctrace", "performance"],
                because: "inspect and app net are for simulators. webinspector reads console and network of a web page over USB. " + shell
                    + "device info processes lists processes, device copy from --domain-type systemCrashLogs copies crash reports, device capture "
                    + "screenrecording --destination <file.mp4> --duration <seconds> records a video and device sysdiagnose collects everything. xcrun xctrace record --device <UDID> "
                    + "measures, and the app Console on the Mac shows the log",
                "physical", #"{"action":"screenshot"}"#),
        missing("physical", "device_network",
                "Record, fake, block or slow down the network requests of an app on a real device",
                ["mock an API response", "response body", "traffic", "http", "intercept", "stub", "proxy", "api calls", "slow connection",
                 "offline", "charles"],
                because: "app net works on iPhone and iPad simulators only. webinspector network reads the requests of an inspectable web view over "
                    + "USB and changes none. For other apps the person can set up a proxy, or a condition of the network in Settings, "
                    + "Developer",
                "webinspector", #"{"action":"list"}"#),
        missing("physical", "device_events", "Simulate Face ID, Touch ID, a shake or a push notification on a real device",
                ["biometrics", "fingerprint", "faceid", "motion", "apns", "alert", "badge", "memory warning"],
                because: "input biometric, input shake and app push are for simulators. " + shell + "device simulate biometrics --success "
                    + "does the first ones. Its shake works only on simulators. A push to a real device goes through the servers of Apple and "
                    + "needs the key of the app",
                "physical", #"{"action":"list"}"#),
        missing("physical", "device_compare", "Compare the screen of a real device with a saved picture, read text in it, check its accessibility or run a file of steps",
                ["visual regression", "ocr", "baseline", "recognize text", "audit", "a11y", "diff", "scenario", "steps file"],
                because: "inspect compare, inspect ocr, inspect audit and app scenario need a simulator. Take a picture with physical screenshot and look at it. "
                    + "After xctest_start, a ready runner reads the labels of the app in front with xctest_describe",
                "physical", #"{"action":"screenshot"}"#)
    ]

    private static let shell = "Outside GestureHub, xcrun devicectl does it with --device <UUID>: "

    static func missing(_ tool: String, _ name: String, _ purpose: String, _ words: [String], because reason: String,
                        _ nearest: String, _ input: String) -> Entry {
        entry(tool, name, purpose, words, reason, .call(Call(nearest, input)))
    }

    static func missing(_ tool: String, _ name: String, _ purpose: String, _ words: [String], because reason: String,
                        command: [String]) -> Entry {
        entry(tool, name, purpose, words, reason, .command(command))
    }

    private static func entry(_ tool: String, _ name: String, _ purpose: String, _ words: [String], _ reason: String,
                              _ nearest: Nearest) -> Entry {
        Entry.unsupported(tool, name, purpose, because: reason, nearest: nearest).with { $0.phrases = words }
    }
}
