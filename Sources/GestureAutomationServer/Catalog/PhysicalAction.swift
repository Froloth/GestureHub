import GestureCore
import HubCatalog
import PhysicalDeviceKit
import SimulatorCoordination

enum PhysicalAction: String, CaseIterable, Sendable {
    case list, allow, release, screenshot, ocr, tap, swipe, button, type, replay = "sensor_replay"
    case start = "xctest_start", status = "xctest_status", ping = "xctest_ping", activate = "xctest_activate"
    case describe = "xctest_describe", wait = "xctest_wait", testTap = "xctest_tap", testSwipe = "xctest_swipe"
    case testType = "xctest_type", testOCR = "xctest_ocr", stop = "xctest_stop"

    static let writerWait = Limit("wait for another writer of this device", GestureMCPServer.deviceWaitLimit, "s", on: Simulator.mcp)

    var writesDevice: Bool {
        switch self {
        case .list, .allow, .release, .screenshot, .ocr, .status, .ping, .describe, .wait, .testOCR: false
        case .tap, .swipe, .button, .type, .replay, .start, .activate, .testTap, .testSwipe, .testType, .stop: true
        }
    }

    private typealias D = DeviceEntries
    private typealias Policy = PhysicalXCTestPolicy
    private static let id = "11111111-2222-3333-4444-555555555555"
    private static let uuid = "CoreDevice UUID from physical list, not a name or hardware UDID"
    private static let allowed = "Use physical allow on this connection first. Omit device to use that selection."
    private static let connection = "Trust this Mac and pair in Xcode. A previously paired network device can open a tunnel "
        + "on use. For Apple Watch pair the companion iPhone and trust this Mac on the watch."

    private static let problem = "connection_problem says why the device cannot be used now and what to do. "
        + "A device with a connection problem cannot be allowed. "
    private static let languages = Simulator.languages("Without it the language is detected")
    private static let reading = ["text", "recognize", "vision", "read", "game", "canvas", "words", "iPhone"]
    private static let found = Effect(proves: "text that was found, with its confidence", unproved: "that all visible text was found")
    private static let points = " A point outside the screen sends nothing. The error names width and height in points. "
        + "Multiply the screenshot x coordinate in pixels by the screen width in points and divide by the picture width. "
        + "Use the heights for y."
    private static let lineBreak = " A line break presses Return and can send a message."
    private static let lifetime = Double(PhysicalRunnerRegistration.executionAllowance)

    private var simulatorAction: String? {
        switch self {
        case .screenshot: "inspect screenshot"
        case .ocr, .testOCR: "inspect ocr"
        case .tap, .testTap: "gesture tap"
        case .swipe, .testSwipe: "gesture swipe"
        case .button: "input button"
        case .type, .testType: "input type"
        case .describe: "inspect describe"
        case .wait: "inspect wait"
        case .start, .activate: "app launch"
        case .ping, .status, .stop: "inspect describe"
        default: nil
        }
    }

