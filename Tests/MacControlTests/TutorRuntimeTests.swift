import AppKit
@testable import MacControl
import Testing

private func walkthrough() throws -> TutorEngine {
    try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: [["title": "A"], ["title": "B"]])
}

private func invokeTutor(_ tutor: TutorRuntime, _ session: AgentSession, _ action: String) throws -> [String: Any] {
    let args: [String: Any] = ["action": action, "step": 1, "title": "test"]
    return try tutor.tool(args, session: session) { false }.dict("structuredContent") ?? [:]
}

// These tests install a walkthrough on the same coordinator as restartArea.
extension AreaTests {
    @Test("mac-H17 error") func liveOwnerOnly() throws {
        let owner = AgentSession(), other = AgentSession()
        let tutor = owner.services.tutor
        defer { tutor.stopAll() }
        let engine = try walkthrough()
        tutor.install(engine, session: owner, target: nil, args: ["persist": true], pins: [:])
        for action in ["next", "prev", "goto", "update", "stop", "focus"] {
            do {
                _ = try invokeTutor(tutor, other, action)
                Issue.record("Another session changed the walkthrough")
            } catch let error as ToolError {
                #expect(error.message.hasPrefix("Another agent session"))
            }
        }
        let status = try invokeTutor(tutor, other, "status")
        #expect(status.int("revision") == engine.state.revision && status.bool("ownedBySession") == false)
        let answer = try tutor.tool(["action": "wait", "since_revision": 99], session: other) { true }
        #expect(answer.dict("structuredContent")?.bool("ownedBySession") == false)
        tutor.paneAction(.next)
        let current = try invokeTutor(tutor, owner, "status")
        #expect(current.int("currentStep") == 2 && current.bool("ownedBySession") == true)
        owner.disconnect()
        _ = try invokeTutor(tutor, other, "prev")
        let stopped = try invokeTutor(tutor, other, "stop")
        #expect(stopped.str("status") == "cancelled")
        tutor.install(try walkthrough(), session: nil, target: nil, args: [:], pins: [:])
        _ = try invokeTutor(tutor, other, "next")
        tutor.stop(event: "user_close")
        #expect(try invokeTutor(tutor, other, "status").str("lastEvent") == "user_close")
    }

    @Test("mac-R24 result") func waitKeepsWalkthrough() throws {
        let owner = AgentSession(), tutor = owner.services.tutor
        defer { tutor.stopAll() }
        let first = try walkthrough()
        tutor.install(first, session: owner, target: nil, args: [:], pins: [:])
        let ready = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { done.signal() }
            do {
                let answer = try tutor.tool(["action": "wait", "timeout": 3], session: owner) {
                    ready.signal()
                    return false
                }
                let state = try #require(answer.dict("structuredContent"))
                #expect(state.str("sessionId") == first.state.id)
                #expect(state.str("status") == "cancelled" && state.str("lastEvent") == "replaced")
                #expect(state.bool("timedOut") == false && state.bool("ownedBySession") == true)
            } catch { Issue.record(error) }
        }
        try #require(ready.wait(timeout: .now() + 10) == .success)
        tutor.install(try walkthrough(), session: owner, target: nil, args: [:], pins: [:])
        try #require(done.wait(timeout: .now() + 10) == .success)
    }

    @Test("mac-R20 result") func freshTutorReplies() throws {
        let owner = AgentSession()
        var index = 0
        let tutor = TutorRuntime(companion: CompanionBridge()) { _, _ in
            index += 1
            let frame = CGRect(x: index, y: 0, width: 1, height: 1)
            let window = AXUIElementCreateApplication(-1)
            return (TutorWindowInfo(element: window, frame: frame, title: nil, minimized: false), false)
        }
        defer { tutor.stopAll() }
        tutor.install(try walkthrough(), session: owner, target: nil, args: [:], pins: [:])
        for (offset, action) in ["next", "prev", "goto", "update"].enumerated() {
            let state = try invokeTutor(tutor, owner, action)
            #expect(state.dict("targetFrame")?.int("x") == offset + 1)
            #expect(state.bool("appFrontmost") == false && state.str("resolution") == "window_only")
        }
        let answer = try tutor.tool(["action": "wait", "since_revision": 0], session: owner) { true }
        #expect(answer.dict("structuredContent")?.dict("targetFrame")?.int("x") == 5)
    }
}

extension AreaTests {
    @Test func retryTutorLook() throws {
        let owner = AgentSession()
        weak var installed: TutorRuntime?
        var first = true
        let tutor = TutorRuntime(companion: CompanionBridge()) { _, _ in
            let frame = CGRect(x: first ? 1 : 2, y: 0, width: 1, height: 1)
            if first {
                first = false
                installed?.paneAction(.next)
            }
            let window = AXUIElementCreateApplication(-1)
            return (TutorWindowInfo(element: window, frame: frame, title: nil, minimized: false), true)
        }
        installed = tutor
        defer { tutor.stopAll() }
        tutor.install(try walkthrough(), session: owner, target: nil, args: [:], pins: [:])
        let result = try invokeTutor(tutor, owner, "goto")
        #expect(result.int("currentStep") == 2)
        #expect(result.dict("targetFrame")?.int("x") == 2)
    }

    @Test func retryMissingAfterStep() {
        var search = TutorSearchBackoff()
        func skip(_ step: String, immediate: Bool = false) -> Bool {
            search.begin(step: step, immediate: immediate)
            return search.skip("target:" + step)
        }
        #expect(!skip("a"))
        search.missed("target:a")
        #expect(skip("a"))
        #expect(!skip("b"))
        #expect(!skip("a"))
        search.missed("target:a")
        #expect(!skip("a", immediate: true))
    }
}
