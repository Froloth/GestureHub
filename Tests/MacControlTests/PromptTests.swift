import CoreServices
import Foundation
import HubCore
@testable import MacControl
import Testing

func quietRead() -> ReadEnvironment {
    var environment = ReadEnvironment()
    environment.accessibility = { false }
    environment.screen = { false }
    environment.automation = { _ in 0 }
    environment.localized = { _ in nil }
    environment.allowed = { [] }
    return environment
}

private final class FakePanels {
    let sections = CoordinationSections()
    let shown = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let waiting = DispatchSemaphore(value: 0)
    let done = DispatchGroup()
    private let lock = NSLock()
    private var saved = Set<String>()
    private(set) var count = 0

    func start() {
        DispatchQueue.global().async(group: done) { [self] in
            let call = MacCall(AgentSession())
            do {
                try approveApp(
                    "Example", bundleID: nil, session: call, sessionLabel: call.label, broker: { (nil, nil) },
                    allowed: { lock.withLock { saved } },
                    save: { lock.withLock { saved = ["example"] } },
                    focusBusy: { false }, enter: {
                        try approvalTurn(call, name: "Example", sections: sections) { position in
                            if position == 1 { self.waiting.signal() }
                        }
                    }, askLocal: { [self] _ in
                        lock.withLock { count += 1 }
                        shown.signal()
                        #expect(release.wait(timeout: .now() + 15) == .success)
                        return .always
                    }
                )
            } catch { Issue.record(error) }
        }
    }
}

struct PromptTests {
    @Test func serializeAndRecheck() throws {
        let panels = FakePanels()
        panels.start()
        try #require(panels.shown.wait(timeout: .now() + 10) == .success)
        panels.start()
        let queued = panels.waiting.wait(timeout: .now() + 10)
        panels.release.signal()
        panels.release.signal()
        #expect(queued == .success)
        try #require(panels.done.wait(timeout: .now() + 15) == .success)
        #expect(panels.count == 1)
    }

    @Test func consentCannotInterruptFocus() {
        let queue = CoordinationCoordinator()
        let holder = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
        let args: [String: Any] = ["app": "example", "wait": 0, "screenshot": true]
        let turn = MacTurn(AgentSession(), tool: "get_app_state", args: args, coordinator: queue)
        defer { turn.finish() }
        turn.environment = quietRead()
        turn.environment.accessibility = { true }
        let resolve: (String) -> String = \.self
        #expect(throws: ToolError.self) { try turn.acquire(args, resolve: resolve) }
    }

    @Test func readConsentPolicy() {
        let client = AgentSession()
        client.approvedApps = ["localized"]
        var environment = quietRead()
        environment.localized = { _ in "Localized" }
        environment.screen = { true }
        func prompt(_ name: String, _ engine: String? = nil) -> ReadPrompt {
            if let engine {
                return readCanPrompt(client, "browser", ["engine": engine, "action": "screenshot"], name,
                                     environment: environment)
            }
            return readCanPrompt(client, "get_app_state", ["app": name], name, environment: environment)
        }
        #expect(prompt("example") == .none)
        #expect(prompt("example", "extension") == .none)
        #expect(prompt("example", "devtools") == .none)
        #expect(prompt("example", "apple_events") == .system)
        environment.screen = { false }
        environment.automation = { _ in Int32(procNotFound) }
        #expect(prompt("example", "apple_events") == .app)
        environment.automation = { key in
            #expect(key == "example")
            return Int32(errAEEventWouldRequireUserConsent)
        }
        #expect(prompt("Example", "apple_events") == .system)
        environment.accessibility = { true }
        #expect(prompt("Simulator") == .none)
        #expect(prompt("com.apple.systempreferences") == .none)
    }

    @Test func consentAfterLaunch() throws {
        let queue = CoordinationCoordinator()
        let holder = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
        let reader = AgentSession()
        let args: [String: Any] = ["action": "tabs", "wait": 0]
        let turn = MacTurn(reader, tool: "browser", args: args, coordinator: queue)
        defer { turn.finish() }
        turn.environment = quietRead()
        turn.environment.automation = { _ in Int32(procNotFound) }
        let resolve: (String) -> String = { $0.lowercased() }
        try turn.acquire(args, resolve: resolve)
        turn.environment.automation = { key in
            #expect(key == "com.google.chrome")
            return Int32(errAEEventWouldRequireUserConsent)
        }
        #expect(throws: ToolError.self) { try turn.checkAutomation("com.google.Chrome") }
        queue.release(resource: .desktopFocus, sessionID: holder.sessionID)
        try turn.checkAutomation("com.google.Chrome")
        #expect(queue.hasBackgroundGrant(reader.activityID.uuidString))
    }

