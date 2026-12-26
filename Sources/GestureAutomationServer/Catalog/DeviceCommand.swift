import HubCatalog
import SimulatorCoordination

/// Command-only operations. The other commands are spellings of entries on the four tools.
enum DeviceCommand: String, CaseIterable, Sendable {
    case leases = "lease list", renew = "lease renew", queue, protect, unprotect
    case poolList = "pool list", take = "pool take", giveBack = "pool release", prune = "pool prune"
    case handoffs = "handoff list", add = "runtime add", clear = "catalog clear", validate = "catalog validate"
    case serve = "serve start", status = "serve status", link = "serve link", mcp, helper

    private typealias D = DeviceEntries
    private static let target = D.argument("device", "Simulator UDID or name. Alternatively give --udid", required: false)
    private static let port = D.option("port", "HTTP port", "--port", .integer(1...65535)).with { $0.fallback = 8080 }
    private static let token = D.option("token", "Web hub access token. Keep it and URLs containing it private", "--token")

    private static let returnByID = D.udid.with {
        $0.presence = .optional
        $0.lists = [.web]
        $0.needs = [Rule("force", is: true, on: [.web])]
    }
    private static let forceReturn = D.takeover.with { $0.needs = [Rule("udid", when: true, on: [.web])] }

    var entry: Entry {
        switch self {
        case .leases:
            return command("List active simulator leases including owners and remaining seconds",
                           words: ["holders", "busy", "all"], bare: "lease")
        case .renew:
            return command("Extend a lease by its token. It never becomes shorter. A lease that has ended cannot be renewed. "
                           + "Give --lease or GESTUREHUB_LEASE",
                           [D.ttl], ["--lease", "T", "--ttl", "600"], words: ["keep", "expiry", "expire", "expires", "longer", "lifetime", "token"])
        case .queue:
            return command("Show simulator waiters and positions. Give --udid to limit to one device",
                           [], ["--udid", "U"], words: ["waiting", "line", "agents"])
        case .protect:
            return command("Block agent leases and operations on this simulator, even if it is already leased. "
                           + D.consent,
                           [Self.target, D.option("note", "Reason for protection", "--note")], ["U", "--note", "Personal"],
                           words: ["reserve", "private", "block", "agent", "stop", "prevent", "others"])
        case .unprotect:
            return command("Remove simulator protection so agents may lease it again. " + D.consent, [Self.target], ["U"],
                           words: ["allow", "unlock", "clear", "protection"])
        case .poolList:
            return command("List registered pool members and their creators. Use pool status for live state",
                           words: ["created", "devices", "owner"])
        case .take:
            return command("Lease and try to thaw a matching warm simulator. May boot a stopped member, fall back to a "
                           + "non-pool simulator or create and boot a new pool member. Wait up to --wait seconds (default "
                           + "\(Int(SimulatorLimits.leaseWait))). Return the token with pool release. A failed boot returns the lease. "
                           + "This command does not read --udid. A wait has no queue position. Boot time is extra and unlimited. "
                           + "Each call leases one more simulator, also with the same owner name. Give each agent its own name with --owner or GESTUREHUB_AGENT. "
                           + "Pass the token with --lease in later commands. The lease ends --ttl seconds after its last renewal. Extend it with lease renew. "
                           + "The MCP tools refuse this token. To use them, end this lease with pool release and then call device acquire. "
                           + "Starting a stopped pool member skips the budget check. Booting or creating a simulator outside the pool checks the budget.",
                           D.filters + [D.ttl], ["--family", "iPhone"], words: ["acquire", "warm", "token", "borrow"]).with {
                $0.lists = [.web]
                $0.old = [OldName("pool_take", on: [.web])]
                $0.shape.fields.append(Parameter("owner", .string, "Lease owner").with { $0.fallback = "remote-cli" })
                $0.effect = Effect(unproved: "that the device was already warm or all processes resumed")
            }
        case .giveBack:
            return command("Release a lease using --lease or GESTUREHUB_LEASE and try to freeze an unprotected pool member. "
                           + "Returning by UDID requires --force, including when given with --udid. " + D.release,
                           [Self.target, Self.returnByID, Self.forceReturn, Parameter("token", .string, "Lease token").with { $0.lists = [.web] }],
                           ["--lease", "T"], words: ["return", "warm", "freeze"]).with {
                $0.lists = [.web]
                $0.old = [OldName("pool_release", on: [.web])]
                $0.shape.groups = [.one([["token"], ["udid"]])]
                $0.effect = Effect(unproved: "that freezing succeeded")
            }
        case .prune:
            return command("Shut down and permanently delete unleased, unprotected pool simulators including their data. "
                           + "This ends their apps. The pool includes simulators made by other agents with lease acquire --create. "
                           + "This acts on the whole pool and takes no --udid. Use pool list to check members first", words: ["delete", "remove", "cleanup", "idle", "unused"])
        case .handoffs:
            return command("Show handoff requests with their IDs and status, including recent replies",
                           words: ["requests", "decline", "incoming"], bare: "handoff").with {
                $0.limits = [Limit("retention from request or resolution", HandoffStore.requestLifetime, "s")]
            }
        case .add:
            return command("Add a local simulator runtime disk image to Xcode. " + LibraryAction.blocking,
                           [D.argument("image", "Path to an existing .dmg"), LibraryAction.dryRun],
                           ["Runtime.dmg", "--dry-run"], words: ["install", "offline", "import", "dmg", "file", "without", "network"])
        case .clear:
            return command("Remove the downloaded device catalog cache and reload the built-in profiles",
                           words: ["reset", "delete", "builtin"])
        case .validate:
            return command("Check a device catalog JSON file without installing it", [D.argument("file", "Local catalog path")],
                           ["catalog.json"], words: ["validate", "schema", "profile"])
        case .serve:
            return command("Run the simulator web hub and HTTP MCP endpoint /api/mcp until Ctrl-C. Loopback has no token by "
                           + "default. Full access allows control and link creation. gesturectl-remote controls this hub "
                           + "from another computer. /api/mcp serves the old eight simulator tools and help like mcp --areas simulator. "
                           + "Each client must send its own name in the X-GestureHub-Owner header. Clients with the same name share "
                           + "one session and its leases. The remote bridge closes its session at EOF or SIGTERM. A killed bridge "
                           + "can leave leases until the hub stops. A person can run gesturectl lease release --udid U --force. Stopping ends the web "
                           + "sessions and their leases. A pool_take lease stays until its time ends.",
                           [Self.port.with { $0.type = .integer(0...65535); $0.description += ". Zero requests a free port" },
                            Self.token, D.flag("lan", "Listen on all interfaces over plain HTTP. Without --token it makes a full access token",
                                               "--lan")], ["--port", "8080"], words: ["remote", "LAN", "start", "server"], bare: "serve")
        case .status:
            return command("Ask a web hub that gesturectl serve started, with its token, for its URLs. A negative result can also mean a wrong token or connection failure. "
                           + "With --json a running hub gives ok:true. running:false means that no usable answer came. "
                           + "The exit status is 0 in both cases.",
                           [Self.port, Self.token], [], words: ["remote", "running", "port"])
        case .link:
            return command("With a running gesturectl serve and a token of full access, request an expiring web link. The link grants viewing "
                           + "of all devices unless scoped. Give --device or --udid to restrict it to one simulator. "
                           + "Neither --lease nor GESTUREHUB_UDID limits it. A scoped link cannot run commands for several devices. "
                           + "Keep the URL private.",
                           [Self.port, Self.token, D.flag("control", "Also grant control within the link scope", "--control"),
                            D.option("device", "Simulator UDID or name to share", "--device"),
                            D.option("ttl", "Link lifetime", "--ttl", .string).with { $0.fallback = "30m" }],
                           ["--device", "U", "--ttl", "2h"], words: ["remote", "share", "read only", "access", "expire", "screen", "colleague", "hour"]).with {
                $0.limits = [Limit("wait for link response", 5, "s")]
                $0.validation = SimulatorLimits.linkLifetime
            }
        case .mcp:
            return command("Serve MCP over standard input and output. Use --no-app to keep simulator tools and help in this process. "
                           + "The default list uses the new spellings. Closing the connection releases its leases. "
                           + "Without --no-app, gesturectl from GestureHub.app starts that app and the app does the work. "
                           + "--legacy-tools wins over --areas.",
                           [D.option("areas", "Use the old eight simulator tools plus help", "--areas", .choice(["simulator"])),
                            D.flag("legacy_tools", "Use the legacy 41 tools plus help", "--legacy-tools")],
                           ["--no-app"], words: ["stdio", "run", "server", "legacy", "tools", "compatibility"])
        case .helper:
            return command("Private input worker started by the GestureHub app with a borrowed lease over framed pipes. "
                           + "Refuses a terminal parent", words: ["internal"]).with { $0.kind = .internal }
        }
    }

    private func command(_ purpose: String, _ fields: [Parameter] = [], _ example: [String] = [], words: [String],
                         bare: String? = nil) -> Entry {
        Entry(ToolList.command.name, rawValue, purpose, Shape(fields), kind: .command).with {
            $0.keywords = words
            $0.commands = [CommandUse(rawValue, example: example)]
            if let bare { $0.commands.append(CommandUse(bare)) }
        }
    }
}
