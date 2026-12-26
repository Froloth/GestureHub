import AppKit
@testable import MacControl
import Testing

/// An update between the moment when a step is seen as done and its automatic next step.
extension AreaTests {
    private final class Shown { var title = "Ready" }

    private struct Guide {
        let owner = AgentSession()
        let tutor: TutorRuntime
        let shown = Shown()

        /// The first step is seen as done at the first look.
        init(advances: Bool) throws {
            tutor = TutorRuntime(companion: CompanionBridge()) { [shown] _, _ in
                let window = AXUIElementCreateApplication(-1), frame = CGRect(x: 0, y: 0, width: 9, height: 9)
                return (TutorWindowInfo(element: window, frame: frame, title: shown.title, minimized: false), true)
            }
            let first: [String: Any] = ["title": "A", "auto_advance": advances,
                                        "expect": ["kind": "window_title_contains", "value": "Ready"]]
            let engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil,
                                               steps: [first, ["title": "B"], ["title": "C"]])
            tutor.install(engine, session: owner, target: nil, args: [:], pins: [:])
            #expect(try call(["action": "goto", "step": 1]).str("lastEvent") == "verified")
        }

        func call(_ args: [String: Any], on list: CallerList = .new) throws -> [String: Any] {
            try tutor.tool(args, session: owner, on: list) { false }.dict("structuredContent") ?? [:]
        }

        func update(_ patch: [String: Any], step: Int? = nil, on list: CallerList = .new) throws -> [String: Any] {
            var args: [String: Any] = ["action": "update", "step_patch": patch]
            args["step"] = step
            return try call(args, on: list)
        }

        /// What comes next, a little longer than the time to the automatic step.
        func next(_ state: [String: Any]) throws -> [String: Any] {
            try call(["action": "wait", "timeout": 1.4 * MacLimits.advanceSeconds,
                      "since_revision": state.int("revision") ?? 0])
        }
    }

    @Test func anUpdateOfOtherFieldsKeepsTheNextStep() throws {
        for step in [nil, 2] {
            let guide = try Guide(advances: true)
            defer { guide.tutor.stopAll() }
            let updated = try guide.update(["detail": "It is in the first row"], step: step)
            #expect(updated.str("lastEvent") == "agent_update" && updated.int("currentStep") == 1)
            let next = try guide.next(updated)
            #expect(next.str("lastEvent") == "auto_next" && next.int("currentStep") == 2, "\(next)")
            // One step goes on by itself, not two.
            #expect(try guide.next(next).bool("timedOut") == true)
        }
        let old = try Guide(advances: true)
        defer { old.tutor.stopAll() }
        #expect(try old.next(old.update(["detail": "x"], on: .old)).bool("timedOut") == true)
    }

    @Test func autoAdvanceCanComeLate() throws {
        let guide = try Guide(advances: false)
        defer { guide.tutor.stopAll() }
        let next = try guide.next(guide.update(["auto_advance": true]))
        #expect(next.str("lastEvent") == "auto_next" && next.int("currentStep") == 2, "\(next)")
        let old = try Guide(advances: false)
        defer { old.tutor.stopAll() }
        #expect(try old.next(old.update(["auto_advance": true], on: .old)).bool("timedOut") == true)
    }

    private func first(_ state: [String: Any]) -> String? {
        (state["steps"] as? [[String: Any]])?.first?.str("status")
    }

    /// The person undid the thing before the update, or right after it. Once it is done again, the step goes on.
    @Test func whatIsUndoneDoesNotGoOn() throws {
        for isBefore in [true, false] {
            let guide = try Guide(advances: false)
            defer { guide.tutor.stopAll() }
            func undo() throws -> [String: Any] {
                guide.shown.title = "Later"
                return try guide.update(["detail": "Look again"])
            }
            if isBefore { #expect(first(try undo()) == "verified") }
            var state = try guide.update(["auto_advance": true])
            if !isBefore { state = try undo() }
            #expect(first(state) == "active", "\(state)")
            #expect(try guide.next(state).bool("timedOut") == true)
            guide.shown.title = "Ready"
            let again = try guide.update(["detail": "Now it is on"])
            #expect(again.str("lastEvent") == "verified" && again.int("currentStep") == 1)
            #expect(try guide.next(again).str("lastEvent") == "auto_next")
        }
    }

    /// The last look decides, also when no other one comes after the update.
    @Test func theLastLookDecides() throws {
        for isMet in [true, false] {
            let step: [String: Any] = ["title": "A", "expect": ["kind": "window_title_contains", "value": "Ready"]]
            var engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: [step, ["title": "B"]])
            for title in ["Ready", isMet ? "Ready" : "Later"] {
                _ = engine.evaluate(TutorObservation(windowFound: true, windowTitle: title))
                #expect(engine.currentStep.status == .verified)
            }
            try engine.update(step: nil, patch: ["auto_advance": true], keepsAdvance: true)
            #expect((engine.state.autoAdvanceRevision != nil) == isMet)
            #expect(engine.currentStep.status == (isMet ? .verified : .active))
        }
    }

    @Test func anUpdateCanStopTheNextStep() throws {
        let guide = try Guide(advances: true)
        defer { guide.tutor.stopAll() }
        #expect(try guide.next(guide.update(["auto_advance": false])).bool("timedOut") == true)
        let other = try Guide(advances: true)
        defer { other.tutor.stopAll() }
        let changed = try other.update(["expect": ["kind": "window_title_contains", "value": "Later"]])
        #expect((changed["steps"] as? [[String: Any]])?.first?["status"] as? String == "active")
        #expect(try other.next(changed).bool("timedOut") == true)
        // The same check again is met at once, so the step goes on after a new pause.
        let target = try Guide(advances: true)
        defer { target.tutor.stopAll() }
        let looked = try target.update(["target": ["window_only": true]])
        #expect(looked.str("lastEvent") == "verified" && looked.int("currentStep") == 1)
        #expect(try target.next(looked).str("lastEvent") == "auto_next")
    }
}
