import GestureCore
import HubCatalog

/// The actions of the tool `app`.
enum AppAction: String, CaseIterable, Sendable {
    case launch
    case terminate
    case install
    case openURL = "open_url"
    case location
    case push
    case privacy
    case statusBar = "status_bar"
    case uiGet = "ui_get"
    case uiAppearance = "ui_appearance"
    case uiContentSize = "ui_content_size"
    case uiContrast = "ui_contrast"
    case photos
    case scenario
    case sensorReplay = "sensor_replay"
    case net
    case appCache = "app_cache"
    case env
    case fidelity

    var entry: Entry {
        switch self {
        case .launch: Self.launchEntry
        case .terminate: Self.terminateEntry
        case .install: Self.installEntry
        case .openURL: Self.openURLEntry
        case .location: Self.locationEntry
        case .push: Self.pushEntry
        case .privacy: Self.privacyEntry
        case .statusBar: Self.statusBarEntry
        case .uiGet: Self.uiGetEntry
        case .uiAppearance: Self.uiAppearanceEntry
        case .uiContentSize: Self.uiContentSizeEntry
        case .uiContrast: Self.uiContrastEntry
        case .photos: Self.photosEntry
        case .scenario: Self.scenarioEntry
        case .sensorReplay: Self.sensorReplayEntry
        case .net: Self.netEntry
        case .appCache: Self.appCacheEntry
        case .env: Self.envEntry
        case .fidelity: Self.fidelityEntry
        }
    }

    // MARK: Starting and installing

    private static let launchEntry = Entry.simulator("app", "launch", "Start an installed app and wait until it is on the screen", [
        Simulator.bundleID.with { $0.command = [] }, Simulator.describe
    ], legacy: "launch_app").with { entry in
        entry.keywords += ["open", "run", "start", "activate"]
        entry.distinctions = [Distinction("gesturectl app launch", "installs the newest build of a missing app first, and does "
            + "not wait for the animation")]
        entry.effect = Effect(proves: "the app was started. The call waits up to 8.5 s for the end of the opening animation")
        entry.examples = [
            #"{"action":"launch","token":"T","bundle_id":"com.example.app","describe":true}"#,
            #"{"action":"launch","token":"T","bundle_id":"com.example.app"}"#
        ]
    }

