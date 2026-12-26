import HubCatalog
import SimulatorCoordination

enum DeviceAction: String, CaseIterable, Sendable {
    case list, acquire, release, leaseStatus = "lease_status", sessions, budget
    case handoffRequest = "handoff_request", handoffDecline = "handoff_decline", handoffRelease = "handoff_release"
    case notices, displays, caps, freeze, thaw, frozen, telemetry, saved, pool, boot, shutdown, restart

    private typealias D = DeviceEntries

    var entry: Entry {
        switch self {
        case .list:
            return page("Find simulators by model, runtime or family and see who uses them", Shape(D.filters), legacy: "list_devices",
                        example: #""family":"iPhone""#, words: ["available", "busy", "protected", "UDID", "queue", "free", "simulators", "Mac", "already using", "occupied"],
                        commands: [CommandUse("list", takes: []), CommandUse("devices", takes: [])]).with {
                $0.effect = Effect(unproved: "availability when you try to lease it")
                $0.notes[.command] = "Shows all simulators without filtering. Use --json for device type and lease details."
            }
        case .acquire: return Self.acquireEntry
        case .release:
            return page("Give back a simulator without shutting it down", [Simulator.token], legacy: "release_device",
                        example: #""token":"T""#, words: ["return", "free", "unlock", "lease"],
                        commands: [CommandUse("lease release", example: ["--lease", "T"])]).with {
                $0.shape.fields.append(D.force)
                $0.notes[.command] = "Give --lease or GESTUREHUB_LEASE. Only a person can release by --udid with --force. " + D.release
                $0.effect = Effect(changes: "Ends the lease and its input session if still held. Another caller can acquire immediately. "
                    + "In JSON released is false when the lease had already ended. If the person put "
                    + "idleShutdownSeconds in coordination/budget.json, the app can shut the idle simulator down later. No action writes it.")
            }
        case .leaseStatus:
            return page("Look up the holder, protection and waiters of one simulator", [D.udid], legacy: "lease_status",
                        example: #""udid":"U""#, words: ["busy", "owner", "queue", "waiting"],
                        commands: [CommandUse("lease status", example: ["--udid", "U"])]).with {
                $0.notes[.command] = "Give --udid or the token with --lease or GESTUREHUB_LEASE. This command does not choose a simulator."
                $0.effect = Effect(unproved: "that the lease will still be available")
            }
        case .sessions:
            return page("List MCP connections, leases and queues", words: ["session", "owners", "who else", "using", "agents", "waiting", "purpose"],
                        commands: [CommandUse("sessions")]).with {
                let session = "A session is an open MCP connection, also an idle one. state says what it does now. "
                    + "An agent that uses only commands, or a person in the app, is not in sessions. See leases and queues. "
                $0.notes[.new] = session + "Includes pending handoff requests and your notices."
                $0.notes[.simulator] = $0.notes[.new]
                $0.notes[.command] = session + "Handoff requests are not here; handoff list shows them."
            }
        case .budget:
            return page("Check how many more simulators this Mac can boot", [
                Simulator.onlyCommand(D.flag("would_boot", "Print JSON and exit 0 if already booted or within budget, "
                    + "\(SimulatorWouldBootReport.exitBudgetFull) if full. Give --udid to check one device", "--would-boot")),
                Simulator.onlyCommand(D.option("set", "Without this, a known Preview uses previews and other devices use default",
                                              "--set", .choice(SimulatorBootSet.allCases.map { Choice($0.rawValue) }))).with {
                    $0.needs = ["would_boot"]
                }
            ], words: ["capacity", "limit", "memory", "previews", "disk", "slots"],
                        commands: [CommandUse("budget", example: ["--would-boot", "--set", "default"])]).with {
                let max = SimulatorBudgetPolicy.maximumCeiling
                let note = "This call reserves nothing. The limit depends on memory and free disk space and is at most "
                    + "\(max) booted simulators. The person can set another limit from 1 to \(max) as ceilingOverride in "
                    + "coordination/budget.json. The app has no setting for it; its window shows the file when it refuses to start a "
                    + "simulator for the limit. No action writes it. Simulators of Xcode Previews count too. "
                    + "Simulators outside Previews also have their own limit. The result gives both limits. "
                let leased = "Leased simulators that are off count too, so it can be full although yours can still start."
                $0.notes = [.new: note + leased, .simulator: note + leased, .command: note + leased + " --would-boot does not count them."]
                $0.effect = Effect(unproved: "owners when process or ownership data is missing")
            }
        case .handoffRequest:
            return page("Ask the holder of a busy simulator to give it back", [
                D.udid, D.option("note", "Reason the holder will see", "--note").with {
                    $0.old = [.init("reason", keepsName: true)]
                }
            ], example: #""udid":"U","note":"run tests""#, words: ["request", "take", "lease", "transfer", "hand", "over", "holder"],
                        commands: [CommandUse("handoff request", example: ["--udid", "U", "--note", "tests"])]).with {
                $0.effect = Effect(changes: "Creates or refreshes a pending request from this session. No queue position or lease is granted.")
                $0.limits = [Self.lifetime]
                $0.notes[.command] = "Give the holder's simulator with --udid. This command does not choose one."
                $0.needs = [.state("a simulator leased by someone else")]
                let notice = "The holder sees the request in notices of device list, acquire, release and sessions, "
                    + "and as a Handoff line in other tool results. On the simulator list the line appears in gesture, input, inspect, app and help. "
                    + "A holder on the old 41 tools sees nothing. "
                    + "Nothing forces the holder to release. A holder that uses only commands sees it only with gesturectl handoff notices or handoff list."
                let answer = " Read the answer with device notices. A plain release gives none; device lease_status shows it."
                $0.notes[.new] = notice + answer
                $0.notes[.simulator] = notice + answer
                $0.notes[.command, default: ""] += " " + notice + " Read the answer with handoff notices. A plain release gives none; lease status shows it. Use the same --owner or GESTUREHUB_AGENT as for the lease."
            }
        case .handoffDecline:
            return page("Decline a pending request as the current holder", [
                D.argument("request_id", "ID of the handoff request"), D.option("note", "Reason the requester will see", "--note")
            ], example: #""request_id":"R","note":"still testing""#, words: ["refuse", "reject", "keep"],
                        commands: [CommandUse("handoff decline", example: ["R", "--note", "busy"])]).with {
                $0.notes[.command] = "Use the same --owner or GESTUREHUB_AGENT as for the lease."
                $0.effect = Effect(changes: "Marks the request declined and keeps the lease")
                $0.limits = [Self.lifetime]
            }
        case .handoffRelease:
            return page("Release to a pending requester and notify them", [
                Simulator.token, D.option("to", "Requester's session ID, agent name or label. Prefer the session ID", "--recipient")
                    .with { $0.presence = .required }
            ], example: #""token":"T","to":"session-id""#, words: ["transfer", "pass", "handover", "recipient"],
                        commands: [CommandUse("handoff release", example: ["--lease", "T", "--recipient", "session-id"])]).with {
                $0.effect = Effect(changes: "Releases only on a match. A name releases all matching requests. The requester must still acquire the device and can lose the race.")
                $0.limits = [Self.lifetime]
                $0.notes[.command] = "Give --lease. GESTUREHUB_LEASE is not used here. Run handoff list --json and give from.sessionID of the request."
                $0.notes[.new] = "Give from.sessionID of the request. The requests are in handoffs of device sessions. A requester that uses only commands is not in sessions. The id of a request is for handoff_decline."
                $0.notes[.simulator] = $0.notes[.new]
            }
        case .notices:
            return page("Read incoming handoff requests and replies to yours", words: ["notifications", "declined", "released"],
                        commands: [CommandUse("handoff notices")]).with {
                $0.limits = [Self.lifetime]
                $0.effect = Effect(proves: "what is pending now", unproved: "that nobody answered before, when the list is empty")
                $0.notes[.command] = "Use the same --owner or GESTUREHUB_AGENT as for the lease."
            }
        case .displays, .caps:
            let screens = self == .displays
            let flags = screens ? [D.flag("brightness", "Read brightness for each available screen", "--brightness"),
                                   D.flag("debug", "Print mask, native rotation, touch target and display diagnostics", "--debug")] : []
            return page(screens ? "List simulator screens, pixel sizes and the current display" : "Read simulator capabilities with devicectl",
                        Shape([Simulator.token] + flags.map(Simulator.onlyCommand)), legacy: screens ? "list_displays" : nil,
                        example: #""token":"T""#, words: screens ? ["foldable", "resolution", "ports"] : ["features", "support", "hardware"],
                        commands: [CommandUse(rawValue, example: ["--udid", "U"])]).with {
                $0.needs = [.lease, .state("a booted simulator")]
                $0.notes[.command] = "No lease required. Select a booted simulator with --udid. A foldable follows the lit screen."
                $0.effect = Effect(unproved: "whether every input will work")
            }
        case .freeze: return operate("Pause the running simulator's processes. It remains booted",
                                     ["suspend", "idle", "CPU", "sleep", "pause", "running", "processes"], proof: "how many processes received the signal")
        case .thaw: return operate("Resume a paused simulator. A simulator that is off must be booted first",
                                   ["unfreeze", "wake", "resume"], proof: "how many processes received the signal")
        case .boot: return operate("Start the leased simulator and wait until it is ready",
                                   ["power on", "start"], proof: "simctl reports the device booted")
        case .shutdown: return operate("Wake if frozen, then shut down the leased simulator. Running apps end. The lease can still take a boot slot until release",
                                       ["power off", "turn off", "stop"], proof: "simctl accepted shutdown")
        case .restart: return operate("Shut down and boot the leased simulator. It keeps its boot slot. Apps end. Cancellation or disconnect "
            + "after shutdown can leave it off", ["reboot", "power cycle"], proof: "bootstatus succeeded")
        case .frozen, .telemetry:
            let metrics = self == .telemetry
            return page(metrics ? "Estimate the process count, resident memory (MiB), CPU percent and uptime of each booted simulator"
                        : "List the UDIDs of paused simulators", words: metrics ? ["usage", "performance", "resources"]
                        : ["paused", "suspended", "asleep"], commands: [CommandUse(rawValue)]).with {
                $0.lists.insert(.web)
                $0.old = [OldName(rawValue, on: [.web])]
                if metrics {
                    $0.notes = [.new: "CPU is null until there are two usable samples.",
                                .simulator: "A first CPU reading of zero has no earlier sample to compare.",
                                .command: "Takes a second sample for CPU."]
                    $0.effect = Effect(unproved: "full attribution. Unreadable processes can be missing. CPU can exceed 100% across cores. "
                        + "The buffers field is fixed text.")
                } else {
                    $0.effect = Effect(unproved: "that every process is stopped. Simulator commands can wake a device.")
                }
            }
        case .saved: return Self.savedEntry
        case .pool: return Self.poolEntry
        }
    }

