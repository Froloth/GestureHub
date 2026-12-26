#if canImport(HubCore)
import HubCore
#endif
#if canImport(HubInput)
import HubInput
#endif
import AppKit
import ApplicationServices

/// What became of the request to open an app. `unanswered`: macOS said nothing in time, and the app can still open.
enum AppLaunch { case opened(NSRunningApplication), failed, unanswered }

/// What a call reads from this Mac and does to it outside the process, in one place that a test can replace.
///
/// The app never sets `current`. It is ambient and no property of `MacCall`, because most reads of a tree know no call.
/// It holds for the thread of the call: a timer or a queue takes the value along (`FocusChecks`, `TutorRuntime`).
/// `MacCall` posts the events, and `BrowserHost` has the connections to the browsers.
struct MacDesktop: @unchecked Sendable {
    @TaskLocal static var current = MacDesktop()

    // Who holds what. A second value has its own, so its calls never wait for those of the process.
    let coordinator = CoordinationCoordinator()
    let sections = CoordinationSections()
    let focus = FocusSlot<DesktopFocus>()

    // Accessibility. Each call goes through `besideOwner`.
    var copy: (AXUIElement, CFString) -> CFTypeRef? = { node, name in
        besideOwner(of: node) {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(node, name, &value) == .success ? value : nil
        }
    }
    var set: (AXUIElement, String, CFTypeRef) -> AXError = { node, name, value in
        besideOwner(of: node) { AXUIElementSetAttributeValue(node, name as CFString, value) }
    }
    var perform: (AXUIElement, String) -> AXError = { node, action in
        besideOwner(of: node) { AXUIElementPerformAction(node, action as CFString) }
    }
    var isSettable: (AXUIElement, String) -> Bool = { node, name in
        besideOwner(of: node) {
            var answer = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(node, name as CFString, &answer) == .success && answer.boolValue
        }
    }
    var actions: (AXUIElement) -> [String] = { node in
        besideOwner(of: node) {
            var names: CFArray?
            AXUIElementCopyActionNames(node, &names)
            return names as? [String] ?? []
        }
    }
    var hit: (AXUIElement, CGPoint) -> AXUIElement? = { root, point in
        besideOwner(of: root, at: point) {
            var found: AXUIElement?
            let answer = AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &found)
            return answer == .success ? found : nil
        }
    }

    // Apps
    var running: () -> [NSRunningApplication] = { onMain { NSWorkspace.shared.runningApplications } }
    var app: (pid_t) -> NSRunningApplication? = { NSRunningApplication(processIdentifier: $0) }
    var installed: (String) -> URL? = findApplication
    /// Opens an app and waits for it. With `true` it comes to the front.
    var launch: (URL, Bool) -> AppLaunch = { url, activates in
        let options = NSWorkspace.OpenConfiguration()
        options.activates = activates
        var launched: NSRunningApplication?
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: options) { app, _ in launched = app; done.signal() }
        // Only after the signal: until then the other thread can write.
        guard done.wait(timeout: .now() + MacDesktop.launchSeconds) == .success else { return .unanswered }
        return launched.map(AppLaunch.opened) ?? .failed
    }
    private static let launchSeconds = 15.0
    /// `sent` is told when macOS was asked and did not refuse.
    func open(_ url: URL, activates: Bool, sent: () -> Void) throws -> NSRunningApplication {
        switch launch(url, activates) {
        case .opened(let app):
            sent()
            return app
        case .unanswered:
            sent()
            throw ToolError("\(url.lastPathComponent) did not open within \(Int(Self.launchSeconds)) s. It can still open.")
        case .failed: throw ToolError("Could not open \(url.lastPathComponent).")
        }
    }
    var front: () -> pid_t? = findFrontApp
    var activate: (NSRunningApplication) -> Void = { $0.activate() }
    /// Reports each app that comes to the front, and whether the person did it. Returns how that ends.
    var watchFront: (@escaping (pid_t, Bool) -> Void) -> () -> Void = FrontWatch.begin
    /// The window of a walkthrough: nil for the real way, which stays in `TutorRuntime.swift` under its own check.
    var showToPerson: ((NSRunningApplication, AXUIElement?) -> Void)?
    /// False: a walkthrough opens no pane and polls nothing.
    var showsWalkthrough = true

    /// The key of a character on the current keyboard, and with cmd.
    var key: (Character, Bool) -> ResolvedKey? = { resolveLayoutKey(for: $0, withCommand: $1) }

    // Pointer, takeover by the person, picture, overlays
    var pointer: () -> CGPoint? = { CGEvent(source: nil)?.location }
    var warp: (CGPoint) -> Void = { CGWarpMouseCursorPosition($0) }
    /// Watches for the person taking over, and says whether the event tap works. Nil for the real way.
    var watch: ((DesktopFocus) -> Bool)?
    /// The same for the foreground turn of a browser. It takes what to do with the reason, and returns how the watch ends.
    /// It returns nil when the event tap does not work.
    var watchBrowserTurn: ((@escaping (String) -> Void) -> (() -> Void)?)?
    var picture: (Session, AXUIElement, [GuideBox]?) -> (jpeg: String, verified: Bool)? = takePicture
    /// Asks for the permission Screen Recording after a picture was not there.
    var askForScreen: (MacCall) -> ScreenAnswer = { askForScreenRecording($0) }
    var overlay: (String, pid_t, [String: Any]) -> Void = writeOverlay
    /// Nil: the file with the choice of the user.
    var modes: [String: String]?

    // Time
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var rest: (useconds_t) -> Void = { usleep($0) }
    /// A walkthrough waits for its person until a date.
    var date: () -> Date = { Date() }
    var waitForPerson: (NSCondition, Date) -> Void = { $0.wait(until: $1) }
    static func rest(_ microseconds: useconds_t) { current.rest(microseconds) }
}

/// Runs an accessibility call where its element lives. For an element of this process macOS runs AppKit right here, on
/// the thread of the call, and AppKit ends the process when that is not the main thread. For any other element the call
/// is a message, and the main thread must not wait for another app.
///
/// The element for the whole system has no process. Asked for a point, it runs the hit test of AppKit here too when a
/// window of ours is the front one there.
func besideOwner<T>(of node: AXUIElement, at point: CGPoint? = nil, _ call: () -> T) -> T {
    guard !Thread.isMainThread else { return call() }
    var pid: pid_t = 0
    if AXUIElementGetPid(node, &pid) == .success { return pid == getpid() ? onMain(call) : call() }
    guard let point else { return call() }
    let own: T? = onMain { isOwnWindowInFront(at: point) ? call() : nil }
    return own ?? call()
}

/// Whether a click at this point, from the top left, goes to a window of this process. On the main thread.
private func isOwnWindowInFront(at point: CGPoint) -> Bool {
    guard let app = NSApp, let number = windowOfClick(at: point) else { return false }
    return app.window(withWindowNumber: number) != nil
}

/// The window of any app that a click at this point, from the top left, goes to. A window that ignores the mouse, such
/// as the frame around the used app, can be drawn above it. On the main thread.
func windowOfClick(at point: CGPoint) -> Int? {
    guard let screen = NSScreen.screens.first else { return nil }
    let place = NSPoint(x: point.x, y: screen.frame.maxY - point.y)
    let number = NSWindow.windowNumber(at: place, belowWindowWithWindowNumber: 0)
    return number > 0 ? number : nil
}

/// The holders of the process, or those of the value that a test put in its place.
var coordination: CoordinationCoordinator { MacDesktop.current.coordinator }
var macSections: CoordinationSections { MacDesktop.current.sections }