    var entry: Entry {
        let own: Entry
        switch self {
        case .list:
            own = page("List real iPhones, iPads and Apple Watches visible to devicectl", [], words: ["connected", "USB", "paired", "UUID", "devices"],
                       commands: [CommandUse("physical"), CommandUse("physical list")]).with {
                let approved = " approved:true means the person already chose this UUID. Missing or false means ask first."
                    + " revoked:true means that somebody withdrew the approval. Do not use the device then, unless the person asks for it again."
                    + " approvals_problem says that the saved approvals cannot be read, so nobody knows them."
                let users = " selected_by has every connection that works with the device now, with its name, purpose and ends_at. "
                    + "this_connection marks yours."
                    + " in_use is the turn queue of this UUID: the connection that writes now and how many wait."
                    + " approvals_shared:false means that GestureHub.app is not behind this connection. Then its approvals and runners"
                    + " are its own and end with it."
                $0.notes = [.new: Self.problem + Self.connection + approved + users, .simulator: Self.connection + approved,
                            .command: "With --json, " + Self.problem + Self.connection]
                $0.effect = Effect(unproved: "reachability, lock state or readiness for input")
            }
        case .allow:
            own = page("Allow one connected physical device on this connection", [
                Parameter("device", .string, Self.uuid, required: true),
                D.flag("approved_only", "Set it whenever nobody has just chosen the device in this conversation, for example because approved "
                    + "is true, and in every script. Fails with not_approved without an approval. Approves and saves nothing")
                    .with { $0.lists = [.new] },
                D.flag("undo_revoke", "Approves a revoked device again. Set it only when the person asked in this conversation to use "
                    + "this device again. Never in a script, never because a call was refused, and not with approved_only").with {
                    $0.lists = [.new]
                    // The tool list shows a unit, so an agent reads the condition before it opens the help.
                    $0.unit = "only when the person asks"
                },
                Parameter("hardware_udid", .string, "The hardwareUDID of list that you checked. When the UUID has other hardware now, "
                    + "the call fails with no_such_device and approves nothing").with { $0.lists = [.new] },
                Parameter("ttl_seconds", .number(PhysicalWork.range), "How long your work with the device takes, from now. You decide it and do not "
                    + "ask the person. Without it a new selection gets \(Int(PhysicalWork.usualSeconds)) and a present one keeps its end").with {
                    $0.lists = [.new]
                    $0.unit = "seconds"
                },
                Parameter("purpose", .string, "What you do with the device, in words that the person understands. The app shows it").with { $0.lists = [.new] }
            ], example: "\"device\":\"\(Self.id)\"", words: ["select", "authorize", "pair", "trust", "UUID", "switch", "another", "choose", "permission"]).with {
                // The first example is the call of an agent that comes back.
                $0.examples.insert(#"{"action":"allow","device":"\#(Self.id)","approved_only":true,"ttl_seconds":1800,"purpose":"Check the login screen"}"#, at: 0)
                $0.needs = [.state(Self.connection)]
                $0.notes[.new] = "Set the time that your work needs. When it takes longer, call allow again with a new ttl_seconds: it counts from now, "
                    + "earlier or later. Call release when you are done. After ends_at no new call starts and each one gives work_time_ended, "
                    + "but an input that is going out is not cut. allow with a new time goes on, without a person. Other connections have times of their own. "
                    + "Returns the portrait size in points read by the last input on this connection, if any. After a display change it can be old. "
                    + "approval_saved:false means that the approval of this device is not in the file of GestureHub.app now. A warning says why. "
                    + "The next allow or revoke that can write the file saves it too. Without the app there is no file and no warning, "
                    + "and the approval ends with the process."
                $0.effect = Effect(changes: "Ask the person before the first allow of a UUID, unless approved is true. This call asks nobody. "
                    + "Select it on each connection. GestureHub.app remembers the approval, also after a restart, until somebody revokes it: "
                    + "the person in the menu of the app, or release with revoke:true. The approval says which device, not for how long. Without the app it ends with the process. A revoked device is refused with approval_revoked "
                    + "when it is connected and paired, for every client and also after a restart. Only the selected UUID is available to physical and USB webinspector. "
                    + "Calls that write to one device take turns in the app. Nothing is reserved between your calls. "
                    + "Standalone clients, direct HID commands and Xcode do not wait for these turns.",
                    unproved: "that the device is unlocked. XCTest needs xctest_start on this connection")
            }
        case .release:
            own = selected("Clear this connection’s physical device selection", [
                D.flag("revoke", "Withdraw the approval of this UUID, end its selection on all app connections, stop its runner and refuse "
                    + "it from now on, until the person approves it again")
            ], words: ["disconnect", "forget", "revoke"]).with {
                for list in Simulator.mcp { $0.notes[list] = "Omit device to use the current selection." }
                $0.effect = Effect(changes: "Your work time ends at once. Release and MCP disconnect keep the approval in GestureHub.app, and the warm runner "
                    + "until the latest ends_at that a connection set for the device. "
                    + "Use xctest_stop for teardown only, or revoke:true to clear both. "
                    + "With an explicit UUID you can revoke after release. released reports a matching selection, revoked reports a removed approval. "
                    + "A device that had no approval is not remembered as revoked.")
                $0.notes[.new, default: ""] += " With revoke, approvals_shared:false means that the approvals of GestureHub.app were not changed."
            }
        case .screenshot:
            own = selected("Capture a single frame of the allowed iPhone, iPad or Apple Watch, even when locked", [
                Parameter("max_size", .integer(64...8192), "Longest side of the converted JPEG").with {
                    $0.unit = "pixels"
                    $0.fallback = 1024
                }, D.output
            ], words: ["image", "picture", "screen", "locked", "iPhone"], cli: ["phone.png"]).with {
                for list in Simulator.mcp {
                    $0.notes[list, default: ""] += " If conversion fails the original PNG can exceed max_size."
                }
                $0.notes[.command, default: ""] += " Writes the original full-size PNG regardless of extension."
            }
        case .ocr:
            own = selected("Read the text on the screen of the allowed iPhone, iPad or Apple Watch without a runner, also from games and canvases",
                           [Self.languages], words: Self.reading).with {
                $0.lists = [.new]
                $0.notes[.new, default: ""] += " center_x and center_y are the middle of the text as fractions of the picture of the whole screen. "
                    + "They are not always points for xctest_tap. Use xctest_ocr for those."
                $0.effect = Self.found
            }
        case .testOCR:
            own = runner("With a ready runner of xctest_start, read the text in the picture of its app, also from games and canvases, "
                + "with the points for xctest_tap", words: Self.reading + ["coordinates", "landscape"], foreground: true).with {
                $0.lists = [.new]
                $0.shape.fields.append(Self.languages)
                $0.notes[.new, default: ""] += " center_x and center_y are fractions of the app frame, as xctest_tap takes them, "
                    + "also in landscape or when the app does not fill the screen."
                $0.effect = Self.found
            }
        case .tap:
            own = raw("Tap or hold one point on the allowed iPhone or Apple Watch", [
                Self.point("x"), Self.point("y"), Self.seconds(0.05)
            ], #""x":50,"y":80,"seconds":1"#, ["50", "80", "--seconds", "1"], [
                "long press", "touch", "hold", "duration", "button", "iPhone", "hold down", "points", "seconds", "cable"
            ])
        case .swipe:
            own = raw("Swipe between two points on the allowed iPhone or Apple Watch", [
                Self.point("x", start: true), Self.point("y", start: true), Self.point("x2"), Self.point("y2"), Self.seconds(0.3)
            ], #""x":50,"y":80,"x2":50,"y2":20"#, ["50", "80", "50", "20"], ["drag", "scroll", "touch"]).with {
                $0.notes[.simulator, default: ""] += " Use x and y together or x1 and y1 together for the start."
            }
        case .button:
            own = raw("Press or hold a hardware button of the allowed iPhone to change the volume, lock the phone or go home", [
                Parameter("button", .choice(PhysicalButton.allCases.map { Choice($0.rawValue) }),
                          "lock and side do the same. With a passcode the device then refuses input and XCTest interaction "
                            + "until the person unlocks it", required: true)
                    .with { $0.command = [.argument("button")] }, Self.seconds(0.1)
            ], #""button":"home","seconds":0.1"#, ["home"], ["long", "hold", "side", "power", "volume", "lock", "iPhone"])
        case .type:
            own = raw("Type US hardware keyboard characters into the focused field on the allowed iPhone", [
                Parameter("text", .limited(characters: PhysicalDeviceManager.maxTypeLength), "Keystrokes in the US layout", required: true)
                    .with { $0.command = [.text("text")] }
            ], #""text":"Hello""#, ["Hello"], ["keyboard", "enter", "text"]).with {
                for list in Simulator.mcp {
                    $0.notes[list, default: ""] += " Other characters such as Korean or emoji are refused. Use xctest_type with a ready runner."
                }
                $0.notes[.command, default: ""] += " Other characters such as Korean or emoji need physical xctest_type with a ready runner over MCP."
                $0.notes[.command, default: ""] += " Give the text as one quoted word. Outside quotes --udid, --lease, --wait and --owner "
                    + "with their values, --as <word>, --help, -h, --json, --no-app, --apple-encoder and --dump are read as options and not typed."
                $0.validation = Validation("The US keyboard must be able to type every character") { input, _ in
                    guard Keyboard.canType(try input.require("text")) else { throw GestureHubError("text requires US keyboard characters") }
                }
            }
        case .replay:
            own = selected("Stage a sensor timeline for an app on a real device that contains the package SensorReplay", [
                Parameter("bundle_id", .string, "Installed app's bundle identifier", required: true),
                Parameter("timeline", .union([.anyObject, .string]), "Sensor timeline object or file path", required: true).with {
                    $0.document = SimulatorDocument.timelineName
                    $0.old = [OldSpelling("path", keepsName: true, type: .string)]
                    $0.documentText = [.simulator]
                }
            ], example: #""bundle_id":"org.example","timeline":"sample.json""#, words: [
                "workout", "location", "microphone", "camera", "motion", "heart", "rate", "steps", "gps", "route",
                "fake", "accelerometer", "iPhone", "iPad", "Apple Watch", "feed"
            ]).with {
                $0.needs.append(.state("access to the data container of an app installed with a development signature "
                    + "that contains the SensorReplay package and reads its timelines"))
                $0.effect = Effect(changes: "Writes Documents/\(SensorReplayStager.defaultPrefix)<UUID>.json and a .ready marker. "
                    + "A failure may leave files.", proves: "the data matched on readback before sending the marker",
                                   unproved: "that the app read the file or any system sensor changed")
                $0.limits += [Limit("each devicectl copy", Double(SensorReplayStager.Backend.copySeconds), "s"),
                              Limit("wall clock including service setup per copy", SensorReplayStager.Backend.wallClock, "s")]
                $0.relatedCommand = ["sensor-replay", "org.example", "sample.json", "--device", "11111111-2222-3333-4444-555555555555"]
                let cli = " Three copies can take longer than one MCP call. After a timeout, a cancelled call or a closed connection the file can still become ready. "
                    + "Do not send it again at once. The command has no MCP time limit."
                $0.notes[.new, default: ""] += cli
                $0.notes[.simulator, default: ""] += " timeline also accepts JSON text." + cli
            }
        case .start:
            own = selected("Start or reuse a signed XCTest runner on iPhone, iPad or Apple Watch and select the target app", [
                Parameter("bundle_id", .limited(bytes: 255), "Installed target app. Dotted ASCII letters, digits and hyphens. "
                    + "Excludes the home screen (com.apple.springboard), Settings, the Watch app, App Store, TestFlight, "
                    + "Wallet and system apps for sign-in and approvals", required: true)
                    .with { $0.command = [.argument("bundle_id")] },
                D.flag("reuse_only", "Fail with the code no_runner instead of starting a runner, which can ask the person for approval")
                    .with { $0.lists = [.new] },
                D.flag("undo_revoke", "Approve the device again after a revoke. Only when the person asks for it. "
                    + "Only for the runner of GestureHub.app", "--undo-revoke").with { $0.lists = [.command] }
            ], example: #""bundle_id":"org.example""#, words: ["test", "prepare", "sign", "runner", "timeout", "session", "idle", "UI", "build", "settings", "set"],
                           cli: ["org.example"]).with {
                $0.notes[.command] = "Keeps this terminal open and prints a CLI session UUID when ready. Bring the app forward on the device. "
                    + "Use that UUID in another terminal for xctest_tap or xctest_swipe. Ctrl-C detaches from the app-hosted runner. Standalone CLI and --no-app run a private runner, "
                    + "stop it at the end, and neither read nor change the approvals of the app. "
                    + "With GestureHub.app it approves a device that nobody has approved yet, for every program of this macOS account, "
                    + "after it has checked the device, its lock and the files of the signed runner. It does not check that the target app is installed "
                    + "or that the device accepts the runner. The approval stays when the start then fails. "
                    + "A revoked device is refused."
                $0.validation = Validation("The target must pass the XCTest bundle policy") { input, _ in
                    try Policy.checkTarget(try input.require("bundle_id", as: String.self))
                }
                $0.needs += [.state("an unlocked paired or USB device with a hardware UDID, and a registered signed runner. "
                    + "Run python3 <GestureHub.app>/Contents/Resources/PhysicalRunner/prepare.py --platform iOS --team <TEAM_ID> "
                    + "--bundle-prefix <PREFIX> --output <DIR> first. Use watchOS for Watch. Prepare once per platform. "
                    + "Ask the person for the team and prefix. Keep the output folder for every session. "
                    + "Add --allow-provisioning-updates when Xcode lacks a runner profile. It can change the developer account.")]
                $0.effect = Effect(changes: "GestureHub.app keeps the runner across physical release and MCP connections, until the latest ends_at "
                    + "that a connection set with allow. XCTest itself ends it 86400 s after its start. When your work goes on after that, "
                    + "call xctest_start again. The device can then ask the person for UI Automation. A ready runner activates bundle_id, even a different app, "
                    + "without restarting xcodebuild. After a target change other connections must call xctest_start again. "
                    + "Poll xctest_status before changing apps during startup. A cold start runs xcodebuild and installs the signed runner. "
                    + "Only the person may approve UI Automation. Retry start after a failed launch. Rebuild older runners with prepare.py. "
                    + "The result reports reused and transport (usbLoopback or containerFiles). Poll xctest_status until ready, "
                    + "then xctest_activate if needed. xctest_stop, revocation, disconnection, these times or app quit ends the runner. "
                    + "After a transport change, allow again. Without the app, runner reuse ends at process exit.",
                    unproved: "readiness or foreground state")
                $0.limits += [Limit("idle between runner requests", Self.lifetime, "s"), Limit("runner lifetime", Self.lifetime, "s"),
                              Limit("automatic keep-alive ping on USB", PhysicalXCTestTransportKind.usbLoopback.keepAliveInterval, "s"),
                              Limit("automatic keep-alive ping on Watch or network", PhysicalXCTestTransportKind.containerFiles.keepAliveInterval, "s"),
                              Limit("USB iPhone or iPad startup", 90, "s"), Limit("Watch or network file transport startup", 240, "s")]
            }
        case .status:
            own = runner("Poll after xctest_start. Only status moves the session from starting to ready",
                         words: ["progress", "poll", "ready", "startup"], ready: false).with {
                $0.effect = Effect(proves: "starting or ready. An ended runner gives an error. Then call xctest_start again. "
                    + "A ready session automatically sends keep-alive pings when idle, up to the total runner lifetime. "
                    + "Polling xctest_status does not postpone them.")
                $0.limits.append(Limit("total runner lifetime", Self.lifetime, "s"))
            }
        case .ping:
            own = runner("Ask an already ready runner of xctest_start to reply. Does not advance startup or check the foreground app",
                         words: ["alive", "connection"])
        case .activate:
            own = runner("With a ready runner of xctest_start, bring its app to the front. Starts it if needed. For another app call xctest_start again",
                         words: ["launch", "open", "focus", "foreground"])
        case .describe:
            own = runner("With a ready runner of xctest_start, read an accessibility snapshot of its app: element identifiers, labels and values",
                         words: ["tree", "elements", "inspect", "AX", "truncated"], foreground: true).with {
                $0.shape.fields.append(D.flag("structured", "Return elements as fields for a program instead of an indented text")
                    .with { $0.lists = [.new] })
                $0.limits += [Limit("nodes", Policy.maxDescribeNodes), Limit("depth", Policy.maxDescribeDepth),
                              Limit("identifier, label or value", Policy.maxFieldBytes, "UTF-8 bytes"),
                              Limit("encoded rows", 960, "KiB")]
                $0.effect = Effect(proves: "type gives the XCUIElement.ElementType number. 7 alert, 9 button, 40 switch, 42 link, "
                    + "43 image, 45 search field, 46 scroll view, 48 static text, 49 text field, 50 secure text field, "
                    + "52 text view, 75 cell. The result has no positions.", unproved: "completeness. Fields can be shortened even without the truncated marker. "
                    + "Values may be sensitive.")
            }
        case .wait:
            own = element("With a ready runner of xctest_start, wait for at least one matching element. found is false at timeout. Does not test hittability", [
                Parameter("seconds", .number(0...Policy.maxWaitSeconds), "Zero checks once").with {
                    $0.unit = "seconds"
                    $0.fallback = 3
                }
            ])
        case .testTap, .testSwipe:
            own = coordinateInput()
        case .testType:
            own = element("With a ready runner of xctest_start, tap one enabled, hittable text field, text view or search field and type at the insertion point. "
                + "No secure fields. Does not clear existing text", [
                    Parameter("text", .limited(characters: Policy.maxTypeCharacters, bytes: Policy.maxTypeBytes),
                              "Text sent with XCTest", required: true)
                ], text: true)
        case .stop:
            own = runner("Stop the shared XCTest runner for this UUID and remove temporary test files. stopped is false without a session. "
                + "clean is there only with stopped true and reports a normal successful process exit. The physical device stays allowed.",
                         words: ["close", "end", "terminate"], ready: false)
        }
        return own.with {
            $0.keywords.append("real")
            if rawValue.hasPrefix("xctest_") { $0.keywords += ["iPhone", "iPad", "Apple Watch"] }
            if self == .testTap { $0.keywords.append("button") }
            if self == .testType { $0.keywords += ["Korean", "emoji"] }
            if let simulatorAction { $0.distinctions = [Distinction(simulatorAction, "works on a leased simulator")] }
            for list in Simulator.mcp {
                $0.notes[list, default: ""] += " When one MCP call reaches its limit, the work can go on. Until it ends every physical call "
                    + "on this connection is refused, including release and xctest_stop."
            }
            if writesDevice { $0.limits.append(Self.writerWait) }
            $0.limits.append(Limit(writesDevice ? "one MCP call after its turn" : "one MCP call",
                                   PhysicalCallGate.defaultLimit, "s", on: Simulator.mcp))
        }
    }

