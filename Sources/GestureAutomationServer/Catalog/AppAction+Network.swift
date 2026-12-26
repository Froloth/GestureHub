import GestureCore
import HubCatalog

/// Requests of an app, and installs that skip an app that did not change.
extension AppAction {
    private static let urlRule = "Part of the address in any case, or a pattern with * for the whole address"
    private static let started = "an app that net capture started again"
    private static let app = Simulator.bundleID.with { $0.old = [OldSpelling("bundleID", on: [.web])] }

    private static let capture = Variant(
        "capture", "Record the HTTP and HTTPS requests that an app sends with URLSession or NSURLConnection. The app must be "
            + "started again for it, also to stop", [
            app,
            Parameter("enabled", .boolean, "Records the requests, or stops it once the app has ended").with { field in
                field.presence = .requiredOn([.new, .command])
                field.fallbacks = [.simulator: true, .web: true]
                field.needs = [Rule("relaunch", is: true, when: true, on: [.new])]
                field.command = [.onOff("enabled")]
            },
            Parameter("relaunch", .boolean, "Ends the app and starts it again now. To answer requests of its start, "
                      + "use mock_add before. Without it only the saved setting changes: "
                      + "no capture starts, and an app under capture goes on recording until it ends").with { field in
                field.fallback = false
                field.old = ["grant"]
                field.command = [.flag("--relaunch")]
            }
        ]).with { $0.needs = [.family([DeviceFamily.phone.label, DeviceFamily.pad.label])] }

    private static let log = Variant("log", "Read the requests that ended. No action clears them", [
        Parameter("bundle_id", .string, "Only this whole bundle ID, ignoring case").with { field in
            field.old = app.old
            field.command = [.option("--app"), .option("--bundle")]
        },
        Parameter("filter", .string, "In the address or the method").with { field in
            field.old = ["url"]
            field.command = [.option("--filter")]
        }
    ])

    private static let mockAdd = Variant("mock_add", "For an app under capture, answer requests without the server, or let them fail", [
        Parameter("url", .string, urlRule, required: true).with { $0.command = [.argument("url")] },
        Parameter("status", .integer(SimulatorLimits.mockStatus), "HTTP status").with { field in
            field.fallback = .integer(SimulatorDefault.mockSuccess)
            field.command = [.option("--status")]
        },
        Parameter("body", .union([.anyObject, .text]), "Text, or an object that is sent as JSON").with { field in
            field.old = [OldSpelling("payload", type: .string)]
            field.command = [.option("--body")]
        },
        Parameter("latency_ms", .integer(0...(SimulatorLimits.longestInputDuration * 1_000)), "Delay of the answer").with { field in
            field.unit = "milliseconds"
            field.lists = [.new, .command, .web]
            field.old = [OldSpelling("latencyMs", on: [.web])]
            field.command = [.option("--latency")]
        },
        Parameter("fail", .choice(SimulatorLimits.mockFailures.map { Choice($0) }), "Error instead of an answer").with { field in
            field.excludes = [Rule("status", because: "there is no answer"), Rule("body", because: "there is no answer")]
            field.command = [.option("--fail")]
        }
    ]).with { variant in
        variant.needs = [.state(started)]
        func order(_ command: String) -> String {
            "The first matching rule in \(command) order wins. Replacing the same URL moves it to the end."
        }
        func stay(_ command: String) -> String {
            " The rules are for every captured app on this simulator. They stay after a restart of the app, the simulator or "
                + "GestureHub, and after the lease ends, until \(command)."
        }
        variant.notes = [
            .new: "op capture with relaunch true starts it so", .simulator: "op capture with grant true starts it so",
            .command: "gesturectl net capture <bundle-id> on --relaunch starts it so"
        ]
        for list in [ToolList.new, .simulator] { variant.notes[list, default: ""] += ". " + order("mock_list") + stay("mock_clear") }
        variant.notes[.command, default: ""] += ". " + order("net mock-list") + stay("net mock-clear")
        variant.notes[.web] = order("net_mock_list") + stay("net_mock_clear")
    }

