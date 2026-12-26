import HubCatalog

/// All simulator tools and their commands, files and missing features.
package enum SimulatorCatalog {
    package static let entries = simulatorEntries + DeviceEntries.entries
    package static let deviceEntries = DeviceAction.allCases.map(\.entry)
        + DeviceCommand.allCases.filter { ![.add, .clear, .validate].contains($0) }.map(\.entry)
        + [DeviceUnsupported.delete.entry]

    package static let simulatorEntries: [Entry] = (GestureAction.allCases.map(\.entry)
        + InputAction.allCases.map(\.entry)
        + InspectAction.allCases.map(\.entry)
        + AppAction.allCases.map(\.entry)
        + SimulatorCommand.allCases.map(\.entry)
        + SimulatorDocument.allCases.map(\.entry)
        + SimulatorUnsupported.allCases.map(\.entry) + MissingFeatures.simulator).map(UserWords.added(to:))

    /// One line for each tool in the tool list.
    package static let summaries = [
        "physical": DeviceEntries.summaries["physical"]!,
        "webinspector": DeviceEntries.summaries["webinspector"]!,
        "library": DeviceEntries.summaries["library"]!,
        "device": DeviceEntries.summaries["device"]!,
        "gesture": "Touches on a leased simulator: tap, swipe, drag, pinch, rotate; eyes, hands and head on Apple Vision Pro. Screen fractions use the portrait screen.",
        "input": "Buttons, text, keyboards, rotation, Face ID, hinge, crown and TV remote of a leased simulator. After rotation, gestures still use the portrait screen.",
        "inspect": "Reads a leased simulator: screen, accessibility tree, text, logs, processes, CPU; waits; compares pictures.",
        "app": "Apps of a leased simulator: start, install, links, push, permissions, settings, network, scenarios, sensors."
    ]

    private static func option(_ name: String, _ type: ValueType, _ form: CommandForm, _ description: String) -> Parameter {
        Parameter(name, type, description).with { $0.command = [form] }
    }

    /// The options that every command of `gesturectl` takes, at any place.
    package static let commonOptions = [
        option("udid", .string, .option("--udid"), "Simulator UDID or name. A change needs one unambiguous match. "
            + "Commands requiring a named target never choose one. Otherwise use the lease, GESTUREHUB_UDID or a free "
            + "booted simulator. A read can use a busy one. Filters and restore destinations use only explicit targets"),
        option("lease", .string, .option("--lease"), "Token from lease acquire or a live MCP connection. Defaults to GESTUREHUB_LEASE. "
            + "Operating commands without one take a temporary lease. Read-only commands and pairing need none"),
        option("wait", .number(SimulatorLimits.leaseWaitRange), .option("--wait"), "Longest wait for a temporary lease. "
            + "WebInspector refuses a busy simulator immediately. lease acquire defaults to zero")
            .with { field in
                field.unit = "seconds"
                field.fallback = .number(SimulatorLimits.leaseWait)
            },
        option("owner", .string, .option("--owner"), "Name of the agent, or GESTUREHUB_AGENT"),
        option("json", .boolean, .flag("--json"), "The result as JSON, where the command has one"),
        option("no_app", .boolean, .flag("--no-app"), "Does not start GestureHub.app"),
        option("apple_encoder", .boolean, .flag("--apple-encoder"), "Touches of one or two fingers in the form of SimulatorKit"),
        option("dump", .boolean, .flag("--dump"), "Prints the last touch or Vision message that was sent")
    ].map { field in
        field.with { option in
            if option.name == "no_app" {
                option.hiddenOnCommands = ["physical", "webinspector", "catalog", "create", "runtime", "runtimes", "devicetypes", "pair"]
            }
            if option.type.isFlag { option.fallback = false }
            if ["udid", "lease", "wait", "owner", "apple_encoder", "dump"].contains(option.name) {
                option.hiddenOnCommands = ["physical", "catalog", "create", "runtime", "runtimes", "devicetypes",
                                           "example", "export-xctest"]
                if option.name != "owner" { option.hiddenOnCommands.insert("mcp") }
                if option.name == "owner" { option.hiddenOnCommands.insert("webinspector") }
                if !["lease", "owner"].contains(option.name) { option.hiddenOnCommands.insert("pair") }
                if ["apple_encoder", "dump"].contains(option.name) {
                    option.hiddenOnCommands.insert("webinspector")
                    option.hiddenOnCommands.formUnion(deviceEntries.flatMap { $0.commands.compactMap { $0.words.first } })
                }
            }
        }
    }

    /// The environment variables that `gesturectl` reads. A test compares them with the code.
    package static let settings = [
        Setting("GESTUREHUB_UDID", "the simulator, when --udid and --lease are missing"),
        Setting("GESTUREHUB_LEASE", "the token, when --lease is missing"),
        Setting("GESTUREHUB_AGENT", "the name of the agent, when --owner is missing"),
        Setting("GESTUREHUB_STATE_DIR", "folder for leases, state and caches instead of the one in Application Support. The app is "
            + "not started then"),
        Setting("GESTUREHUB_NO_AUTO_LAUNCH", "1 does not start GestureHub.app"),
        Setting("CI", "1 or true does not start GestureHub.app"),
        Setting("GESTUREHUB_BUILD_ROOTS", "folders with builds for app launch, with : between them"),
        Setting("DEVELOPER_DIR", "the Xcode whose simulators are used"),
        Setting("GESTUREHUB_CATALOG_URL", "the address from which catalog update reads the device profiles"),
        Setting("GESTUREHUB_INDIGO_BUTTONS"), Setting("GESTUREHUB_HELPER_TOUCH"), Setting("GESTUREHUB_KB_DEBUG"),
        Setting("GESTUREHUB_LANG_START_DELAY"), Setting("GESTUREHUB_LANG_DELAY"), Setting("GESTUREHUB_LANG_RENOTIFY"),
        Setting("GESTUREHUB_SIM_HELPER"), Setting("GESTUREHUB_NET_INTERCEPTOR"), Setting("SIMCTL_CHILD_GESTUREHUB_HELPER_LOG"),
        Setting("GESTUREHUB_WEBINSPECTOR_DEBUG")
    ]
}

private extension ValueType {
    var isFlag: Bool { if case .boolean = self { true } else { false } }
}