    private func page(_ purpose: String, _ fields: [Parameter], example: String = "", words: [String],
                      commands: [CommandUse] = []) -> Entry {
        D.tool("physical", rawValue, purpose, Shape(fields), example: example, words: words, commands: commands)
    }

    private func selected(_ purpose: String, _ fields: [Parameter], example: String = "", words: [String], cli: [String]? = nil) -> Entry {
        let device = D.argument("device", Self.uuid, required: false).with { $0.presence = .requiredOn([.command]) }
        let commands = cli.map { [CommandUse("physical " + rawValue, example: [Self.id] + $0)] } ?? []
        return page(purpose, [device] + fields, example: example, words: words, commands: commands).with {
            $0.notes = [.new: Self.allowed, .simulator: Self.allowed,
                        .command: "Allows the specified device only during this command. " + Self.connection]
        }
    }

    private static func seconds(_ value: Double) -> Parameter {
        D.option("seconds", value == 0.3 ? "Swipe duration" : "Hold duration", "--seconds", .number(0.02...10)).with {
            $0.unit = "seconds"
            $0.fallback = .number(value)
        }
    }

    private static func point(_ key: String, start: Bool = false) -> Parameter {
        let x = key.hasPrefix("x")
        return Parameter(key, .number(0...SimulatorLimits.open), (start ? "Start. " : key.count == 2 ? "End. " : "")
            + (x ? "From left, below screen width" : "From top, below screen height"), required: true).with {
            $0.unit = "points of the portrait screen, not fractions and not pixels"
            $0.command = [.argument(key)]
            if start { $0.old = [.init(key + "1", keepsName: true, companion: x ? "y1" : "x1")] }
        }
    }

