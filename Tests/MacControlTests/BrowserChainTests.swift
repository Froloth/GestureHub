import AppKit
@testable import HubApproval
import HubCore
@testable import MacControl
import Synchronization
import Testing

/// A browser call and the foreground of the Mac tools of the same connection.
extension BrowserTurnTests {
    /// A foreground act that runs, from its turn to its end.
    private struct RunningAct {
        let mac = AgentSession()
        private let turn: MacTurn

        init(begin: Bool) throws {
            // Without an app, whose release would wake the queue too.
            var args: [String: Any] = ["wait": 20, "foreground": true]
            if begin { args["chain"] = "begin" }
            turn = MacTurn(mac, tool: "act", args: args)
            try turn.acquire(args, resolve: \.self) { "auto" }
        }

        /// The focus that the act takes after its turn.
        func raise(on fake: FakeMac) throws -> DesktopFocus {
            try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
            let app = try #require(fake.app("com.example.app"))
            let session = Session(app: app, pid: app.processIdentifier)
            let held = try DesktopFocus(owner: mac, session: session, begin: true, action: nil)
            try MacDesktop.current.focus.install(held)
            return held
        }

        func finish() { turn.finish() }
    }

    private func onFakeMac(_ body: (FakeMac, CoordinationCoordinator) throws -> Void) throws {
        let fake = FakeMac { _ in }
        var desktop = fake.desktop
        desktop.watchBrowserTurn = { _ in {} }
        try MacDesktop.$current.withValue(desktop) { try body(fake, desktop.coordinator) }
    }

    /// An act without a chain ends by itself.
    @Test(arguments: [BrowserTurn.foreground, .app("test.app")])
    func theOwnActIsWaitedFor(_ turn: BrowserTurn) throws {
        try onFakeMac { _, queue in
            let act = try RunningAct(begin: false), id = act.mac.activityID.uuidString
            let error = #expect(throws: ToolError.self) { _ = try enter(turn, mac: id) }
            #expect(error?.reason == .resourceBusy && error?.message.contains("End the foreground") == false)
            let browser = try Waiting(turn, connection(), mac: id, place: 1)
            act.finish()
            try browser.grant().release()
            #expect(queue.snapshot().holders.isEmpty)
        }
    }

    /// The browser waits while the act runs, and it is told when the act leaves its chain open.
    @Test func theOwnChainIsRefused() throws {
        try onFakeMac { fake, queue in
            let act = try RunningAct(begin: true), id = act.mac.activityID.uuidString
            let held = try act.raise(on: fake)
            let browser = try Waiting(.foreground, connection(), mac: id, place: 1)
            let start = ContinuousClock.now
            act.finish()
            let refusal = #expect(throws: ToolError.self) { _ = try browser.grant() }
            #expect(refusal?.message.hasPrefix("Desktop focus is held. End the foreground interaction") == true)
            for (turn, seconds) in [(BrowserTurn.foreground, 20.0), (.app("test.app"), 20), (.foreground, 0)] {
                let error = #expect(throws: ToolError.self) { _ = try enter(turn, mac: id, seconds: seconds) }
                #expect(error?.message.hasPrefix("Desktop focus is held. End the foreground interaction") == true)
            }
            #expect(ContinuousClock.now - start < .seconds(10))
            // A read waits for nobody's chain.
            try enter(.appSection("test.app"), mac: id).release()
            #expect(queue.snapshot().holders.count == 1)
            closeDesktopFocus(held, restore: false)
            try enter(.foreground, mac: id).release()
        }
    }
}

/// The end of a call and the question for an app.
struct ApprovalOrderTests {
    private final class Asking: AppApprovalSession {
        var approvedApps: Set<String> = []
        var remoteLeases: [String: RemoteAppLease] = [:]
        let approvalCancellation = ApprovalCancellation()
        var hasAnswer = false
        /// The call ends after this many looks at an answered question. The second is the last one before a consent.
        var looksToTheEnd = Int.max
        var requestCancelled: Bool {
            let isCancelled = approvalCancellation.isCancelled
            if hasAnswer { looksToTheEnd -= 1 }
            if looksToTheEnd == 0 { approvalCancellation.cancel() }
            return isCancelled
        }
    }

    private func ask(_ session: Asking, save: () -> Void) throws {
        try approveApp("Example", bundleID: "org.example", session: session, sessionLabel: "test",
                       broker: { (nil, nil) }, allowed: { [] }, save: save, focusBusy: { false }, askLocal: { _ in
            session.hasAnswer = true
            return .always
        })
    }

