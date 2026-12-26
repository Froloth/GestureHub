import ABCore
import ABProtocol
import BrowserKit
import Foundation
import HubCatalog

extension Guide {
    static let terminal = """
        In the : prompt use open (goto) URL or search terms, back, forward, reload, refresh (r, snapshot),
        tab tN, tab new [URL], tab close [tN], click @eN, fill or type @eN [text], press key [@eN].
        Use takeover (t), handback (h), portal (window), send (paste) text, secret, dialog accept [text]
        or dialog dismiss. Views: reader, semantic, pixel. Use logs, find text, focus [on|off|toggle],
        images [auto|half-block|halfblock|half|off], graphics kitty [--force] or graphics half-block,
        zoom in (+), out (-), reset (0) or 1 through 4. Use help or quit (q, exit).
        """
}

extension BrowserCatalog {
    private static func option(_ name: String, _ type: ValueType, _ detail: String,
                               default value: Constant? = nil) -> Parameter {
        Parameter(name.replacingOccurrences(of: "-", with: "_"), type, detail).with { field in
            field.command = [.option("--" + name)]
            field.fallback = value
        }
    }

    private static func flag(_ name: String, _ detail: String) -> Parameter {
        Parameter(name.replacingOccurrences(of: "-", with: "_"), .boolean, detail).with { field in
            field.command = [.flag("--" + name)]
        }
    }

    private static func cli(_ name: String, _ purpose: String, _ evidence: String,
                            _ fields: [Parameter] = [], example: [String] = [],
                            aliases: [String] = [], words: [String] = []) -> Entry {
        Entry("browserctl", name, purpose, Shape(fields), kind: .command).with { entry in
            entry.commands = ([name] + aliases).map { CommandUse($0, example: example, on: .browserCommand) }
            entry.keywords = words
            switch name {
            case "--native-host": entry.places = ["browser", "web", "Chrome"]
            case "help", "--version", "daemon", "status", "mcp", "--batch":
                entry.places = tabsElsewhere + ["Chromium", "headless"]
            default: break // Portal and the remote bridge control automation sessions.
            }
            entry.needs = [.state("CLI only")]
            entry.effect = Effect(proves: evidence)
            entry.notes[.browserCommand] = evidence
        }
    }

    static let shell = local + [portal] + remote

    private static let local = [
        cli("help", "Choose a browserctl command and its environment.",
            "browser ACTION takes element numbers. Leading --engine, --backend or --browser also selects "
                + "this form. Top-level automation uses snapshot refs. Use COMMAND --help for details. "
                + exits + environment, aliases: ["--help", "-h"], words: ["browser settings", "environment variables"]),
        cli("--version", "Print the client version.", "The running daemon may have a different build."),
        cli("daemon", "Start the browser service.",
            "Runs in the foreground until the service stops. If one already runs, waits up to ten seconds for its end. "
                + "Then takes its place, or exits with zero when it still runs. Other commands start it themselves. "
                + "Use daemon status to check it."),
        cli("status", "Report the browser write queue and holders.",
            "Shows writers and waiters across engines, including Apple Events and extension, "
                + "not people using a tab directly. Exit zero can also mean no daemon reply. "
                + "Use daemon status for server details.", words: ["who holds the write queue", "parallel use"]),
        cli("mcp", "Serve the browser tool on standard input and output.",
            "Browser calls share a daemon. Disconnect ends this client's queue turns and holds."),
        cli("--native-host", "Bridge Chrome extension native messaging.",
            "Chrome also starts this with a chrome-extension:// origin. Requires the registered host and extension. "
                + "A running bridge alone does not establish access to a tab."),
        cli("--batch", "Send one browser action per JSON line on stdin.",
            "Blank lines are skipped. Inspect each text and optional jpeg or error and kind. Exit zero can "
                + "include errors. Use JSON keys without out. Screenshot returns jpeg. Control accepts take, release "
                + "or status, with owner, force on release and headed on chromium take. Set defaults before --batch.",
            [option("engine", .choice(["apple_events", "automated_chrome", "devtools", "extension"]),
                    "Engine default for a line. Excludes backend.").with { $0.excludes = ["backend"] },
             option("backend", .choice(["chromium", "webkit"]), "Backend default for a line."),
             option("browser", .string, "Apple Events browser when a line omits it.")],
            aliases: ["browser --batch"], words: ["batch jsonl", "stdin"])
    ]

    static let exits = """
        Exit codes
        browser ACTION    1 tool error, 64 usage
        automation/portal 1 action failed, 2 usage, 3 timeout, 4 target or stale ref, 5 navigation, 6 policy,
                          7 person needed, 8 session missing, busy or profile in use,
                          9 browser, 10 daemon, 130 interrupted
        remote            1 failure, 64 usage

        """

    static let domainPattern = "A plain host matches exactly. *.example.org matches subdomains only. "
        + "Give both for the whole site."

