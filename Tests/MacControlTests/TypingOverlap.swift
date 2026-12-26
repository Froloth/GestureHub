import AppKit
import HubInput
@testable import MacControl
import Testing

final class TestFocus: MacFocus {
    let owner: AgentSession
    let pid: pid_t

    init(_ owner: AgentSession, pid: pid_t) {
        self.owner = owner
        self.pid = pid
    }

    func checkHeld() {}
    func validate(point _: CGPoint?) {}

    func withPermission(for _: CGEvent, call _: MacCall, _ send: () throws -> Void) throws {
        try send()
    }
}

final class EventLog {
    private(set) var deliveries: [InputDelivery] = []
    private(set) var types: [CGEventType] = []
    private(set) var text = ""

    func record(_ event: CGEvent, _ delivery: InputDelivery) {
        deliveries.append(delivery)
        types.append(event.type)
        if event.type == .keyDown {
            var length = 0
            var chars = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &chars)
            text += String(decoding: chars.prefix(length), as: UTF16.self)
        }
    }
}

private enum TrialError: Error {
    case timeout
    case typing
}

// Force the schedule Y binds, X binds, Y types, X types. Both calls are inside typeText
// before Y posts. No sleeps, event taps, live AX queries or GUI fixtures synchronize the trial.
private final class TypingTrial {
    let front = EventLog()
    let back = EventLog()
    let started = DispatchSemaphore(value: 0)
    let ready = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    var failed = false

    func background() {
        defer { done.signal() }
        do {
            let call = MacCall(AgentSession(), recorder: back.record)
            try call.bind(.background(202))
            try typeText("y", pid: 202, call: call) {
                started.signal()
                guard ready.wait(timeout: .now() + 10) == .success else { throw TrialError.timeout }
            }
            call.closeInput()
        } catch {
            failed = true
        }
    }

    func runTrial() throws -> Bool {
        Thread.detachNewThread { self.background() }
        guard started.wait(timeout: .now() + 10) == .success else { throw TrialError.timeout }
        let client = AgentSession()
        let call = MacCall(client, recorder: front.record)
        try call.bind(.foreground(TestFocus(client, pid: 101)))
        try typeText("x", pid: 101, call: call) {
            ready.signal()
            guard done.wait(timeout: .now() + 10) == .success else { throw TrialError.timeout }
        }
        call.closeInput()
        guard !failed else { throw TrialError.typing }
        return front.text == "x" && back.text == "y"
            && front.deliveries == [.hid, .hid] && back.deliveries == [.pid(202), .pid(202)]
            && front.types == [.keyDown, .keyUp] && back.types == [.keyDown, .keyUp]
    }
}

@MainActor
@Test func overlappingTyping() async throws {
    KeyboardLayoutCache.shared.refresh()
    // Only TIS requires main. Keep all gates off main so callbacks of other connections can run.
    let failures: Int = try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread {
            continuation.resume(with: Result {
                var count = 0
                for _ in 0..<200 where try !TypingTrial().runTrial() {
                    count += 1
                }
                return count
            })
        }
    }
    #expect(failures == 0)
}
