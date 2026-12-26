import GestureCore
import HubCatalog
import SimulatorCoordination

/// These are also the names and spellings that the old lists have to account for.
package enum DeviceEntries {
    package static let entries = (DeviceAction.allCases.map(\.entry)
        + LibraryAction.allCases.map(\.entry)
        + InspectorAction.allCases.map(\.entry)
        + PhysicalAction.allCases.map(\.entry)
        + DeviceCommand.allCases.map(\.entry)
        + DeviceUnsupported.allCases.map(\.entry) + MissingFeatures.devices).map(UserWords.added(to:))

    package static let summaries = [
        "device": "Find, lease, start, stop or pause simulators. Sessions, queues, handoff, budget, saved states and warm pool.",
        "library": "Xcode runtimes, simulator models and profiles, new simulators and Watch pairing.",
        "webinspector": "Inspect a web page in an app on a leased simulator or allowed USB device. Start with list.",
        "physical": "Real iPhone, iPad or Apple Watch. List, allow one. HID in portrait points, XCTest in app fractions. Screenshots, sensors."
    ]

    static func tool(_ tool: String, _ action: String, _ purpose: String, _ shape: Shape = [],
                     legacy: String? = nil, example: String = "", words: [String] = [], commands: [CommandUse] = []) -> Entry {
        Entry(tool, action, purpose, shape).with { entry in
            entry.lists = Simulator.mcp
            if let legacy {
                entry.lists.insert(.legacy)
                entry.old = [OldName(legacy, on: [.legacy])]
            }
            entry.examples = ["{\"action\":\"\(action)\"" + (example.isEmpty ? "" : "," + example) + "}"]
            entry.keywords = words
            entry.commands = commands
        }
    }

    static func flag(_ key: String, _ description: String, _ word: String? = nil) -> Parameter {
        Parameter(key, .boolean, description).with { field in
            field.fallback = false
            if let word { field.command = [.flag(word)] }
        }
    }

    static func argument(_ key: String, _ description: String, required: Bool = true) -> Parameter {
        Parameter(key, .string, description, required: required).with { $0.command = [.argument(key)] }
    }

    static func option(_ key: String, _ description: String, _ word: String, _ type: ValueType = .string) -> Parameter {
        Parameter(key, type, description).with { $0.command = [.option(word)] }
    }

    static let takeover = flag("force", "Only the person may take a simulator from another caller. "
        + "This ends the other lease and invalidates its token immediately. "
        + "Try handoff first. Never force as an agent. Protection still applies", "--force").with { $0.lists = [.command, .web] }
    static let force = Simulator.onlyCommand(takeover)
    static let named = "Name the simulator with --udid, --lease, GESTUREHUB_LEASE or GESTUREHUB_UDID. "
        + "Without one of them the command is refused."
    static let noBudget = "This command does not check the boot budget. Run gesturectl budget --would-boot first."
    static let release = "With --udid and --force, GESTUREHUB_LEASE is not used. A token for a different simulator is refused. "
        + "Use handoff request first. Forcing release ends the other agent's lease. Its token stops working at once "
        + "and its next call fails. The simulator stays on."
    static let identity = "Give each agent its own name with --owner or GESTUREHUB_AGENT. Callers with the same name share a lease."
    static let consent = "An agent must not use this without the consent of the person. Give the simulator as an argument or "
        + "with --udid. This command does not choose one. An unknown or ambiguous name is refused."

    static let family = Parameter("family", .choice([
        Choice("iPhone", old: ["iPhone", "phone", "폰"]), Choice("iPad", old: ["iPad", "pad", "패드"]),
        Choice("watch", old: ["watch", "Apple Watch", "apple watch", "워치"]),
        Choice("tv", old: ["tv", "Apple TV", "apple tv", "appletv", "티비"]),
        Choice("vision", old: ["vision", "Apple Vision Pro", "Apple Vision", "apple vision", "vision pro", "비전"])
    ]), "Simulator family").with { field in
        field.ignoresCase = true
        field.oldChoicesOn = [.new, .web]
        field.command = [.option("--family")]
    }

    static let runtime = "Full installed runtime name or identifier, or platform for its latest available version"
    static let oldRuntime = "Part of the runtime name, ignoring case"
    static let filters = [
        option("name", "Part of the device name or model, ignoring case", "--name").with {
            $0.old = [OldSpelling("model", on: [.web])]
        },
        option("runtime", "", "--runtime").with {
            $0.notes = [.new: runtime, .simulator: oldRuntime, .legacy: oldRuntime, .command: oldRuntime, .web: oldRuntime]
        },
        family
    ]

    static let ttl = option("ttl_seconds", "Lease lifetime between renewals", "--ttl", .number(LeaseStore.ttlRange)).with {
        $0.unit = "seconds"
        $0.fallback = .number(LeaseStore.defaultTTL)
        $0.old = [OldSpelling("ttl", on: [.web])]
    }
    static let udid = Parameter("udid", .string, "Simulator identifier", required: true)
    static let boot = flag("boot", "Start the device after creating it", "--boot")
    static let leaseNote = "Use --lease or GESTUREHUB_LEASE, or the command waits for a short lease (--wait, default "
        + "\(Int(SimulatorLimits.leaseWait)) s). A protected device is refused even with a lease."
    static let output = Simulator.onlyCommand(argument("file", "Output path. Replaces an existing file"))
}
