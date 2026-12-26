import ABProtocol
import ABRemote
@testable import HubRemote
import Synchronization
import Testing

extension RemoteSessionTests {
    @Test func blockedStreamKeepsControlUntilNavigation() async {
        let daemon = MockDaemon()
        daemon.blockStream.withLock { $0 = true }
        let messages = Mutex<[RemoteServerMessage]>([])
        let context = RemoteBridgeContext(macName: "Mac", daemon: daemon, gate: nil)
        let controller = RemoteSessionController(device: TestPhone().device, context: context) { message in
            messages.withLock { $0.append(message) }
        }
        await controller.handle(RemoteClientEnvelope(seq: 1, message: .takeControl(session: "work")))
        let sent = messages.withLock { $0 }
        #expect(sent.contains { if case .controlState(_, "controlling", _) = $0 { true } else { false } })
        #expect(sent.contains { if case .pageState = $0 { true } else { false } })
        daemon.blockStream.withLock { $0 = false }
        await controller.handle(RemoteClientEnvelope(seq: 2, message: .openURL("https://example.com/")))
        #expect(daemon.humanActions == ["navigate"])
        #expect(daemon.calls(.controlHandback).isEmpty)
        let calls = daemon.recorded.drop { $0.method != .controlHumanInput }
        #expect(calls.contains { $0.method == .pageScreencast && $0.action == "start" })
        await controller.close()
    }

    @Test func streamDialogKeepsNavigationResult() async {
        let daemon = MockDaemon()
        daemon.blockStream.withLock { $0 = true }
        let messages = Mutex<[RemoteServerMessage]>([])
        let context = RemoteBridgeContext(macName: "Mac", daemon: daemon, gate: nil)
        let controller = RemoteSessionController(device: TestPhone().device, context: context) { message in
            messages.withLock { $0.append(message) }
        }
        await controller.handle(RemoteClientEnvelope(seq: 1, message: .takeControl(session: "work")))
        daemon.streamDialog.withLock { $0 = true }
        daemon.blockStream.withLock { $0 = false }
        await controller.handle(RemoteClientEnvelope(seq: 2, message: .openURL("https://example.com/")))
        let sent = messages.withLock { $0 }
        #expect(sent.contains { if case .inputResult(2, _) = $0 { true } else { false } })
        let calls = daemon.recorded.drop { $0.method != .controlHumanInput }
        #expect(calls.contains { $0.method == .pageScreencast && $0.action == "start" })
        #expect(daemon.calls(.controlHandback).isEmpty)
        await controller.close()
    }
}
