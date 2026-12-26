import AppKit
import ApplicationServices
@testable import MacControl
import Synchronization
import Testing

private func isScreenLocked() -> Bool {
    (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
}

private final class Box<Value: ~Copyable & Sendable>: Sendable {
    let value: Value
    init(_ value: consuming Value) { self.value = value }
}

/// A session reads GestureHub itself. macOS then runs AppKit in this process, on the thread of the call.
/// No panel takes the keyboard. Those of the calls are far outside of every display. The window server finds only a
/// window on a display, so the hit test shows six points of one for a moment.
@Suite(.serialized, .enabled(if: AXIsProcessTrusted() && !isScreenLocked()), .timeLimit(.minutes(1)))
struct OwnElementTests {
    /// Notes what AppKit asks, and whether it asks on the main thread.
    private final class Probe: NSView {
        static let asked = Mutex<[String: Set<Bool>]>([:])
        private func note(_ name: String) {
            Self.asked.withLock { _ = $0[name, default: []].insert(Thread.isMainThread) }
        }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { note("copy"); return .textField }
        override func accessibilityValue() -> Any? { "old" }
        override func setAccessibilityValue(_: Any?) { note("set") }
        override func accessibilityPerformPress() -> Bool { note("perform"); return true }
        override func accessibilityHitTest(_: NSPoint) -> Any? { note("hit"); return self }
        override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
            switch selector {
            case #selector(setAccessibilityValue(_:)): note("isSettable")
            case #selector(accessibilityPerformPress): note("actions")
            default: break
            }
            return true
        }
    }

    @MainActor private static func panel(
        _ content: NSView, at place: CGRect = CGRect(x: -20000, y: -20000, width: 40, height: 40)
    ) -> NSPanel {
        // Accessibility answers only for an app that has launched.
        NSApplication.shared.finishLaunching()
        let panel = NSPanel(contentRect: place, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        // Above a notification or another window that lies at the edge of the display.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        panel.contentView = content
        panel.orderFrontRegardless()
        return panel
    }

    /// As the queue of a session does.
    private func away<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in
            Thread.detachNewThread { done.resume(returning: work()) }
        }
    }

    /// AppKit stops the run loop after an action on an own element. That of the tests must go on, so this one takes it.
    @MainActor private func awayInALoop<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        let shared = Box(Mutex(false))
        RunLoop.main.perform { while !shared.value.withLock({ $0 }) { CFRunLoopRunInMode(.defaultMode, 0.05, false) } }
        return await away {
            defer { usleep(100_000); shared.value.withLock { $0 = true } }
            return work()
        }
    }

    private static func find(_ role: String, in node: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if axRole(node) == role { return node }
        return depth > 6 ? nil : children(node).lazy.compactMap { find(role, in: $0, depth: depth + 1) }.first
    }

    @Test @MainActor func eachCallOnAnOwnElementRunsOnTheMainThread() async {
        let panel = Self.panel(Probe(frame: NSRect(x: 0, y: 0, width: 40, height: 40)))
        defer { panel.close() }
        let failed = await awayInALoop { () -> [String] in
            let desktop = MacDesktop()
            let root = AXUIElementCreateApplication(getpid())
            guard let node = Self.find("AXTextField", in: root) else { return ["no element"] }
            Probe.asked.withLock { $0 = [:] }
            var failed: [String] = []
            if desktop.copy(node, kAXRoleAttribute as CFString) as? String != "AXTextField" { failed.append("copy") }
            if desktop.set(node, kAXValueAttribute, "new" as CFString) != .success { failed.append("set") }
            if !desktop.isSettable(node, kAXValueAttribute) { failed.append("isSettable") }
            if !desktop.actions(node).contains(kAXPressAction) { failed.append("actions") }
            if desktop.perform(node, kAXPressAction) != .success { failed.append("perform") }
            return failed
        }
        #expect(failed.isEmpty, "\(failed)")
        let asked = Probe.asked.withLock { $0 }
        for name in ["copy", "set", "perform", "isSettable", "actions"] { #expect(asked[name] == [true], "\(name)") }
    }

    /// The root of this app, and the element for the whole system: its hit test runs in this process too.
    @Test(arguments: [false, true]) @MainActor
    func aHitOnAnOwnWindowRunsOnTheMainThread(_ isSystemWide: Bool) async throws {
        let screen = try #require(NSScreen.screens.first).frame
        let place = CGRect(x: screen.maxX - 6, y: screen.midY, width: 6, height: 6)
        let panel = Self.panel(Probe(frame: NSRect(origin: .zero, size: place.size)), at: place)
        defer { panel.close() }
        let point = CGPoint(x: place.midX, y: screen.maxY - place.midY)
        Probe.asked.withLock { $0 = [:] }
        let owner = await away { () -> pid_t in
            let root = isSystemWide ? AXUIElementCreateSystemWide() : AXUIElementCreateApplication(getpid())
            var pid: pid_t = 0
            // The window server gets the panel from the main thread, which the other suites keep busy. Until then the
            // app behind it answers, or nobody.
            for _ in 0..<200 where pid != getpid() {
                if let found = MacDesktop().hit(root, point) { AXUIElementGetPid(found, &pid) }
                if pid != getpid() { usleep(50_000) }
            }
            return pid
        }
        #expect(owner == getpid())
        #expect(Probe.asked.withLock { $0["hit"] } == [true])
    }

    /// The frame around the used app is drawn above the window of that app and ignores the mouse.
    @Test @MainActor func aClickGoesThroughTheFrame() async throws {
        let screen = try #require(NSScreen.screens.first).frame
        let place = CGRect(x: screen.maxX - 6, y: screen.midY + 20, width: 6, height: 6)
        let window = Self.panel(NSView(frame: NSRect(origin: .zero, size: place.size)), at: place)
        defer { window.close() }
        let frame = Self.panel(NSView(frame: NSRect(origin: .zero, size: place.size)), at: place)
        defer { frame.close() }
        frame.ignoresMouseEvents = true
        frame.order(.above, relativeTo: window.windowNumber)
        let point = CGPoint(x: place.midX, y: screen.maxY - place.midY)
        for _ in 0..<200 where windowOfClick(at: point) != window.windowNumber {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(windowOfClick(at: point) == window.windowNumber)
        #expect(ClickOwner.at(point) == .app(getpid()))
    }

    /// The crash of the app: an image view prepares its picture and must be asked on the main thread. Without the hop
    /// this test ends the test process.
    @Test @MainActor func aPanelWithAPictureIsRead() async {
        let picture = NSImageView(image: NSWorkspace.shared.icon(forFile: "/System/Applications/Calculator.app"))
        let panel = Self.panel(picture)
        defer { panel.close() }
        let bounds = await away { () -> CGRect? in
            Self.find(kAXImageRole, in: AXUIElementCreateApplication(getpid())).flatMap(frame)
        }
        #expect(bounds?.isEmpty == false)
    }

    /// The main thread never waits for another app.
    @Test func anotherProcessIsAskedOnTheThreadOfTheCall() async {
        let nowhere = CGPoint(x: -30000, y: -30000)
        let threads = await away {
            [getpid(), getppid()].map { pid in
                besideOwner(of: AXUIElementCreateApplication(pid)) { Thread.isMainThread }
            } + [
                besideOwner(of: AXUIElementCreateSystemWide()) { Thread.isMainThread },
                besideOwner(of: AXUIElementCreateSystemWide(), at: nowhere) { Thread.isMainThread }
            ]
        }
        #expect(threads == [true, false, false, false])
    }
}
