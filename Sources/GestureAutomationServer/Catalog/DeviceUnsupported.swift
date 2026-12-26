import HubCatalog

/// The physical and simulator backends have different device families and input methods.
enum DeviceUnsupported: String, CaseIterable, Sendable {
    case television = "apple_tv", headset = "vision_pro", touch = "ipad_touch", keyboard = "ipad_watch_typing"
    case buttons = "ipad_watch_buttons", swipe = "xctest_swipe", page = "full_page"
    case delete, runtime = "delete_runtime", cookies = "change_cookies"
    case apps = "app_control", fingers = "multi_touch", unlock

    var entry: Entry {
        switch self {
        case .delete:
            missing("Delete, erase, reset or rename one chosen simulator, also one that you created",
                    ["erase", "reset", "rename", "simulator", "remove", "content", "settings", "factory", "clean", "wipe",
                     "remove from Mac", "added simulator", "library", "no longer needed"],
                    because: "No action does this. device pool down and gesturectl pool prune act on pool simulators, including "
                        + "those of other agents. Outside GestureHub, xcrun simctl delete <udid> deletes a simulator with its data. "
                        + "xcrun simctl erase <udid> empties one that is shut down. xcrun simctl rename <udid> <name> renames it. "
                        + "These commands do not check leases. Ask the person first.",
                    nearest: Call("device", #"{"action":"list"}"#), tool: "device")
        case .runtime:
            missing("Delete or uninstall a simulator runtime to free disk space", ["remove"],
                    because: "No action deletes a runtime. Outside GestureHub, xcrun simctl runtime list gives its identifier. "
                        + "xcrun simctl runtime delete <identifier> deletes it. Ask the person first.",
                    nearest: Call("library", #"{"action":"runtimes"}"#), tool: "library")
        case .cookies:
            missing("Set, change, delete or clear cookies of a web page", ["cookie", "write", "add"],
                    because: "No action changes cookies directly. JavaScript in eval can set document.cookie, "
                        + "but it cannot read or change HttpOnly cookies. Reading document.cookie with eval shows values. Ask the person first.",
                    nearest: Call("webinspector", #"{"action":"eval","app":"org.example","code":"document.cookie='theme=dark; path=/'"}"#), tool: "webinspector")
        case .apps:
            missing("Install, terminate, quit or uninstall an app, open a link or URL, read logs, record video, restart or reboot "
                    + "a real device such as an iPhone, iPad or Apple Watch", ["remove"],
                    because: "physical has no general app control. xctest_activate brings the app of xctest_start to the front "
                        + "and starts it when it is not running. For a page that webinspector list shows on USB, webinspector navigate "
                        + "opens a URL in that page and webinspector console reads its messages. Outside GestureHub, xcrun devicectl does the rest with --device <UUID>: device install app <path>, device uninstall app "
                        + "<bundle-id>, device info apps, device process launch <bundle-id> with arguments, device process openURL <url>, device process "
                        + "terminate --pid <pid> and device reboot.",
                    nearest: Call("physical", #"{"action":"xctest_activate"}"#))
        case .fingers:
            missing("Pinch, zoom, rotate, double tap or change to landscape on a real iPhone, iPad or Apple Watch", ["two fingers", "rotation"],
                    because: "On iPhone and Apple Watch physical sends one finger on a portrait screen. Two calls cannot reliably "
                        + "produce a double tap. No action turns the screen of a real device; outside GestureHub, "
                        + "xcrun devicectl device orientation set --device <UUID> landscapeLeft does it if the device supports it. On iPad there is no raw touch. "
                        + "There xctest_tap taps one element in a ready XCTest session.",
                    nearest: Call("physical", #"{"action":"tap","x":50,"y":80}"#))
        case .unlock:
            missing("Unlock a real iPhone, iPad or Apple Watch or enter its passcode", ["device"],
                    because: "GestureHub never enters a passcode. Ask the person to unlock it. A screenshot works while locked.",
                    nearest: Call("physical", #"{"action":"screenshot"}"#))
        case .television:
            missing("Automate a physical Apple TV box", ["tvOS", "real", "television", "remote", "control"],
                    because: "physical supports iPhone, iPad and Watch. Use an Apple TV simulator",
                    nearest: Call("device", #"{"action":"list","family":"tv"}"#))
        case .headset:
            missing("Control a real Apple Vision Pro headset", ["visionOS", "physical", "goggles"],
                    because: "physical supports iPhone, iPad and Watch. Use a Vision Pro simulator",
                    nearest: Call("device", #"{"action":"list","family":"vision"}"#))
        case .touch:
            missing("Tap coordinates, swipe, drag, scroll or long press on a real iPad via HID", [
                "physical", "raw", "pixels", "USB", "dragging", "finger", "point"
            ],
                    because: "raw touch supports iPhone and Watch. For an element tap on iPad use a ready XCTest session "
                        + "with the app in front. This does not enable swiping",
                    nearest: Call("physical", #"{"action":"xctest_tap","label":"Next"}"#))
        case .keyboard:
            missing("Type text directly using raw HID on a real iPad or Apple Watch", ["keyboard", "physical"],
                    because: "raw typing needs an iPhone. Use a ready XCTest session with the app in front",
                    nearest: Call("physical", #"{"action":"xctest_type","label":"Search","text":"example"}"#))
        case .buttons:
            missing("Press a hardware button such as home, volume, side or the digital crown on a physical iPad or Apple Watch over HID", ["real"],
                    because: "physical button needs an iPhone. On a real Watch physical screenshot, tap, swipe and sensor_replay work. "
                        + "After xctest_start, a ready runner also takes xctest_ping, xctest_activate and, with the app in front, "
                        + "xctest_describe, xctest_wait, xctest_tap and xctest_type. An iPad has the same without tap "
                        + "and swipe. Use a simulator for hardware button tests",
                    nearest: Call("device", #"{"action":"list"}"#))
        case .swipe:
            missing("Scroll or swipe with XCTest on a physical device", ["runner", "element", "drag"],
                    because: "the runner has no swipe command. A raw swipe is available on iPhone and Watch only",
                    nearest: Call("physical", #"{"action":"swipe","x":100,"y":200,"x2":100,"y2":80}"#))
        case .page:
            missing("Capture a full page screenshot including content below the fold in WKWebView", ["entire", "scrolling", "Safari"],
                    because: "WebInspector captures the visible viewport only",
                    nearest: Call("webinspector", #"{"action":"screenshot","app":"org.example"}"#), tool: "webinspector")
        }
    }

    private func missing(_ purpose: String, _ words: [String], because reason: String, nearest: Call, tool: String = "physical") -> Entry {
        Entry.unsupported(tool, rawValue, purpose, because: reason, nearest: .call(nearest)).with { $0.keywords = words }
    }
}
