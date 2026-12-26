import Foundation
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// A row of KNOWLEDGE.md with the test "find": `help` with its words gives this entry first, and the entry says what the
/// decision of the row says.
struct AuditRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let query: String
    let name: String
    let says: [String]
    var list = ToolList.new

    init(_ id: String, _ query: String, _ name: String, _ says: [String], on list: ToolList = .new) {
        testDescription = id + " find"
        (self.query, self.name, self.says, self.list) = (query, name, says, list)
    }

    static let all: [AuditRow] = [
        .init("sim-H1", "biometric face id nomatch enroll", "input biometric", ["event", "sensor", "enroll, unenroll, match, nomatch", "face, touch, optic"]),
        .init("sim-H1", "biometric", "input biometric", ["mode", "keyboard"], on: .simulator),
        .init("sim-H2", "language locale timezone keychain", "app env", ["reset_keychain", "reboot", "timezone", "passwords"]),
        .init("sim-H3", "network capture relaunch app", "app net", ["relaunch", "state: an app that net capture started again",
                                                               "op capture with relaunch true"]),
        .init("sim-H4", "mock response body latency", "app net", ["body", "latency_ms", "pattern with *", "in any case"]),
        .init("sim-H4", "remove one mock", "app mock_remove", ["mock_clear", "same url"]),
        .init("sim-H5", "pointer hover", "input pointer_hover", ["vision_hover"]),
        .init("sim-H5", "pointer scroll click", "input pointer", ["at", "move", "click", "down", "up", "scroll", "remove", "device pixels"], on: .simulator),
        .init("sim-H6", "tap coordinates point", "gesture tap", ["portrait screen"]),
        .init("sim-H7", "compare screen baseline", "inspect compare", ["baseline_path", "record_baseline", "6 % of the height", "360 px", "24", "No picture of the differences"]),
        .init("sim-H8", "scenario file steps format", "scenario_file", ["expectScreen", "launchApp", "gesture"]),
        .init("sim-H9", "drag and drop hold before move", "gesture drag", ["hold_before_move"]),
        .init("sim-H9", "pinch and rotate combined", "gesture pinch_rotate", ["pinchRotate"]),
        .init("sim-H10", "swipe distance", "gesture swipe", ["Middle of the path, not its start", "fraction of the screen width", "0.5"]),
        .init("sim-H11", "edge swipe", "gesture edge_swipe", ["at", "distance", "0.45"]),
        .init("sim-H12", "ocr text recognition", "inspect ocr", ["center_x", "center_y", "top left", "Korean, English and Japanese"]),
        .init("sim-H13", "screenshot both screens foldable", "inspect screenshot", ["settle_seconds", "dual", "path", "PNG", "hinge", "last position"]),
        .init("sim-H14", "profile cpu process", "inspect profile", ["process", "SpringBoard", "text, speedscope, gecko", "1 to 60", "hot functions"]),
        .init("sim-H15", "network log filter", "app net", ["filter", "200", "No action clears them"]),
        .init("sim-H16", "trackpad", "input trackpad", ["enabled"]),
        .init("sim-H17", "vision camera head pose", "gesture vision_camera", ["right_m", "up_m", "forward_m", "last pose that was sent", "Positive looks to the left", "85"]),
        .init("sim-H18", "fidelity graphics quality", "app fidelity", ["graphics", "Without it the call reads the quality"]),
        .init("sim-H19", "watch double tap", "input control", ["Apple Watch", "It also sends Space"]),
        .init("sim-H19", "watch wrist flick", "input control", ["Apple Watch", "It also sends Escape"]),
        .init("sim-H20", "benchmark samples", "inspect benchmark", ["samples", "1 to 20"]),
        .init("sim-H21", "processes sort memory", "inspect ps", ["cpu, rss, pid, name", "In the name, the command or the PID"]),
        .init("sim-H22", "app cache install unchanged", "app app_cache", [
            "force", "gesturectl app-cache install always installs, unless --if-changed is given"
        ]),
        .init("sim-H23", "tap fingers taps", "gesture tap", ["1 to 10", "1 to 20"]),
        .init("sim-H23", "wait until element visible", "inspect wait", ["0 to 60"]),
        .init("sim-H23", "screenshot size", "inspect screenshot", ["64 to 8192"]),
        .init("sim-H23", "describe accessibility tree elements", "inspect describe", ["600"]),
        .init("sim-H24", "drag", "gesture drag", ["x1", "y1"], on: .simulator),
        .init("sim-H24", "describe accessibility tree", "inspect describe", ["tree"], on: .simulator),
        .init("sim-H26", "vision zoom two hands rotation", "gesture vision_zoom", ["not confirmed"])
    ]
}