    static let netEntry = Entry.simulator("app", "net", "Record the network requests of an app that this action started again, or fake the answers", Shape(
        by: .selector("op", default: "log"), [
            capture,
            log,
            mockAdd,
            Variant("mock_list", "List the fake answers"),
            Variant("mock_clear", "Remove all fake answers")
        ])).with { entry in
        entry.keywords += ["network", "http", "https", "request", "response", "api", "mock", "stub", "intercept", "proxy",
                          "traffic", "offline", "timeout", "latency", "charles", "url"]
        entry.lists.insert(.web)
        entry.old = [
            OldName("net_capture", on: [.web], preset: ["op": "capture"], takes: ["bundle_id", "enabled", "relaunch"]),
            OldName("net_log", on: [.web], preset: ["op": "log"], takes: ["bundle_id", "filter"]),
            OldName("net_mock_add", on: [.web], preset: ["op": "mock_add"],
                    takes: ["url", "status", "body", "latency_ms", "fail"]),
            OldName("net_mock_list", on: [.web], preset: ["op": "mock_list"], takes: []),
            OldName("net_mock_clear", on: [.web], preset: ["op": "mock_clear"], takes: [])
        ]
        entry.effect = Effect(unproved: "WebSockets, WKWebView, Network.framework, sockets, background sessions "
            + "and sessions that replace protocolClasses; they are not seen")
        entry.limits = [Limit("requests that log returns, the last ones", SimulatorLimits.networkEvents)]
        entry.examples = [
            #"{"action":"net","token":"T","op":"capture","bundle_id":"com.example.app","enabled":true,"relaunch":true}"#,
            #"{"action":"net","token":"T","op":"log","filter":"/login"}"#,
            #"{"action":"net","token":"T","op":"mock_add","url":"/login","status":503,"body":{"error":"down"}}"#,
            #"{"action":"net","token":"T","op":"mock_add","url":"/login","fail":"timeout"}"#,
            #"{"action":"net","token":"T","op":"mock_list"}"#,
            #"{"action":"net","token":"T","op":"mock_clear"}"#
        ]
        entry.commands = [
            command("net capture", ["com.example.app", "on", "--relaunch"], "capture"),
            command("net log", ["--filter", "/login"], "log"),
            command("net", [], "log"),
            command("net mock-add", ["/login", "--status", "503", "--latency", "200"], "mock_add"),
            command("net mock-list", [], "mock_list"),
            command("net mock-clear", [], "mock_clear")
        ]
    }

    private static func command(_ words: String, _ example: [String], _ op: Constant) -> CommandUse {
        CommandUse(words, example: example, preset: ["op": op])
    }

    // MARK: Installing only what changed

    private static let folder = Parameter("path", .string, "The .app folder", required: true).with { field in
        field.command = [.argument("app")]
    }

    static let appCacheEntry = Entry.simulator(
        "app", "app_cache", "Install an app only when its code changed, or look at the code of an app", Shape(
            by: .selector("op", default: "inspect"), [
                Variant("inspect", "Read the LC_UUID of every binary in the app", [folder]),
                Variant("diff", "Compare the code with that of the last install by this action. Other installs do not count", [folder]),
                Variant("install", "Install the app, which replaces an installed one, and skip it when the code is the same", [
                    folder,
                    Parameter("force", .boolean, "true installs it in any case").with { field in
                        field.fallback = false
                        field.old = [
                            OldSpelling("enabled", .inverted)
                                .saying("true skips the installation when the code is the same, false installs in any case")
                        ]
                        field.fallbacks = [.command: true]
                        field.command = [.flag("--if-changed", is: false, saying: "skips the installation when the code of the "
                            + "app (LC_UUID) did not change. Without it the app is always installed")]
                    }
                ]).with { variant in
                    let command = "gesturectl app-cache install always installs, unless --if-changed is given"
                    let check = "Skipping requires matching LC_UUIDs in the last smart install and the currently installed app. Resources are not compared."
                    variant.notes = [.new: check + " " + command, .simulator: check + " " + command, .command: check]
                },
                Variant("clear", "Forget what was installed. Removes no app").with { variant in
                    variant.notes = [
                        .new: "Only for the simulator of the token", .simulator: "Only for the simulator of the token",
                        .command: "--udid with a name or a UDID, or --lease, selects one simulator, also one that is off. Without "
                            + "them for all simulators on this Mac; GESTUREHUB_UDID and GESTUREHUB_LEASE do not count here"
                    ]
                }
            ])).with { entry in
        entry.distinctions = [Distinction("app install", "installs in any case")]
        entry.keywords += ["install", "skip", "unchanged", "uuid", "macho", "binary", "faster", "incremental"]
        entry.effect = Effect(proves: "same code (LC_UUID)", unproved: "the resources of the app; they are not compared")
        entry.examples = [
            #"{"action":"app_cache","token":"T","op":"install","path":"/tmp/Demo.app"}"#,
            #"{"action":"app_cache","token":"T","op":"diff","path":"/tmp/Demo.app"}"#,
            #"{"action":"app_cache","token":"T","op":"inspect","path":"/tmp/Demo.app"}"#,
            #"{"action":"app_cache","token":"T","op":"clear"}"#
        ]
        entry.commands = [
            // The first one stands for the entry in other texts. It installs in any case, unless --if-changed is there. MCP
            // skips an app that did not change.
            CommandUse("app-cache install", "Install an app, which replaces an installed one, always or only when its code changed",
                       example: ["/tmp/Demo.app", "--if-changed"], preset: ["op": "install"]),
            command("app-cache inspect", ["/tmp/Demo.app"], "inspect"),
            command("app-cache diff", ["/tmp/Demo.app"], "diff"),
            command("app-cache clear", [], "clear")
        ]
    }
}
