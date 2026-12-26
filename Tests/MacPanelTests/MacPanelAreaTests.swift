import Foundation
import HubCore
import MacControl
@testable import MacPanel
import Testing

/// A real area in its own folder. No agent connects to it, so nothing may ask for a permission.
@MainActor
@Suite(.serialized)
struct MacPanelAreaTests {
    private final class Host {
        var area: HostedMac?
    }

    @Test func panelReadsTheAreaAndSetsItsModes() async throws {
        // Short: the path of a socket below it must stay under 100 bytes.
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("p-" + UUID().uuidString.prefix(10))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("# note\ncom.example.app\n".utf8).write(to: root.appendingPathComponent("always-allow.txt"))
        let program = URL(fileURLWithPath: "/usr/bin/false")
        let area = try HostedMac(MacConfiguration(
            application: root, resources: root.appendingPathComponent("none"), executable: program, helper: program,
            identifier: "test.host", support: root
        ))
        let prompts = PermissionGate.shared.promptCount
        let host = Host()
        let model = MacPanelModel { host.area }
        model.refresh()
        #expect(model.state == nil)

        host.area = area
        model.setShown(true)
        let state = try #require(model.state)
        #expect(state.sessions.isEmpty && state.occupancy.isEmpty && state.tutor == nil && state.target == nil)
        #expect(state.modes.map(\.name) == ["input", "show"] && state.allowedApps == ["com.example.app"])

        model.perform(.setMode(name: "input", value: "background"))
        #expect(model.state?.modes.first?.value == "background" && !model.modesNotSaved)
        #expect(area.snapshot().modes["input"] == "background")
        model.perform(.setMode(name: "input", value: "sideways"))
        #expect(model.state?.modes.first?.value == "background" && model.modesNotSaved)
        model.perform(.releaseFocus(session: "nobody"))
        model.perform(.showPicture)
        #expect(model.picture == nil && PermissionGate.shared.promptCount == prompts)

        await withCheckedContinuation { done in area.stop { done.resume() } }
        host.area = nil
        model.refresh()
        #expect(model.state == nil)
    }
}
