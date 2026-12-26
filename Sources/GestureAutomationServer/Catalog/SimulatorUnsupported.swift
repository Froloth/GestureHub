import HubCatalog

/// What agents look for in the simulator tools and do not find. Each one was searched for in all areas and commands.
enum SimulatorUnsupported: String, CaseIterable, Sendable {
    case waitGone = "wait_gone"
    case pointerHover = "pointer_hover"
    case launchArguments = "launch_arguments"
    case pinchRotate = "pinch_rotate"
    case removeMock = "mock_remove"
    case clearNetworkLog = "net_log_clear"
    case networkBodies = "net_bodies"
    case uninstall
    case clearData = "clear_data"
    case clearLocation = "location_clear"
    case clipboard

    var entry: Entry {
        switch self {
        case .waitGone: missing(
            "inspect", "Wait until an element is gone, disappears or is no longer visible", ["hidden", "vanish", "spinner", "until", "away"],
            because: "inspect wait ends when an element appears; no simulator action waits for the opposite, and neither does physical "
                + "xctest_wait on a real device. In a chromium page browserctl wait can",
            nearest: .call(Call("inspect", #"{"action":"wait","token":"T","target":{"label":"what comes next"}}"#)))
        case .pointerHover: missing(
            "input", "Hover a pointer, mouse or cursor over an element", ["mouse", "cursor", "trackpad", "ipad", "rest", "without", "clicking", "button"],
            because: "the simulator tools send touches, which have no hover. On an iPhone or iPad a tap or a drag comes closest; "
                + "on Apple Vision Pro gesture vision_hover shows the highlight",
            nearest: .call(Call("gesture", #"{"action":"tap","token":"T","x":0.5,"y":0.5}"#)))
        case .launchArguments: missing(
            "app", "Start an app with launch arguments or environment variables", ["argv", "command", "line", "parameters", "flags", "env", "variable"],
            because: "app launch only takes the bundle identifier. Outside GestureHub, xcrun simctl launch <udid> <bundle-id> "
                + "<arguments> gives arguments, and SIMCTL_CHILD_<NAME> in its environment a variable",
            nearest: .call(Call("app", #"{"action":"launch","token":"T","bundle_id":"com.example.app"}"#)))
        case .pinchRotate: missing(
            "gesture", "Pinch and rotate in one movement", ["zoom", "twist", "together", "same", "time", "combined"],
            because: "gesture pinch and gesture rotate are two calls. A gesture step of kind pinchRotate in a scenario file "
                + "does both at once; help {\"tool\":\"scenario_file\"} has the format. A person can run 핀치·회전 in the gesture tab of GestureHub",
            nearest: .call(Call("app", #"{"action":"scenario","token":"T","path":"/tmp/pinch-rotate.json"}"#)))
        case .removeMock: missing(
            "app", "Remove one network mock", ["delete", "single", "net", "fake"],
            because: "net can only remove all mocks. mock_add with the same url replaces that one",
            nearest: .call(Call("app", #"{"action":"net","token":"T","op":"mock_clear"}"#)))
        case .clearNetworkLog, .networkBodies, .uninstall, .clearData, .clearLocation, .clipboard: outside
        }
    }

    /// What simctl or another tool has, and no action of a simulator.
    private var outside: Entry {
        switch self {
        case .clearNetworkLog: missing(
            "app", "Clear, empty or reset the network request log", ["net", "delete", "requests", "recorded", "traffic"],
            because: "the recorded requests are kept, and net log gives the last \(SimulatorLimits.networkEvents). A filter leaves "
                + "out the others",
            nearest: .call(Call("app", #"{"action":"net","token":"T","op":"log","filter":"/login"}"#)))
        case .networkBodies: missing(
            "app", "Read the headers or the body of a network request or response", ["net", "payload", "content", "json", "inspect"],
            because: "net log has the method, address, status and time of a request and the size of the answer, no headers and no body. For a web "
                + "page, webinspector network can show headers with headers:true and up to 500 characters of XHR and Fetch "
                + "response text with bodies:true. It has no request bodies",
            nearest: .call(Call("app", #"{"action":"net","token":"T","op":"log"}"#)))
        case .uninstall: missing(
            "app", "Uninstall an app, delete or remove it from the simulator", ["erase", "remove app", "clean install", "get rid", "home screen icon"],
            because: "no action removes an app; install replaces it and keeps its data. Outside GestureHub, xcrun simctl uninstall <udid> <bundle-id> "
                + "removes it with its data",
            nearest: .call(Call("app", #"{"action":"install","token":"T","path":"/tmp/Demo.app"}"#)))
        case .clearData: missing(
            "app", "Clear the data of an app, such as its files, database and UserDefaults",
            ["reset", "delete", "wipe", "erase", "container", "defaults", "documents", "fresh", "state", "cache",
             "factory", "log out", "first launch", "onboarding again", "start over"],
            because: "no action empties the container of an app, install keeps it, and env with reset_keychain only deletes passwords and keys. "
                + "Outside GestureHub, xcrun simctl uninstall <udid> <bundle-id> removes the app with its data; then install it again",
            nearest: .call(Call("app", #"{"action":"install","token":"T","path":"/tmp/Demo.app"}"#)))
        case .clearLocation: missing(
            "app", "Clear or reset the simulated location, so that the device has none", ["gps", "remove", "stop", "position", "delete"],
            because: "app location only sets a place, and it stays. Outside GestureHub, xcrun simctl location <udid> clear removes it, "
                + "and a person can press 초기화 in the window of GestureHub",
            nearest: .call(Call("app", #"{"action":"location","token":"T","latitude":37.5665,"longitude":126.978}"#)))
        default: missing(
            "input", "Read, set, copy or paste the clipboard", ["pasteboard", "pbpaste", "pbcopy", "get", "write", "contents"],
            because: "no action reads the pasteboard of the simulator, and input type only replaces it when it pastes. Outside "
                + "GestureHub, xcrun simctl pbpaste <udid> reads it and xcrun simctl pbcopy <udid> sets it",
            nearest: .call(Call("input", #"{"action":"type","token":"T","text":"hello"}"#)))
        }
    }

    private func missing(_ tool: String, _ purpose: String, _ keywords: [String], because reason: String,
                         nearest: Nearest) -> Entry {
        Entry.unsupported(tool, rawValue, purpose, because: reason, nearest: nearest).with { $0.keywords = keywords }
    }
}