    private func raw(_ purpose: String, _ fields: [Parameter], _ input: String, _ cli: [String], _ words: [String]) -> Entry {
        let watch = self == .tap || self == .swipe
        return selected(purpose, fields, example: input, words: words + ["HID", "raw", "portrait"], cli: cli).with {
            $0.needs = [.engine(["CoreDevice HID"]), .family(watch ? ["iPhone", "Apple Watch"] : ["iPhone"]),
                        .state("unlocked display in portrait, not rotated. A phone that lies flat is fine when its last "
                            + "known orientation was portrait." + (watch ? " Watch reports no orientation, so it is not checked." : ""))]
            for list in [ToolList.new, .simulator, .command] {
                if watch {
                    $0.notes[list, default: ""] += list == .new
                        ? " physical allow returns the last input’s cached size in points, which can be old after a display change."
                        : " No action on this list returns the screen size."
                    $0.notes[list, default: ""] += Self.points
                }
                if self == .type { $0.notes[list, default: ""] += Self.lineBreak + " The phone's input language can change the letters." }
            }
            $0.effect = Effect(changes: "Input needs the CoreDevice framework of the installed Xcode. Screenshots work without it. "
                + "A locked device or landscape orientation gives an error without sending input.",
                               proves: "acknowledged true means the connection took all messages. With false delivery is unknown.",
                               unproved: "whether the app reacted. Look at the screen before repeating input.")
        }
    }

