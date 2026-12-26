import ABProtocol
import ABRemote
import Foundation
@testable import HubRemote
import Synchronization
import Testing

struct HostedHandoffTests {
    private enum Fault { case denied, lostSpend, wrongID, expired, wait(HandoffControl.Word) }

    private final class Link: HandoffLink {
        let fault: Fault?
        let words = Mutex<[HandoffControl.Word]>([])
        let waiting = AsyncStream<Void>.makeStream()
        let eof = AsyncStream<Void>.makeStream()
        let closed = Mutex(false)

        init(_ fault: Fault? = nil) { self.fault = fault }

        func close() {
            closed.withLock { $0 = true }
            eof.continuation.finish()
        }

        func exchange(_ request: Data, until _: Date) async throws -> Data {
            let object = try #require(try JSONSerialization.jsonObject(with: request) as? [String: Any])
            #expect(object["method"] as? String == "browserctl/control")
            let fields = try #require(object["params"] as? [String: Any])
            let control = try #require(HandoffControl(fields))
            words.withLock { $0.append(control.word) }
            #expect(!closed.withLock { $0 })
            if case .wait(let word) = fault, control.word == word {
                waiting.continuation.yield()
                for await _ in eof.stream {}
                // Simulate an approval already in flight when the phone disappeared.
            }
            let answer: HandoffControl.Answer
            switch control {
            case .authorize(let request):
                #expect(request.session == "work")
                if case .denied = fault { throw RemoteBridgeError.approvalDenied }
                let end: Date
                if case .expired = fault { end = Date(timeIntervalSince1970: 1) } else { end = request.expiresAt }
                answer = .authorized(leaseID: "lease", expiresAt: end)
            case .consume(let id):
                #expect(id == "lease")
                if case .lostSpend = fault { throw RemoteSudoError.timedOut }
                answer = .consumed(leaseID: id)
            }
            var id = control.word.rawValue
            if case .wrongID = fault { id = "another request" }
            return try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": answer.result])
        }
    }

    private let take = RemoteClientEnvelope(seq: 1, message: .takeControl(session: "work"))

    @Test func oneConnectionPerTakeover() async {
        let daemon = MockDaemon()
        let links = Mutex<[Link]>([])
        let context = RemoteBridgeContext(macName: "Mac", daemon: daemon, makeApproval: HostedHandoff.factory {
            let link = Link()
            links.withLock { $0.append(link) }
            return link
        })
        let controller = RemoteSessionController(device: TestPhone().device, context: context) { _ in }
        await controller.handle(take)
        await controller.handle(.init(seq: 2, message: .handBack(session: "work")))
        await controller.handle(.init(seq: 3, message: .takeControl(session: "work")))
        #expect(daemon.calls(.controlTakeover).count == 2)
        let opened = links.withLock { $0 }
        #expect(opened.count == 2)
        for link in opened {
            #expect(link.words.withLock { $0 } == [.authorize, .consume])
            #expect(link.closed.withLock { $0 })
        }
        await controller.close()
    }

    @Test func failureClosesAndNeverRetriesAnUncertainSpend() async {
        for fault in [Fault.denied, .expired, .wrongID, .lostSpend] {
            let link = Link(fault)
            let daemon = MockDaemon()
            let factory = HostedHandoff.factory { link }
            let context = RemoteBridgeContext(macName: "Mac", daemon: daemon, makeApproval: factory)
            let controller = RemoteSessionController(device: TestPhone().device, context: context) { _ in }
            await controller.handle(take)
            #expect(link.closed.withLock { $0 })
            #expect(daemon.calls(.controlTakeover).isEmpty)
            if case .lostSpend = fault {
                #expect(link.words.withLock { $0 } == [.authorize, .consume])
            } else {
                #expect(link.words.withLock { $0 } == [.authorize])
            }
        }
    }

    @Test(arguments: [HandoffControl.Word.authorize, .consume], [false, true])
    func lateAnswerAfterDisconnectOrCancellation(word: HandoffControl.Word, cancel: Bool) async {
        let link = Link(.wait(word))
        let daemon = MockDaemon()
        let context = RemoteBridgeContext(macName: "Mac", daemon: daemon, makeApproval: HostedHandoff.factory { link })
        let controller = RemoteSessionController(device: TestPhone().device, context: context) { _ in }
        let worker = Task { [take] in
            defer { link.waiting.continuation.finish() }
            await controller.handle(take)
        }
        for await _ in link.waiting.stream {
            if cancel { worker.cancel() } else { await controller.markDisconnected() }
            break
        }
        await worker.value
        #expect(link.closed.withLock { $0 })
        #expect(link.words.withLock { $0.last } == word)
        #expect(daemon.calls(.controlTakeover).isEmpty)
    }

    @Test func exactPrivateShapes() {
        let device = TestPhone().device
        let request = HandoffControl.authorize(.init(
            session: "work", deviceID: device.id, signingKey: device.signingKey,
            nonce: Data(repeating: 1, count: RemoteCrypto.nonceLength),
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000)))
        for control in [request, .consume(leaseID: "lease")] {
            #expect(HandoffControl(control.parameters) == control)
            for field in control.parameters.keys {
                var missing = control.parameters
                missing.removeValue(forKey: field)
                #expect(HandoffControl(missing) == nil)
            }
            for (field, value) in [("word", "handoff"), ("digest", "forged"), ("purpose", "other"), ("nonce", "")] {
                var changed = control.parameters
                changed[field] = value
                #expect(HandoffControl(changed) == nil)
            }
        }
    }

    @Test func expiredApprovalClosesWithoutSpend() async {
        let daemon = MockDaemon()
        let gate = MockGate(approves: true)
        let closed = Mutex(0)
        var settings = RemoteSessionSettings()
        settings.approvalTTL = -1
        let context = RemoteBridgeContext(macName: "Mac", daemon: daemon, makeApproval: {
            TakeoverApproval(gate: gate) { closed.withLock { $0 += 1 } }
        }, settings: settings)
        let controller = RemoteSessionController(device: TestPhone().device, context: context) { _ in }
        await controller.handle(.init(seq: 1, message: .takeControl(session: "work")))
        #expect(closed.withLock { $0 } == 1)
        #expect(gate.consumed.isEmpty)
        #expect(daemon.calls(.controlTakeover).isEmpty)
    }
}