    @Test("mac-R35 same") func anEndBeforeTheConsentWritesNothing() {
        let session = Asking()
        session.looksToTheEnd = 2
        var isSaved = false
        #expect(reason { try ask(session) { isSaved = true } } == .cancelled)
        #expect(session.approvedApps.isEmpty && !isSaved)
    }

    @Test func anEndWaitsForTheConsentThatIsWritten() throws {
        let session = Asking(), hasEnded = DispatchSemaphore(value: 0), start = DispatchSemaphore(value: 0)
        let isWritten = Flag()
        Thread.detachNewThread {
            start.wait()
            session.approvalCancellation.cancel()
            #expect(isWritten.isSet)
            hasEnded.signal()
        }
        try ask(session) {
            start.signal()
            #expect(hasEnded.wait(timeout: .now() + 0.3) == .timedOut, "The call ended in the middle of the consent")
            isWritten.set()
        }
        #expect(hasEnded.wait(timeout: .now() + 10) == .success)
        #expect(session.approvedApps.contains("org.example"))
    }

    /// The main thread is busy and shows the question later. By then the call that ended has told the question so.
    @Test func anEndReachesTheQuestion() throws {
        for _ in 0..<50 {
            let call = ApprovalCancellation(), asked = DispatchSemaphore(value: 0), looks = DispatchSemaphore(value: 0)
            let question = Mutex<ApprovalCancellation?>(nil), done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                let local: (ApprovalCancellation) -> AppApprovalDecision? = { cancellation in
                    question.withLock { $0 = cancellation }
                    asked.signal()
                    _ = looks.wait(timeout: .now() + 10)
                    return nil
                }
                _ = try? raceAppApproval(local: local, remote: nil, cancellation: call) { false }
                done.signal()
            }
            try #require(asked.wait(timeout: .now() + 10) == .success)
            call.cancel()
            #expect(question.withLock { $0?.isCancelled } == true)
            looks.signal()
            #expect(done.wait(timeout: .now() + 10) == .success)
        }
        let ended = ApprovalCancellation(), isAsked = Flag()
        ended.cancel()
        #expect(reason {
            let local: (ApprovalCancellation) -> AppApprovalDecision? = { _ in isAsked.set(); return .accept }
            _ = try raceAppApproval(local: local, remote: nil, cancellation: ended) { false }
        } == .cancelled)
        #expect(!isAsked.isSet)
    }

    @MainActor @Test func aPanelOfAnEndedCallIsNotShown() {
        let panels = ApprovalPanels(), ids = (0..<3).map { _ in UUID() }
        var shown: [String] = [], answers: [Int] = [], ended: Set<Int> = []
        panels.show = { shown.append($0.title) }
        panels.announce = { _ in }
        func ask(_ index: Int) {
            let isCancelled = { ended.contains(index) }
            let reply: (PanelAnswer) -> Void = { answer in
                #expect(answer == .cancelled)
                answers.append(index)
            }
            let question = ApprovalQuestion(title: "\(index)", text: "", buttons: ["No"], refusal: 0)
            panels.enqueue(id: ids[index], question: question, isCancelled: isCancelled, reply: reply)
        }
        for index in ids.indices { ask(index) }
        // The call ends while its panel waits, and nobody has told the panels yet.
        ended = [1]
        panels.cancel(ids[0])
        #expect(shown == ["0", "2"] && answers == [0, 1])
        panels.cancel(ids[2])
        ended = [0]
        ask(0)
        #expect(shown.count == 2 && answers == [0, 1, 2, 0])
    }

    /// The connection uses its flag again for the next call, while the worker still works for the old one.
    @Test func aCallThatLeftStaysCancelled() {
        let mac = AgentSession(), flag = Flag(), isCancelled = Flag()
        let goesOn = DispatchSemaphore(value: 0), looked = DispatchSemaphore(value: 0)
        let work: (MacCall) -> Void = { call in
            flag.set()
            _ = goesOn.wait(timeout: .now() + 10)
            isCancelled.set(call.requestCancelled)
            looked.signal()
        }
        #expect(reason { try mac.runOnWorker(isCancelled: { flag.isSet }, work) } == .cancelled)
        flag.set(false)
        goesOn.signal()
        #expect(looked.wait(timeout: .now() + 10) == .success)
        #expect(isCancelled.isSet)
    }
}