    private static let lifetime = Limit("handoff request retention", HandoffStore.requestLifetime, "s")

    private func page(_ purpose: String, _ shape: Shape = [], legacy: String? = nil, example: String = "",
                      words: [String], commands: [CommandUse]) -> Entry {
        D.tool("device", rawValue, purpose, shape, legacy: legacy, example: example, words: words, commands: commands)
    }

    private func operate(_ purpose: String, _ words: [String], proof: String) -> Entry {
        let pause = self == .freeze || self == .thaw
        return page(purpose, [Simulator.token, D.takeover], example: #""token":"T""#, words: words,
                    commands: [CommandUse(rawValue, example: ["--udid", "U"])]).with {
            $0.lists = pause ? [.new, .simulator, .web] : [.new, .web]
            $0.old = [OldName(rawValue, on: [.web], takes: ["force"])]
            $0.needs = [.lease, .state(pause ? "a booted, unprotected simulator" : "an unprotected simulator")]
            $0.notes[.command] = (self == .freeze ? "Without a target the command chooses a free booted simulator." : D.named)
                + " " + D.leaseNote
            if self == .boot || self == .restart {
                $0.notes[.new] = "Booting requires room in the boot budget."
                $0.notes[.command, default: ""] += " " + D.noBudget
            }
            if self == .freeze {
                let wake = "The simulator stays paused after release and after a disconnect. The next call that needs the simulator "
                    + "wakes it. Other tools such as simctl can hang on a paused simulator."
                $0.notes[.new] = wake
                $0.notes[.simulator] = wake
                $0.notes[.command, default: ""] += " " + wake
            }
            $0.effect = Effect(proves: proof, unproved: pause ? "that all processes changed state" : "the state of any app")
        }
    }