    private static let terminateEntry = Entry.simulator("app", "terminate", "Stop an app", [
        Simulator.bundleID.with { $0.command = [] }
    ], legacy: "terminate_app").with { entry in
        entry.keywords += ["kill", "quit", "close", "stop"]
        entry.effect = Effect(proves: "the system took the order", unproved: "whether the app still runs; inspect ps lists it")
        entry.examples = [#"{"action":"terminate","token":"T","bundle_id":"com.example.app"}"#]
    }

    private static let installEntry = Entry.simulator("app", "install", "Install an app that was built for the simulator", [
        Parameter("path", .string, "The .app folder, or an .ipa for the simulator", required: true).with { $0.command = [.argument("app")] }
    ], legacy: "install_app").with { entry in
        entry.keywords += ["add", "deploy", "build", "bundle", "update"]
        entry.distinctions = [
            Distinction("app app_cache", "skips an app whose code did not change since its last install", on: Simulator.allMCP),
            Distinction("app app_cache", "compares the code of an app with that of its last install. Only app-cache install with "
                + "--if-changed skips an app that did not change", on: [.command])
        ]
        entry.effect = Effect(changes: "replaces an installed version of the same app and keeps its data", proves: "the system installed it",
                              unproved: "whether the app starts")
        entry.examples = [#"{"action":"install","token":"T","path":"/tmp/Demo.app"}"#]
        entry.commands = [CommandUse("app install", example: ["/tmp/Demo.app"])]
    }

    private static let openURLEntry = Entry.simulator("app", "open_url", "Open a web address or a deep link", [
        Parameter("url", .string, "", required: true), Simulator.describe
    ], legacy: "open_url").with { entry in
        entry.keywords += ["deeplink", "link", "universal", "scheme", "safari", "browser", "website"]
        entry.effect = Effect(proves: "the system took the address; not which app opened")
        entry.examples = [#"{"action":"open_url","token":"T","url":"myapp://home"}"#]
    }

    private static let photosEntry = Entry.simulator("app", "photos", "Add pictures and videos to the photo library", [
        Parameter("paths", .list(of: .string, count: 1...SimulatorLimits.open), "Files on this Mac", required: true)
            .with { field in
                field.old = [OldSpelling("paths"), OldSpelling("path", type: .string, .single)]
                field.command = [.rest("file")]
            }
    ]).with { entry in
        entry.keywords += ["image", "video", "media", "camera", "roll", "seed", "gallery", "import"]
        entry.effect = Effect(proves: "added counts the files that the system took",
                              unproved: "whether the photo library shows them")
        entry.examples = [#"{"action":"photos","token":"T","paths":["/tmp/a.png"]}"#]
        entry.commands = [CommandUse("photos", example: ["/tmp/a.png", "/tmp/b.mov"])]
    }

    // MARK: What the app sees

    private static func degrees(_ name: String, _ range: ClosedRange<Double>) -> Parameter {
        Parameter(name, .number(range), "", required: true).with { $0.unit = "degrees" }
    }

    static let latitude = degrees("latitude", SimulatorLimits.latitude)
    static let longitude = degrees("longitude", SimulatorLimits.longitude)

    private static let locationEntry = Entry.simulator("app", "location", "Set the place that the simulator reports", [
        latitude, longitude
    ], legacy: "set_location").with { entry in
        entry.keywords += ["gps", "position", "coordinates", "map", "geolocation", "fake"]
        entry.distinctions = [Distinction("app sensor_replay", "works only in an app with the SensorReplay package")]
        entry.effect = Effect(changes: "the place of every app; it stays until the next change", proves: "the system took it",
                              unproved: "whether an app read it, and whether it stays after a restart of the simulator")
        entry.examples = [#"{"action":"location","token":"T","latitude":37.5665,"longitude":126.978}"#]
    }

    private static let pushEntry = Entry.simulator("app", "push", "Send a push notification to an app on the simulator", [
        Simulator.bundleID.with { $0.command = [] },
        Parameter("payload", .union([.anyObject, .string]), "The APNs message, as an object or as JSON text", required: true)
    ]).with { entry in
        entry.keywords += ["notification", "apns", "remote", "alert", "badge"]
        entry.effect = Effect(proves: "the system took the message; not that a banner was shown")
        entry.examples = [
            #"{"action":"push","token":"T","bundle_id":"com.example.app","payload":{"aps":{"alert":"Hello"}}}"#
        ]
    }

    static let service = Parameter("service", .string, "A name of simctl privacy, such as photos, camera, microphone, "
        + "contacts, calendar, location, all")

    private static let privacyEntry = Entry.simulator("app", "privacy", "Give an app a permission, or take it away", [
        service.with { $0.presence = .required },
        Simulator.bundleID.with { $0.command = [] },
        Parameter("grant", .boolean, "false takes it away").with { $0.fallback = true }
    ]).with { entry in
        entry.keywords += ["permission", "allow", "deny", "revoke", "access", "authorization", "tcc", "camera", "photos"]
        entry.effect = Effect(changes: "some changes end the app when it runs", proves: "simctl privacy took it", unproved: "the permission that the app has now")
        entry.examples = [
            #"{"action":"privacy","token":"T","service":"photos","bundle_id":"com.example.app"}"#,
            #"{"action":"privacy","token":"T","service":"camera","bundle_id":"com.example.app","grant":false}"#
        ]
    }

    // MARK: Files that hold steps

    private static func file(_ name: String) -> CommandForm { .argument(name) }

    private static let scenarioEntry = Entry.simulator("app", "scenario", "Run a file of steps and check the screen", [
        Parameter("path", .string, "The scenario file", required: true).with { field in
            field.document = SimulatorDocument.scenarioName
            field.command = [file("scenario.json")]
        },
        Simulator.onlyCommand(Parameter("junit", .string, "Writes a JUnit report, also when the run is cancelled; replaces an existing file"))
            .with { $0.command = [.option("--junit")] },
        Simulator.onlyCommand(Parameter("artifacts", .string, "Folder for the pictures of captureScreenshot, of failed steps and of "
            + "differences; replaces files of the same name. Without it <file without .json>.results")).with { field in
            field.command = [.option("--artifacts")]
        },
        Simulator.onlyCommand(Parameter("update_baselines", .boolean, "Replaces the baseline pictures in <file without .json>.baselines "
            + "with the screen")).with { field in
            field.fallback = false
            field.destroys = true
            field.command = [.flag("--update-baselines")]
        },
        Simulator.onlyCommand(Parameter("all_devices", .boolean, "On every booted simulator, one after another")).with { field in
            field.fallback = false
            field.command = [.flag("--all-devices")]
        }
    ], legacy: "run_scenario").with { entry in
        entry.keywords += ["script", "steps", "test", "automation", "replay", "macro", "batch", "sequence", "junit", "ci"]
        entry.effect = Effect(changes: "what the steps do. A missing baseline picture is saved in <file without .json>.baselines "
            + "and its step is recorded. Pictures go to <file without .json>.results: those of captureScreenshot, and for a "
            + "failed step <number>-failure.png, <name>-actual.png and <name>-diff.png. They replace files of the same name; other old pictures stay",
                              proves: "failures counts the steps that failed; each step is passed, failed, skipped or recorded")
        entry.examples = [#"{"action":"scenario","token":"T","path":"/tmp/demo.json"}"#]
        entry.commands = [CommandUse("run", example: ["/tmp/demo.json", "--junit", "/tmp/report.xml"])]
    }

    private static let sensorReplayEntry = Entry.simulator(
        "app", "sensor_replay", "Give an app that contains the package SensorReplay a timeline of sensor values: motion, workout, location, "
            + "microphone, camera", [
            Simulator.bundleID,
            Parameter("timeline", .union([.anyObject, .string]), "The timeline itself, or the path of its file", required: true)
                .with { field in
                    field.document = SimulatorDocument.timelineName
                    // Their code took the JSON text too.
                    field.documentText = Simulator.old
                    // A command takes the file only.
                    field.old = [OldSpelling("timeline"), OldSpelling("path", type: .string),
                                 OldSpelling("timeline", on: [.command], type: .string).saying("The path of the file")]
                    field.command = [file("timeline.json")]
                },
            Simulator.onlyCommand(Parameter("device", .string, "A physical device instead of a simulator")).with { field in
                field.command = [.option("--device")]
            }
        ]).with { entry in
        entry.needs = [.lease, .state("an app that reads the timeline with the package SensorReplay")]
        entry.distinctions = [
            Distinction("app location", "sets the place for every app, without a package", on: Simulator.allMCP),
            Distinction("app env", "sets the place for every app with --location, without a package", on: [.command])
        ]
        entry.keywords += ["heart", "rate", "steps", "accelerometer", "gyroscope", "gps", "route", "healthkit", "fake", "mock"]
        entry.effect = Effect(changes: "a file in the Documents folder of the app",
                              proves: "the file is there, not that the app read it")
        entry.examples = [
            #"{"action":"sensor_replay","token":"T","bundle_id":"com.example.app","timeline":"/tmp/run.json"}"#
        ]
        entry.commands = [CommandUse("sensor-replay", example: ["com.example.app", "/tmp/run.json"])]
    }
}
