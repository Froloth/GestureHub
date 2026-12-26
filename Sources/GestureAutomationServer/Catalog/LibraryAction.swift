import HubCatalog
import SimulatorEngine

enum LibraryAction: String, CaseIterable, Sendable {
    case runtimes, deviceTypes = "device_types", create = "create_device", install = "install_runtime"
    case status = "job_status", cancel = "cancel_job", catalog, update = "update_catalog", pair

    private typealias D = DeviceEntries
    private static let installed = "An identifier suffix such as iOS-27-0 also works."
    private static let type = "Simulator model by full identifier, name ignoring case, or identifier suffix. "
        + "Spaces can stand for hyphens. The first suffix match wins."
    private static let jobs = "Use a job ID from this server. Another process or CLI cannot look it up."
    private static let jobID = Parameter("job_id", .string, "Identifier returned when the installation started")

    var entry: Entry {
        switch self {
        case .runtimes:
            return D.tool("library", rawValue, "List installed simulator runtimes or Apple's downloads", [
                D.flag("available", "Fetch Apple's mobile asset index for this Mac instead. Groups by build and marks installed builds", "--available"),
                D.flag("include_beta", "Include beta, release candidate and seed downloads. Without it they are absent", "--beta").with {
                    $0.notes = [.simulator: "Has an effect only with available:true.", .legacy: "Has an effect only with available:true.",
                                .command: "Has an effect only with --available."]
                    $0.needs = [Rule("available", is: true, when: true, on: [.new])]
                }
            ], legacy: "list_runtimes", example: #""available":true,"include_beta":true"#,
                          words: ["versions", "OS", "downloadable", "beta", "download", "iOS", "Xcode", "installed", "size", "candidate", "seed"],
                          commands: [CommandUse("runtimes", example: ["--available"])]).with {
                for list in Simulator.allMCP { $0.notes[list] = "size is there only with available:true. It is the size of the download in bytes, not the disk space of an installed runtime." }
                $0.limits = [Limit("download index request timeout", 30, "s")]
                $0.effect = Effect(unproved: "that each runtime can be installed or booted")
            }
        case .deviceTypes:
            return D.tool("library", rawValue, "List the iPhone, iPad, Apple Watch, Apple TV and Apple Vision Pro models "
                          + "for new simulators, with identifiers and profile features", [
                D.family, D.option("runtime", D.runtime + ". Only models listed as supported by that runtime", "--runtime")
            ], legacy: "list_device_types", example: #""family":"watch""#, words: ["compatibility", "supported", "available", "device type", "model", "create"],
                          commands: [CommandUse("devicetypes", example: ["--family", "watch"])]).with {
                $0.notes = Self.runtimeNotes
                $0.effect = Effect(unproved: "whether a device exists or input works. An empty compatibility list gives no models.")
            }
        case .create:
            return D.tool("library", rawValue, "Create a new simulator of a particular iPhone, iPad, Apple Watch, "
                          + "Apple TV or Apple Vision Pro model", [
                D.argument("name", "New simulator name. Surrounding whitespace is removed"),
                D.argument("device_type", Self.type), D.argument("runtime", D.runtime), D.boot
            ], legacy: "create_device", example: #""name":"QA","device_type":"iPhone 16","runtime":"iOS""#,
                          words: ["make", "new", "add", "budget", "simulator"],
                          commands: [CommandUse("create", example: ["QA", "iPhone 16", "iOS"])]).with {
                $0.notes = Self.runtimeNotes
                $0.notes[.new] = "Booting requires room in the boot budget."
                $0.notes[.command, default: ""] += " " + D.noBudget
                $0.needs = [.state("an available runtime compatible with the device type")]
                $0.effect = Effect(changes: "The new simulator is not leased. No action deletes this simulator later. "
                    + "A boot waits until the simulator starts, with no time limit. A failed boot can leave the new device in the list.",
                                   proves: "simctl returned a UDID", unproved: "whether an app can launch")
            }
        case .install:
            return D.tool("library", rawValue, "Download and install a simulator runtime with Xcode", [
                Parameter("platform", .choice(SimPlatform.allCases.map { Choice($0.rawValue, old: Self.aliases($0)) }),
                          "Platform to download", required: true).with {
                    $0.ignoresCase = true
                    $0.oldChoicesOn = [.new]
                    $0.command = [.argument("platform")]
                },
                D.option("build", "Apple build number. Omit for the latest selected by Xcode", "--build"),
                Self.dryRun
            ], legacy: "install_runtime", example: #""platform":"iOS","dry_run":true"#,
                          words: ["OS", "add", "version", "background"],
                          commands: [CommandUse("runtime install", example: ["iOS", "--dry-run"])]).with {
                $0.effect = Effect(changes: "Unless previewed, downloads files and installs a runtime on this Mac. The download needs network access and several GB.",
                                   unproved: "that a preview command will succeed")
                let job = "Returns a job ID immediately unless dry_run is true. The installation continues while GestureHub.app serves it. "
                    + "With mcp --no-app, keep the session open."
                let size = " See the size first with library runtimes and available:true. Read progress with library job_status."
                $0.notes = [.new: job + size, .simulator: job + size,
                            .legacy: job + " See the size first with list_runtimes and available:true. Read progress with runtime_job_status.",
                            .command: Self.blocking + " See the size first with gesturectl runtimes --available."]
            }
        case .status:
            return D.tool("library", rawValue, "Read installation progress. Omit job_id for running jobs and the last 20 finished jobs on this server, newest first", [Self.jobID],
                          legacy: "runtime_job_status", words: ["runtime", "poll", "install", "download", "finished", "check progress", "installation"]).with {
                $0.effect = Effect(proves: "the latest reported state. Progress is a fraction or null. Check finished and succeeded. "
                    + "message has the last output line or failure reason. A cancelled job has finished true and succeeded false",
                                   unproved: "that a simulator can boot")
                $0.needs = [.state(Self.jobs)]
            }
        case .cancel:
            return D.tool("library", rawValue, "Request cancellation of a runtime installation", [
                Self.jobID.with { $0.presence = .required }
            ], legacy: "cancel_runtime_job", example: #""job_id":"abc12345""#, words: ["stop", "abort", "download", "install", "runtime"]).with {
                $0.needs = [.state(Self.jobs)]
                $0.effect = Effect(changes: "Only the session that started the job can cancel it while that session lives. "
                    + "Afterwards any session can. An already finished job reports that nothing was cancelled.",
                                   unproved: "that the job stopped or downloaded files were removed")
            }
        case .catalog:
            return D.tool("library", rawValue, "Show device profile catalog status or resolve one simulator model", [
                D.argument("device_type", Self.type, required: false).with { $0.presence = .requiredOn([.command]) },
                Simulator.onlyCommand(D.flag("builtin", "Print the entire built-in JSON instead of status", "--builtin"))
            ], legacy: "device_catalog", words: ["features", "buttons", "revision", "HID", "profiles"],
                          commands: [CommandUse("catalog", takes: []), CommandUse("catalog show", takes: ["builtin"]),
                                     CommandUse("catalog resolve", "Show the profile and button usages for a model",
                                                example: ["iPhone 16"], takes: ["device_type"])]).with {
                $0.effect = Effect(unproved: "hardware support. Profiles describe expected features.")
                let types = "Unknown device types are refused. The error gives near names."
                for list in Simulator.allMCP { $0.notes[list] = types + " Omit device_type for status. The status gives the address in use." }
                $0.notes[.command] = types + " gesturectl catalog show prints the address and the path of the file."
            }
        case .update:
            return D.tool("library", rawValue, "Fetch and apply the simulator device profile catalog", [
                Simulator.onlyCommand(D.option("url", "Override the configured URL with a URL or local file path", "--url"))
            ], legacy: "update_device_catalog", words: ["download", "revision", "refresh", "cache"],
                          commands: [CommandUse("catalog update")]).with {
                $0.effect = Effect(changes: "Records the check even on failure. A valid download replaces the cached file even if older. "
                    + "Only a revision above the built-in one takes precedence.",
                                   unproved: "that running processes reloaded the profiles")
                for list in Simulator.mcp { $0.notes[list] = "library catalog without device_type gives the address in use." }
                $0.notes[.legacy] = "device_catalog without device_type gives the address in use."
                $0.notes[.command] = "GESTUREHUB_CATALOG_URL or --url sets the address."
                $0.limits = [Limit("remote request timeout", 20, "s")]
            }
        case .pair: return Self.pairEntry
        }
    }

