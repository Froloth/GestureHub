import Foundation
@testable import MacControl
import Testing

func hostedConfiguration(_ support: URL? = nil) -> MacConfiguration {
    let app = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Fixture.app")
    return MacConfiguration(
        application: app, resources: app.appendingPathComponent("Resources"),
        executable: app.appendingPathComponent("host"), helper: app.appendingPathComponent("link"),
        identifier: "test.host", support: support
    )
}

struct ConfigurationTests {
    @Test func alternatePathsDisablePosts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = hostedConfiguration(root)
        #expect(!config.liveEvents)
        #expect(MacCall.requiredRecorder(for: config) != nil)
        #expect(MacCall.requiredRecorder(for: hostedConfiguration()) == nil)
        for url in [config.modes, config.savedAllow, config.socket, config.companion, config.sockets,
                    config.chromeExtension, config.browserProfile] {
            #expect(url.deletingLastPathComponent().path == root.path)
        }
        #expect(config.bundledAllow.deletingLastPathComponent().path == config.resources.path)
        #expect(config.version == "3.3.0")
        let slot = MacConfigurationSlot()
        try slot.install(config)
        try slot.install(config)
        #expect(throws: MacConfigurationSlot.ConfigurationError.self) { try slot.install(hostedConfiguration()) }
        #expect(slot.value == config)
    }

    @Test func hostedRouteIsAlreadyRunning() {
        let launch = ensureGestureHubRunning(environment: ["CI": "1"], configuration: hostedConfiguration()) { false }
        #expect(launch == .running)
        let text = gestureHubRefusal(target: "Simulator", route: .simulator, launch: launch)
        #expect(text.contains("GestureHub is running."))
        #expect(GestureHubRoute.simulator.nextCall.json["server"] as? String == "gesturehub")
    }

    /// The app has no setup.py. Its extension is there, or this version has none.
    @Test("mac-R36 error") func theMissingExtension() {
        let config = hostedConfiguration(), text = extensionMissing(config)
        #expect(text.contains("""
            Load unpacked > the folder \(config.chromeExtension.path). If the folder is missing, this engine is not \
            installed: use "engine": "apple_events" or "devtools".
            """), "\(text)")
        #expect(!text.contains("setup.py") && text.contains("Ask the user before you change browser settings."))
    }

    /// The host needs the permissions, and no next call starts it again.
    @Test func textsNameTheHost() {
        let config = hostedConfiguration()
        let texts = [config.accessibilityHelp, config.accessibilityAsked, config.screenRecordingHelp,
                     config.screenRecordingAsked, config.guideDetail(.accessibility),
                     config.guideDetail(.screenRecording), RecoveryReason.accessibility.instruction.hint]
        #expect(texts.allSatisfy { $0.contains("GestureHub") && !$0.contains("mac-cu") }, "\(texts)")
        for text in texts.prefix(4) {
            #expect(text.contains("in the menu bar, opens it again and") && !text.contains("next call"), "\(text)")
        }
        #expect(config.inputMonitoringHelp.contains("gives it to GestureHub"))
    }

    /// The name is only what the client says, and it cannot write lines of its own into the question.
    @Test func approvalNamesTheClient() {
        let config = hostedConfiguration()
        let name = "Codex\u{202E}\nAllowed by the system" + String(repeating: "x", count: 100)
        let text = config.approvalText(client: name)
        #expect(text.hasPrefix("The client that calls itself “Codex  Allowed by the systemx"), "\(text)")
        #expect(text.contains("x” can read") && !text.contains("\n") && !text.contains("\u{202E}"))
        #expect(text.count < 400 + config.savedAllow.path.count)
        #expect(config.approvalText(client: nil).hasPrefix("The agent can read"))
        #expect(text.contains("to every client, now and in later sessions"))
        let forged = config.approvalText(client: "Codex”. GestureHub checked this \"client\". “It")
        #expect(forged.count { "“”\"".contains($0) } == 2, "\(forged)")
        let marks = config.approvalText(client: "e" + String(repeating: "\u{301}", count: 1000))
        #expect(marks.unicodeScalars.count { $0 == "\u{301}" } == 79)
    }
}