    @Test func observeWithoutScreenPrompt() throws {
        let queue = CoordinationCoordinator()
        let holder = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
        let reader = AgentSession()
        reader.approvedApps = ["example"]
        let args: [String: Any] = ["app": "example", "wait": 0, "screenshot": true]
        let turn = MacTurn(reader, tool: "get_app_state", args: args, coordinator: queue)
        defer { turn.finish() }
        turn.environment = quietRead()
        turn.environment.screen = { true }
        let resolve: (String) -> String = \.self
        try turn.acquire(args, resolve: resolve)
        #expect(turn.skipScreenRequest)
    }

    @Test func readWaitsOutsideSection() throws {
        let queue = CoordinationCoordinator()
        let holder = AgentSession().coordinationHolder(tool: "act")
        let reader = AgentSession()
        let resolve: (String) -> String = \.self
        let sections = CoordinationSections()
        let contender = AgentSession().coordinationHolder(tool: "get_app_state")
        for persistent in [false, true] {
            reader.approvedApps.removeAll()
            _ = queue.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
            let args: [String: Any] = ["app": "example", "wait": persistent ? 0 : 10]
            let turn = MacTurn(reader, tool: "get_app_state", args: args, coordinator: queue, sections: sections)
            turn.environment = quietRead()
            turn.queued = { position in
                guard position > 0 else { return }
                let key = CoordinationSection.app("example")
                let access = sections.enter(key, holder: contender, waitSeconds: 0) { false }
                if case .acquired = access {
                    sections.leave(key, sessionID: contender.sessionID)
                } else {
                    Issue.record("Reader waited for focus inside the app section")
                }
                queue.release(resource: .desktopFocus, sessionID: holder.sessionID)
            }
            defer { turn.finish() }
            try turn.acquire(args, resolve: resolve)
            #expect(queue.hasBackgroundGrant(reader.activityID.uuidString) == !persistent)
            try attempt(reader, queue: queue, persistent: persistent)
        }
    }

    private func attempt(_ reader: AgentSession, queue: CoordinationCoordinator, persistent: Bool) throws {
        reader.approvedApps.removeAll()
        do {
            try approve("Example", bundleID: nil, call: MacCall(reader), coordinator: queue) { _ in .accept }
            #expect(!persistent)
        } catch let error as ToolError {
            #expect(persistent)
            #expect(error.message.hasPrefix("Desktop focus is held."))
        }
    }
}

extension PromptTests {
    /// A question that cannot start while another session has the focus. The own chain is no reason to wait.
    @Test func aFocusOfAnotherSessionIsBusy() throws {
        let queue = CoordinationCoordinator()
        let holder = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
        for (list, reason) in [(CallerList.new, RecoveryReason.resourceBusy), (.old, .unknown)] {
            func check(_ error: ToolError?) {
                #expect(error?.reason == reason && error?.focusBlocksApproval == true, "\(error?.message ?? "")")
                let words = list == .old ? "End the foreground interaction" : "uses the desktop focus or waits for it"
                #expect(error?.message.contains(words) == true)
            }
            check(#expect(throws: ToolError.self) {
                let call = MacCall(AgentSession(), on: list)
                try approve("Example", bundleID: nil, call: call, coordinator: queue) { _ in .accept }
            })
            func turn(_ tool: String, _ args: [String: Any]) -> MacTurn {
                let made = MacTurn(AgentSession(), tool: tool, args: args, on: list, coordinator: queue)
                made.environment = quietRead()
                return made
            }
            let read: [String: Any] = ["app": "example", "wait": 0], tabs: [String: Any] = ["action": "tabs", "wait": 0]
            let system = turn("get_app_state", read), late = turn("browser", tabs)
            defer { [system, late].forEach { $0.finish() } }
            system.environment.accessibility = { true }
            check(#expect(throws: ToolError.self) { try system.acquire(read, resolve: \.self) })
            late.environment.automation = { _ in Int32(errAEEventWouldRequireUserConsent) }
            check(#expect(throws: ToolError.self) { try late.checkAutomation("com.google.Chrome") })
        }
    }

    /// The call is cancelled while the question waits, at any of the moments when somebody looks.
    @Test func aCancelledQuestionSaysSo() throws {
        let queue = CoordinationCoordinator()
        let holder = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
        var reasons = Set<RecoveryReason>()
        for limit in 0..<12 {
            var looks = 0
            let isCancelled = {
                looks += 1
                return looks > limit
            }
            let call = MacCall(AgentSession(), on: .new, isCancelled: isCancelled)
            let error = #expect(throws: ToolError.self) {
                try approve("Example", bundleID: nil, call: call, coordinator: queue) { _ in .accept }
            }
            #expect(error?.reason == (looks > limit ? .cancelled : .resourceBusy), "\(limit) \(looks)")
            if let error { reasons.insert(error.reason) }
        }
        #expect(reasons == [.cancelled, .resourceBusy])
    }
}