    private static let acquireEntry = D.tool("device", "acquire", "Lease one simulator exclusively by UDID or by filters", Shape([
        D.udid.with {
            $0.presence = .optional
            $0.corrections = ["device"]
            $0.excludes = ["name", "runtime", "family"].map { Rule($0, on: [.new]) } + [Rule("create", is: true, on: [.new])]
        },
        D.flag("boot", "May start an existing device if needed. With filters and without a start, only running devices qualify",
               "--boot").with {
            $0.fallback = true
            $0.fallbacks[.command] = false
        },
        D.flag("create", "If none is free, create and boot a pool simulator with the model and runtime of a match, even without "
            + "boot. Copies no data. A pool cleanup can delete it", "--create"),
        D.ttl,
        Parameter("wait_seconds", .number(LeaseStore.waitRange), "Wait for availability. Zero tries once").with {
            $0.unit = "seconds"
            $0.fallback = 60
        },
        D.option("purpose", "Visible to other agents in lists, sessions and queues", "--purpose").with {
            $0.old = [.init("note", on: [.simulator], keepsName: true), .init("note", on: [.legacy], keepsName: true)]
        },
        Simulator.onlyCommand(D.option("pid", "Also expires when this process ends. Zero is independent of the process",
                                       "--pid", .integer(0...Double(Int32.max)))).with { $0.fallback = 0 }
    ] + D.filters), legacy: "acquire_device", example: #""udid":"U","boot":false"#,
        words: ["reserve", "claim", "rent", "borrow", "free", "busy", "token", "TTL", "wait", "exclusive", "stop", "agents", "use", "lease", "iPhone", "Pro",
                "UDID", "queue", "minutes", "tests"],
        commands: [CommandUse("lease acquire", example: ["--udid", "U", "--boot"])]).with {
        $0.needs = [.state("an unprotected simulator")]
        $0.effect = Effect(changes: "Prefers a free running match. Creation leaves a pool device even after release. "
            + "If boot fails, a new lease ends.", unproved: "app readiness")
        let wait = "Filters that match no simulator fail immediately with nearby names. Only a wait by UDID appears in the queue. "
            + "Boot time is extra and has no time limit."
        let note = "A token from a gesturectl command or another connection is refused. A command can use this token with --lease. "
            + "A second acquire by UDID of a simulator that you hold extends the lease and gives the same token. "
            + "This session renews the lease until release or session end. The simulator stays on. "
            + "Over the web hub a disconnect does not release it. With boot:false a simulator that is off does not count as free. "
            + "Then create can make another one. For a specific UDID, protection fails at once. "
            + "The boot budget counts only for a start, after the lease is free. When it is full, a call with udid fails, and one with filters waits for room. " + wait
        let old = " With udid, filters and create are ignored."
        let blocked = " A lease from a command also blocks device acquire until it ends."
        let member = " A simulator made by create joins the pool. "
        let model = " can delete it after its lease ends. To choose another model use library create_device."
        $0.notes = [.new: note + blocked + member + "device pool with op down and delete:true" + model,
                    .simulator: note + old + blocked + member + "gesturectl pool down --delete" + model,
                    .legacy: note + old + " A lease from a command also blocks acquire_device until it ends." + member
                        + "gesturectl pool prune can delete it after its lease ends. To choose another model use create_device.",
                    .command: commandLease + " " + wait]
    }

    private static let commandLease = "Without --udid the filters choose. GESTUREHUB_UDID is not used. With --udid, filters "
        + "and --create are ignored. A protected UDID fails immediately. Only a start with filters checks the boot budget. "
        + "For a specific device run gesturectl budget --would-boot first. Without --boot the simulator can be off. "
        + "With filters an off simulator does not count as free without --boot, so --create can make another. Give --boot with "
        + "--create. pool prune can delete it. Use gesturectl create to choose a new model. Here --wait defaults to 0, "
        + "not the common \(Int(SimulatorLimits.leaseWait)) s. " + D.identity + " Pass the token with --lease in later commands. "
        + "With the same name in --owner or GESTUREHUB_AGENT, a second acquire by UDID extends the lease and gives the same token. "
        + "Without a name another shell counts as another caller and is refused. "
        + "The lease ends --ttl seconds after its last renewal. Each command that operates the simulator with this token keeps "
        + "the lease for at least \(Int(SimulatorLimits.leaseDuration(0))) s more. For longer pauses use lease renew. "
        + "Use lease release when done. The MCP tools refuse this token. To use them, end this lease with lease release and then call device acquire. "
        + "A token from device acquire also works in commands while that connection is open."
}
