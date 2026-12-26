import AppKit
import ApplicationServices
@testable import BrowserKit
import Synchronization
import Testing

private func isScreenLocked() -> Bool {
    (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
}

/// A panel of the app over the browser: six points for a moment, and it never takes the keyboard.
@Suite(.enabled(if: AXIsProcessTrusted() && !isScreenLocked()), .timeLimit(.minutes(1)))
struct OwnWindowHitTests {
    private final class Probe: NSView {
        static let asked = Mutex(0)
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityHitTest(_: NSPoint) -> Any? { Self.asked.withLock { $0 += 1 }; return self }
    }

    @Test @MainActor func anOwnWindowIsNamedWithoutAccessibility() async throws {
        // Accessibility answers only for an app that has launched.
        NSApplication.shared.finishLaunching()
        let screen = try #require(NSScreen.screens.first).frame
        let place = CGRect(x: screen.maxX - 6, y: screen.midY + 20, width: 6, height: 6)
        let panel = NSPanel(contentRect: place, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.contentView = Probe(frame: NSRect(origin: .zero, size: place.size))
        panel.orderFrontRegardless()
        defer { panel.close() }
        let point = CGPoint(x: place.midX, y: screen.maxY - place.midY)
        let owner = await withCheckedContinuation { (done: CheckedContinuation<pid_t?, Never>) in
            Thread.detachNewThread { usleep(200_000); done.resume(returning: MacDesktop().hit(at: point)?.pid) }
        }
        #expect(owner == getpid())
        #expect(Probe.asked.withLock { $0 } == 0)
    }
}