    static let dryRun = DeviceEntries.flag("dry_run", "Show the command without running it", "--dry-run")
    static let blocking = "Waits for completion. Ctrl-C requests cancellation. No job ID is issued."
    private static let runtimeNotes: [ToolList: String] = [.simulator: installed, .legacy: installed, .command: installed]

    private static func aliases(_ platform: SimPlatform) -> [String] {
        switch platform {
        case .iOS: ["iOS", "iphone", "ipad"]
        case .watchOS: ["watchOS", "watch"]
        case .tvOS: ["tvOS", "tv", "appletv"]
        case .visionOS: ["visionOS", "xros", "vision"]
        }
    }

    private static let pairID = D.argument("pair_udid", "Pair ID from the pair list, distinct from either device ID").with {
        $0.old = ["udid"]
    }
    private static let pairEntry = Entry("library", "pair", "Manage Watch and iPhone simulator pairings", Shape(
        by: Parameter.selector("op").with { $0.fallbacks[.simulator] = "list" }, [
            Variant("list", "Show pair identifiers, members and active state"),
            Variant("create", "Pair compatible simulators and return the pair ID", [
                D.argument("watch_udid", "Apple Watch simulator UDID or unique name").with { $0.old = ["udid"] },
                D.argument("phone_udid", "iPhone simulator UDID or unique name").with { $0.old = ["name"] }
            ]),
            Variant("unpair", "Remove the pairing", [pairID]),
            Variant("activate", "Make this the active pairing", [pairID])
        ])).with {
        $0.lists = [.new, .simulator, .web]
        $0.old = [OldName("pairs", on: [.web], preset: ["op": "list"])]
        $0.keywords = ["link", "companion", "watchOS", "disconnect", "Apple", "connect", "iPhone", "Watch", "simulator"]
        $0.effect = Effect(changes: "Except for list, changes Xcode pairing state. Neither device may be protected or leased by another caller. "
            + "You need no lease.",
                           unproved: "whether apps have synced")
        $0.examples = [
            #"{"action":"pair","op":"list"}"#,
            #"{"action":"pair","op":"create","watch_udid":"W","phone_udid":"P"}"#,
            #"{"action":"pair","op":"unpair","pair_udid":"A"}"#,
            #"{"action":"pair","op":"activate","pair_udid":"A"}"#
        ]
        $0.notes[.command] = "Give --owner to use leases acquired under that name. An explicit --lease must belong to a member. "
            + "GESTUREHUB_LEASE is ignored unless its live lease belongs to a member."
        $0.commands = [CommandUse("pair", preset: ["op": "list"]), CommandUse("pair list", preset: ["op": "list"]),
                       CommandUse("pair create", example: ["W", "P"], preset: ["op": "create"]),
                       CommandUse("pair unpair", example: ["A"], preset: ["op": "unpair"]),
                       CommandUse("pair activate", example: ["A"], preset: ["op": "activate"])]
    }
}