struct AuditFindTests {
    private static let catalog = GestureMCPServer.catalog

    @Test(arguments: AuditRow.all + AuditRow.devices) func find(_ row: AuditRow) {
        let answer = Self.catalog.help(query: row.query, on: row.list)
        let first = answer.prefix { $0 != "\n" }
        #expect(first.hasPrefix(row.name + ":") || first.hasPrefix(row.name + " ("), "\(answer.prefix(300))")
        // The page of the entry alone, so that another hit cannot give the words.
        let entry = Self.catalog.entries.first { $0.name == row.name }
        let page = Self.catalog.help(tool: entry?.tool, action: entry?.action, on: row.list)
        for words in row.says { #expect(page.contains(words), "\(words) is not in \(page)") }
    }

    /// The eight questions of the audit, word for word, each with the entry that answers it. The right one is a hit or the
    /// first of the closest, and no answer denies a feature that exists.
    static let questions: [(String, String)] = [
        ("A loading spinner labelled Loading is on the simulator screen. Block until it has gone away, for at most 20 seconds, "
            + "then continue.", "inspect wait_gone"),
        ("Fold the iPhone Duo simulator I have leased to about 60 degrees, then tell me the angle it really has.", "input control"),
        ("I want to see how my app com.example.shop reacts when its server api.example.com is down: every request to it should "
            + "get a 503 with the body {\"error\":\"down\"}. Set that up on my leased simulator.", "app net"),
        ("On the iPad simulator, rest the mouse pointer on the Save button without clicking, so that I can check its hover "
            + "highlight in a screenshot.", "input pointer_hover"),
        ("Press the button called Continue in the app on my leased simulator and show me what changed on the screen, without "
            + "taking a picture.", "gesture tap"),
        ("On the Vision Pro simulator, move the viewpoint half a metre forward and then look 30 degrees to the left.",
         "gesture vision_camera"),
        ("Start com.example.app on my leased simulator with the launch argument -UITestMode 1.", "app launch_arguments"),
        ("The app on my leased iPhone SE simulator is showing its Touch ID prompt. Make the fingerprint be rejected so that I "
            + "can see the error screen.", "input biometric")
    ]

    /// Questions of people who do not know the words of the entries. None of them is a row of KNOWLEDGE.md.
    static let plainQuestions: [(String, String)] = [
        ("dismiss the onscreen keyboard", "input toggle_keyboard"), ("simulate Face ID failure", "input biometric"),
        ("reset simulator keychain", "app env"), ("mock an HTTP timeout", "app net"), ("scroll down a list", "gesture swipe"),
        ("press the volume up button", "input button"), ("wait for a button to appear", "inspect wait"),
        ("type Korean text using keyboard keys", "input type"), ("record a video of the screen", "gesturectl record"),
        ("read text from a game screen", "inspect ocr"), ("fold the phone to 90 degrees", "input control"),
        ("take screenshots of both foldable screens", "inspect screenshot"), ("change the timezone", "app date_time"),
        ("set fake GPS coordinates", "app location"), ("grant camera permission", "app privacy"),
        ("drag and drop an item by holding first", "gesture drag"), ("turn the Apple Watch crown", "input control"),
        ("clear the network request log", "app net_log_clear"), ("uninstall an app", "app uninstall"),
        ("press backspace or escape key", "gesturectl hid"), ("hover the mouse over a button on iPad", "input pointer_hover"),
        ("launch an app with command line arguments", "app launch_arguments"), ("delete a single network mock", "app mock_remove"),
        ("pinch and twist at the same time", "gesture pinch_rotate"), ("read the clipboard", "input clipboard")
    ]

    @Test("audit questions", arguments: questions + plainQuestions) func question(_ query: String, _ name: String) throws {
        let answer = Self.catalog.help(query: query)
        let parts = answer.components(separatedBy: "Closest entries:\n")
        let first = try #require(parts.last)
        #expect([":", " "].contains { first.hasPrefix(name + $0) }, "\(answer.prefix(900))")
        if parts.count > 1 { #expect(answer.hasPrefix("No entry covers: ")) }
        let isMissing = Self.catalog.entries.contains { $0.name == name && $0.kind == .unsupported }
        let line = first.prefix { $0 != "\n" }
        #expect(line.contains("(does not exist)") == isMissing, "\(line)")
        #expect(!answer.contains("No such feature"))
    }

    /// "wait until gone" is not answered with `wait`.
    @Test func nothingWaitsForTheEnd() {
        for query in ["wait until gone", "wait until the element disappears", "wait for spinner to vanish"] {
            #expect(Self.catalog.help(query: query).hasPrefix("inspect wait_gone"), "\(query)")
        }
    }
}
