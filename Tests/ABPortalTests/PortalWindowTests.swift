import ABCore
@testable import ABPortal
import AppKit
import Testing

/// The window that `browserctl portal` opens without the app. The panel only notes how it would come up.
@MainActor
@Suite struct PortalWindowTests {
    private final class Panel: PortalPanel {
        var steps: [String] = []
        override func makeKeyAndOrderFront(_: Any?) { steps.append("key") }
        override func orderFrontRegardless() { steps.append("front") }
        override func orderOut(_: Any?) { steps.append("out") }
    }

    private final class Screen: PortalDisplay {
        func portalDidOpen(_: PortalStatus) {}
        func portalDidReceive(_: PortalFrame) {}
        func portalDidRead(_: PortalStatus) {}
        func portalDidEnd(_: PortalEnding) {}
    }

    @Test(arguments: [true, false]) func onlyAPersonGetsTheFocus(isFromPerson: Bool) throws {
        let line = ["--session", "work", "--owner", "portal-7"]
        guard case .open(let options) = try PortalOptions.parse(line, environment: [:], pid: 1) else { return }
        let client = try PortalSession.client(environment: ["BROWSERHUB_HOME": "/tmp/portal-window-test"])
        // The session never starts, so it reaches no service.
        let session = PortalSession(options: options, client: client, display: Screen())
        let panel = Panel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let window = PortalWindowController(session: session, isFromPerson: isFromPerson, panel: panel) {
            panel.steps.append("activate")
        }
        window.present()
        window.present()
        #expect(panel.steps == (isFromPerson ? ["activate", "key"] : ["front"]))
        #expect(panel.firstResponder is PortalCanvasView)
        window.close()
    }
}
