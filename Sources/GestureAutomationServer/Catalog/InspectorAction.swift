import HubCatalog

/// The WebKit inspector attached to a particular device, separate from desktop browser automation.
enum InspectorAction: String, CaseIterable, Sendable {
    case list, eval, navigate, reload, screenshot, console, network, cookies

    private typealias D = DeviceEntries
    private static let device = D.option("device", "Part of a simulator UDID, USB serial or device name, ignoring case", "--device")
    private static let page = [
        device, Parameter("app", .string, "Part of the app name, bundle ID or inspector app ID, ignoring case").with {
            $0.command = [.option("--app"), .option("--bundle")]
        },
        D.option("page", "Exact ref from list, otherwise part of the title or redacted URL, ignoring case", "--page"),
        Parameter("token", .string, "For simulator pages only. Omit when the connection already holds that simulator's lease")
    ]

    private static let listing = [Limit("listing wait for a simulator", 12, "s"), Limit("listing wait for USB", 3, "s")]
    private static let discovery = "On iOS 16.4 and later an app web view can be missing until the app sets isInspectable to true. "
        + "Safari pages do not need this. An empty list can also mean that the simulator is off, or that the USB device does not trust "
        + "this Mac or has Web Inspector off in the settings of Safari. appActive tells whether the app is in front. inspectorAttached tells whether another inspector such as "
        + "Safari has the page open. Known secrets in page URLs show as <hidden>."
    private static let targetNote = "A paused simulator can give no pages. device frozen lists paused simulators. "
        + "This call wakes only simulators leased by this connection."
    private static let commandNote = "A paused simulator can give no pages. List them with gesturectl frozen. "
        + "With --lease or an exact UDID, the command wakes a free simulator or one leased with that token. It stays running."
    private static func filter(_ option: String) -> String {
        "If \(option) matches a running simulator or exactly names a stopped one, no USB device is contacted. "
            + "Otherwise discovery asks USB devices for their names unless restricted to a simulator."
    }
    private static let mask = "Known secrets in URLs, headers, console text and JSON bodies show as <hidden> or as a length. "
        + "No option of this action shows them."

    var entry: Entry {
        switch self {
        case .list:
            return D.tool("webinspector", rawValue, "Discover inspectable pages and connection errors without opening a page",
                          [Self.device], words: ["targets", "WKWebView", "Safari", "USB", "ref", "webview", "tabs", "pages", "inspect",
                                                 "inspectable", "isInspectable", "inspector", "empty", "missing"],
                          commands: [CommandUse("webinspector", takes: []), CommandUse("webinspector list")]).with {
                $0.effect = Effect(changes: "Connects to Web Inspector services on booted simulators and USB devices. No lease or allowance needed.",
                                   unproved: "that an empty result means there are no pages. Discovery failures can omit devices.")
                $0.limits = Self.listing
                for list in Simulator.mcp { $0.notes[list] = Self.discovery + " " + Self.targetNote + " " + Self.filter("device") }
                $0.notes[.command] = Self.discovery + " " + Self.commandNote + " " + Self.filter("--device")
                    + " List ignores GESTUREHUB_LEASE and GESTUREHUB_UDID. --lease and --udid exclude USB."
            }
        case .eval:
            return inspect("Run JavaScript in the live page of an inspectable web view. Code can change the page or send requests", [
                Parameter("code", .string, "Nonempty JavaScript expression", required: true).with { $0.command = [.text("code")] },
                D.flag("await", "Wait for the Promise the code returns, for example fetch(\"/x\").then(r => r.status). "
                    + "Use this only for a Promise. Another object comes back as a description instead of its value", "--await")
            ], #""code":"document.title""#, ["document.title"], ["js", "evaluate", "promise", "script", "execute", "JavaScript", "web view",
                "DOM", "HTML", "title", "localStorage", "local", "storage", "click", "read", "form", "fill"]).with {
                $0.limits.append(Limit("Promise wait", 60, "s"))
                $0.effect = Effect(proves: "the returned value or description, unredacted", unproved: "later asynchronous effects")
            }
        case .navigate:
            return inspect("Request navigation of an inspectable web view by assigning window.location.href", [
                D.argument("url", "Destination URL")
            ], #""url":"https://example.org""#, ["https://example.org"], ["open", "visit", "go", "URL"]).with {
                $0.effect = Self.navigation
            }
        case .reload:
            return inspect("Request a reload of the page in an inspectable web view", [], "", [], ["refresh"]).with { $0.effect = Self.navigation }
        case .screenshot:
            return inspect("Capture the visible viewport of an inspectable web view, excluding native app controls", [D.output], "", ["page.png"],
                           ["picture", "snapshot", "image", "viewport", "webview"]).with {
                $0.limits.append(Limit("each viewport dimension", 16_384, "CSS pixels"))
                $0.notes[.command, default: ""] += " Writes the original image bytes regardless of extension. Check the reported MIME type."
                $0.effect = Effect(unproved: "content outside the viewport")
                let note = "Returns a JPEG when conversion works, otherwise the original image."
                for list in Simulator.mcp { $0.notes[list, default: ""] += " " + note }
            }
        case .console, .network:
            let network = self == .network
            let extra: [Parameter] = network ? [
                D.flag("headers", "Include request and response headers with known sensitive names masked", "--headers"),
                D.flag("bodies", "Try to read XHR and Fetch response bodies after capture. Each body is an entry of its own in the "
                    + "result, not a part of the line of its request. Missing bodies are skipped and base64 is shown as a length. No request bodies", "--bodies")
            ] : []
            return inspect(network ? "Collect web requests of an inspectable web view, with redirects, response status and failures"
                           : "Collect console messages of an inspectable web view",
                           Self.capture + extra, #""seconds":5,"reload":true"#, ["--seconds", "5", "--reload-page"],
                           network ? ["HTTP", "traffic", "XHR", "fetch", "response", "requests", "headers", "bodies"]
                            : ["logs", "JavaScript", "errors", "messages", "debug", "output", "web view"]).with {
                $0.effect = Effect(changes: Self.mask,
                                   unproved: "a complete history or removal of every secret. Treat output as sensitive.")
                for list in Simulator.mcp {
                    $0.notes[list, default: ""] += " Optional navigation or reload changes the page after capture starts and may lose unsaved data."
                }
                $0.notes[.command, default: ""] += " --reload-page reloads the page after capture starts. Unsaved data can be lost."
                $0.notes[.simulator, default: ""] += " If both are given, url wins over reload."
                if network {
                    $0.limits += [Limit("response text per body", 500, "characters"), Limit("extra wait per body", 5, "s")]
                }
            }
        case .cookies:
            return inspect("Read, but not change, the cookies of the page in an inspectable web view, including HttpOnly flags. Values are hidden except for their lengths", [
                D.option("name", "Any part of the cookie name, ignoring case, not only the exact name", "--cookie").with { $0.corrections = ["--name"] },
                D.flag("values", "Show cookie values. They can contain session credentials. Ask the person first", "--values")
            ], #""name":"session""#, ["--cookie", "session"], ["session", "cookie", "filter", "HttpOnly", "values"])
        }
    }