    private func runner(_ purpose: String, words: [String], ready: Bool = true, foreground: Bool = false) -> Entry {
        selected(purpose, [], words: words + ["XCTest"]).with {
            if self != .stop { $0.needs.append(.state(ready ? "a ready runner from xctest_status and an unlocked device" : "xctest_start")) }
            if foreground { $0.needs.append(.state("target app in foreground. Call xctest_activate first")) }
            if ready {
                $0.limits += [Limit("reply of an iPhone or iPad on USB", 20, "s"), Limit("reply of an Apple Watch or network device", 45, "s")]
                for list in Simulator.mcp {
                    $0.notes[list, default: ""] += " When the runner does not reply within its reply limit, the session ends. Do not repeat input. "
                        + "Look at the screen, then start a new session. A refusal such as no matching element keeps the session."
                }
            }
        }
    }

    private func coordinateInput() -> Entry {
        let swipe = self == .testSwipe
        let purpose = swipe ? "Swipe between two normalized points in the foreground app with XCTest"
            : "Tap one enabled, hittable element by identifier or label, or a normalized point in the foreground app with XCTest"
        return runner(purpose, words: ["coordinates", "landscape", "game"] +
            (swipe ? ["scroll", "drag", "element"] : ["identifier", "label", "accessibility"]), foreground: true).with { entry in
            entry.shape.fields[0].lists = Simulator.mcp
            entry.shape.fields.append(Simulator.onlyCommand(D.argument("session", "CLI session UUID printed by physical xctest_start")))
            if !swipe {
                entry.shape.fields += ["identifier", "label"].map { key in
                    D.option(key, "Exact match", "--" + key, .limited(bytes: Policy.maxSelectorBytes))
                }
                entry.shape.groups = [.one([["identifier"], ["label"], ["x", "y"]])]
            }
            let keys = swipe ? ["x", "y", "x2", "y2"] : ["x", "y"]
            entry.shape.fields += keys.map { key in
                Parameter(key, .number(0...1), (key.count == 2 ? "End. " : "") + (key.hasPrefix("x") ? "From left" : "From top"),
                          required: swipe).with {
                    $0.unit = "fraction of the current app frame"
                    $0.command = [.argument(key)]
                }
            }
            if swipe {
                entry.shape.fields.append(D.option("seconds", "Press before dragging", "--seconds", .number(Policy.pressSeconds)).with {
                    $0.unit = "seconds"
                    $0.fallback = .number(Policy.defaultPressSeconds)
                })
                entry.shape.fields.append(D.option("hold", "Stay on the end before lifting", "--hold", .number(Policy.pressSeconds)).with {
                    $0.unit = "seconds"
                    $0.fallback = .number(0)
                })
                entry.validation = Validation("Start and end must differ. seconds and hold together are at most 10") { input, _ in
                    try Policy.checkSwipe(x: input.require("x"), y: input.require("y"), x2: input.require("x2"),
                                          y2: input.require("y2"), seconds: input.require("seconds"), hold: input.require("hold"))
                }
            }
            entry.examples = swipe ? [#"{"action":"xctest_swipe","x":0.5,"y":0.8,"x2":0.5,"y2":0.2}"#]
                : [#"{"action":"xctest_tap","identifier":"field"}"#, #"{"action":"xctest_tap","x":0.5,"y":0.4}"#]
            entry.commands = [CommandUse("physical " + rawValue, example: [Self.id] + (swipe ? ["0.5", "0.8", "0.5", "0.2"] : ["0.5", "0.4"]))]
            entry.notes[.command] = "Use a CLI session from physical xctest_start. Keep its terminal open."
            entry.effect = Effect(changes: "Use fractions of the current app frame, including iPad landscape. Rebuild older runners with prepare.py. "
                + "Coordinate input needs no accessibility element.", proves: "XCTest dispatched input. Coordinates return the app frame size in points.",
                                  unproved: "the resulting screen or text. Check before retrying.")
        }
    }

    private func element(_ purpose: String, _ fields: [Parameter], text: Bool = false) -> Entry {
        runner(purpose, words: ["element", "identifier", "label", "accessibility"], foreground: true).with {
            $0.shape.fields += ["identifier", "label"].map { Parameter($0, .limited(bytes: Policy.maxSelectorBytes), "Exact match") }
            $0.shape.fields += fields
            $0.shape.groups = [.one([["identifier"], ["label"]])]
            let extra = text ? #","text":"Hello""# : ""
            $0.examples = ["{\"action\":\"\(rawValue)\",\"identifier\":\"field\"\(extra)}"]
            if self != .wait {
                $0.needs.append(.state("an enabled, uncovered element on screen. This call does not scroll. "
                    + "Use xctest_swipe to scroll first."))
                $0.effect = Effect(changes: text ? Self.lineBreak : "", proves: "XCTest dispatched input",
                                   unproved: "the resulting screen or text. Check before retrying.")
            }
        }
    }
}