    static let environment = """
        BROWSERHUB_HOME (default ~/Library/Application Support/BrowserHub) and BROWSERHUB_AUTOMATED_CHROME must match
        the app's home and pin.
        BROWSERHUB_SESSION defaults the automation CLI and portal only. Browser actions, batch and MCP use default.
        BROWSERHUB_DEFAULT_BACKEND selects chromium, webkit or required (explicit engine or backend).
        Set BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS on the opening client (comma or space lists).
        \(domainPattern) Deny wins. Set BROWSERHUB_NO_EVAL there too (1, true, yes, on).
        \(policy) Only chromium and legacy automated_chrome enforce these limits.
        \(deniedPage)
        No variable of a client sets the page language or the session idle time. \(idle)
        BROWSERHUB_CFT_MANIFEST_URL selects the installer manifest. BROWSERHUB_SEARCH_URL takes an HTTP or HTTPS
        template with one %s. BROWSERHUB_NO_PORTAL=1 disables the portal.
        GESTUREHUB_NO_AUTO_LAUNCH=1 does not start GestureHub.app.
        """

    private static let portal = cli(
        "portal", "Open a foreground window for a person to resolve a gate in a running automation session.",
        "Takes control. Takes the keyboard focus only when a person starts it in a terminal on this Mac. "
            + "If held, --owner must name the holder (cli after takeover), or exit 7. Without full or crop "
            + "follows the gate. Releases control it took. Exit zero can mean window closed or control lost. "
            + "Check the page. BROWSERHUB_NO_PORTAL=1 gives exit 6.",
        [option("session", .limited(bytes: SessionID.maxLength), "Defaults to BROWSERHUB_SESSION then default."),
         option("owner", .limited(bytes: ControlOwner.maxLength), "Defaults to portal- plus the process ID."),
         flag("full", "Show the whole viewport. Excludes crop.").with { $0.excludes = ["crop"] },
         option("crop", .string, "Four finite numbers x,y,width,height with positive dimensions.")
            .with { $0.unit = "CSS pixels" },
         flag("with-parent", "Close when the parent process exits.")],
        example: ["--session", "work"], words: ["human verification", "open captcha window", "login",
                                                "watch live", "show page to a person"])

    private static let connection = [
        option("transport", .choice(["swiftail", "direct"]), "Defaults to swiftail unless host is set."),
        option("host", .string, "Direct IPv4 address, otherwise the Mac's Tailscale address. "
            + "0.0.0.0 listens everywhere.").with { field in
            field.command.append(.option("--bind"))
            field.excludes = [Rule("transport", is: "swiftail")]
        },
        option("port", .integer(1...65_535), "Port. Only transport swiftail uses a recorded endpoint when pairing.",
               default: .integer(Int(RemoteDefaults.port))),
        flag("require-remotesudo", "Require approval for takeover. This is the default.").with { field in
            field.excludes = ["no_remotesudo"]
        },
        flag("no-remotesudo", "Permit a remote takeover without RemoteSudo approval.")
    ]

    private static let remote = [
        cli("remote pair", "Pair a phone with this Mac.",
            "Creates or loads the identity, saves a single-use offer and prints its private link and optional QR. "
                + "Only with transport swiftail and a recorded endpoint does pair return immediately. "
                + "Keep remote serve running. "
                + "Anyone with the link can pair there. Otherwise pair listens until pairing or expiry (exit 1 "
                + "on expiry). Its takeover flags apply only to its own direct listener. "
                + "A listen failure can still exit zero. Check remote devices.",
            connection + [
                option("ttl", .whole(in: RemoteDefaults.ttlRange), "Offer lifetime.",
                       default: .integer(RemoteDefaults.ttl)).with { $0.unit = "seconds" },
                flag("print-only", "Save and show the offer without starting a listener."),
                flag("auto-approve", "Skip six-digit confirmation. Only direct pairing in a terminal asks.")
            ], example: ["--print-only"], words: ["QR code", "mobile", "use browser from phone",
                                                  "phone access to browser", "remote control", "screen share"]),
        cli("remote serve", "Run a bridge for paired phones.",
            "Keeps serving until stopped. The embedded Swiftail node can require interactive login and "
                + "stores an endpoint for pair. Serving asks nobody. By default each takeover needs "
                + "RemoteSudo approval and fails without the app.",
            connection + [
                option("hostname", .limited(bytes: 63), "Swiftail name. Letters, digits or inner hyphens.",
                       default: .string(RemoteDefaults.hostname)),
                option("auth-key", .string, "Swiftail secret. "
                       + "Prefer \(RemoteDefaults.authKeyVariable) or interactive login.")
            ]),
        cli("remote devices", "List paired phones.", "Includes revoked phones. Check revoked."),
        cli("remote revoke", "Revoke a paired device.",
            "Refuses new connections and ends open ones within two seconds. Control returns to the agent. "
                + "The device stays listed as revoked.",
            [Parameter("id", .string, "UUID from remote devices.", required: true).with { field in
                field.command = [.argument("id")]
            }], example: ["00000000-0000-4000-8000-000000000001"]),
        cli("remote help", "Show phone bridge usage.", "Does not start a server.",
            aliases: ["remote --help", "remote -h"])
    ]
}