    private static let capture = [
        D.option("seconds", "Collection time after setup", "--seconds", .number(0.5...60)).with {
            $0.fallback = 5
            $0.unit = "seconds"
        },
        D.flag("reload", "Reload this page after enabling collection", "--reload-page"),
        Parameter("navigate_url", .string, "Navigate to this URL after enabling collection").with {
            $0.old = ["url"]
            $0.excludes = [Rule("reload", is: true, on: [.new])]
        }
    ]

    private static let navigation = Effect(changes: "May discard unsaved page data",
                                           proves: "the request was sent. A script that throws is an error",
                                           unproved: "whether loading finished. Check document.readyState and location.href with eval")
    private static let access = "A simulator needs --lease or GESTUREHUB_LEASE or a short command lease. "
        + "For USB give the exact serial with --device. An inherited lease does not apply to that USB page. "
        + "--lease and --udid restrict discovery to simulators. --udid excludes --device. "
        + "Protected or busy devices are refused immediately even with --wait."

    private func inspect(_ purpose: String, _ fields: [Parameter], _ input: String, _ example: [String], _ words: [String]) -> Entry {
        let target = #""page":"Home","token":"T""#
        return D.tool("webinspector", rawValue, purpose, Shape(Self.page + fields),
                      example: input.isEmpty ? target : target + "," + input, words: words + ["WKWebView", "webview", "Safari"],
                      commands: [CommandUse("webinspector " + rawValue, example: ["--page", "Home"] + example)]).with {
            $0.needs = [.engine(["Web Inspector"]), .state("exactly one inspectable page on a booted simulator or trusted USB device. "
                + "The app must be in front and its web view on screen. Otherwise the command can time out. "
                + "Use webinspector list and an exact page ref if several match.")]
            let note = Self.targetNote + " " + Self.filter("device")
                + " Lease the unprotected simulator on this connection, or use physical allow first for USB."
            $0.notes = [.new: note, .simulator: note, .command: Self.access + " " + Self.commandNote + " " + Self.filter("--device")]
            $0.notes[.new, default: ""] += " A token restricts discovery to simulators and selects its simulator when device is absent."
            $0.limits = Self.listing + [Limit("ordinary protocol command", 15, "s")]
            if [.eval, .navigate, .reload, .console, .network].contains(self) {
                $0.limits.append(PhysicalAction.writerWait)
                for list in Simulator.mcp {
                    $0.notes[list, default: ""] += " Only writes to USB pages wait for a turn. Command time starts after admission."
                }
            }
        }
    }
}
