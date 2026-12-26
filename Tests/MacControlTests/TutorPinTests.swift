import AppKit
@testable import MacControl
import Testing

struct TutorPinTests {
    @Test func preservePins() throws {
        let first = AgentSession()
        let second = AgentSession()
        let original = first.desktop.session(.current, pid: -8304)
        let editor = second.desktop.session(.current, pid: -8304)
        for number in 0...2 {
            original.elementByID[number] = AXUIElementCreateApplication(-100 - Int32(number))
            editor.elementByID[number] = AXUIElementCreateApplication(-200 - Int32(number))
        }
        let steps: [[String: Any]] = [
            ["id": "a", "title": "Start", "target": ["element": 0],
             "expect": ["kind": "element_appears", "target": ["element": 1]]],
            ["id": "b", "title": "Continue", "target": ["element": 2]]
        ]
        let engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: steps)
        let initial = try TutorRuntime.pins(for: engine, numbered: original)
        #expect(initial.count == 3)
        var edited = engine
        try edited.update(step: 1, patch: ["detail": "A text edit by the other connection"])
        let pins = try TutorRuntime.pins(for: edited, previous: engine, keeping: initial, numbered: editor)
        #expect(pins == initial)
        var changed = edited
        try changed.update(step: 1, patch: ["target": ["element": 2], "expect": NSNull()])
        let updated = try TutorRuntime.pins(for: changed, previous: edited, keeping: pins, numbered: editor)
        #expect(updated["target:a"] == editor.elementByID[2])
        #expect(updated["expect:a"] == nil)
        #expect(updated["target:b"] == initial["target:b"])
    }
}

extension TutorPinTests {
    @Test func distinctPins() throws {
        let app = AgentSession().desktop.session(.current, pid: -8304)
        app.elementByID[1] = AXUIElementCreateApplication(-1)
        app.elementByID[2] = AXUIElementCreateApplication(-2)
        let steps: [[String: Any]] = [
            ["id": "a", "title": "A", "expect": ["kind": "element_appears", "target": ["element": 1]]],
            ["id": "a#expect", "title": "B", "target": ["element": 2]]
        ]
        let engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: steps)
        let pins = try TutorRuntime.pins(for: engine, numbered: app)
        #expect(pins["expect:a"] == app.elementByID[1])
        #expect(pins["target:a#expect"] == app.elementByID[2])
    }

    @Test("mac-R19 error") func requireSelector() throws {
        #expect(throws: TutorInputError.self) { try TutorTargetSpec(json: ["title": " "]) }
        #expect(throws: TutorInputError.self) { try TutorTargetSpec(json: [:]) }
        #expect(try TutorTargetSpec(json: ["window_only": true]).highlightsWindow)
        let steps: [[String: Any]] = [["title": "A", "target": ["element": 42, "role": "AXButton"]]]
        let engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: steps)
        #expect(throws: ToolError.self) { try TutorRuntime.pins(for: engine, numbered: nil) }
    }

    @Test("mac-R18 result") func drawingAndPresence() {
        let first = AXUIElementCreateApplication(-1), other = AXUIElementCreateApplication(-2)
        #expect(tutorBelongs(first, to: first, parent: { _ in nil }, windowOf: { _ in first }))
        #expect(!tutorBelongs(first, to: other, parent: { _ in nil }, windowOf: { _ in first }))
        #expect(tutorBelongs(first, to: other, parent: { _ in nil }, windowOf: { _ in nil }))
        let rect = TutorTargetMatch(element: nil, frame: .zero)
        #expect(!tutorProbeExpectation(window: nil, match: rect).targetFound)
        let spec = TutorTargetSpec(title: "A")
        var presence = TutorPresence()
        func present(_ step: String, _ element: AXUIElement?, _ frame: CGRect?) -> Bool {
            presence.stillPresent(step: step, spec: spec, found: element) { _ in frame }
        }
        #expect(present("a", first, nil))
        #expect(present("a", nil, CGRect(x: 0, y: 0, width: 10, height: 10)))
        #expect(!present("a", nil, nil))
        #expect(present("a", first, .zero))
        #expect(!present("b", nil, .zero))
    }
}

extension TutorPinTests {
    @Test("mac-R21 result") func compareWholeValues() {
        let prefix = String(repeating: "a", count: 512)
        let text = prefix + String(repeating: "b", count: 88)
        #expect(tutorAttributeText(" " + text) == text)
        let raw = sanitizeTutorObservation(role: nil, subrole: nil, inCredentialSheet: false, rawValue: text)
        let observation = TutorObservation(targetFound: true, value: raw.value, fingerprint: raw.value ?? "")
        let equals = TutorExpectation(kind: .valueEquals(prefix))
        #expect(evaluateExpectation(equals, baseline: nil, current: observation) == .unsatisfied)
        let complete = TutorExpectation(kind: .valueEquals(text))
        #expect(evaluateExpectation(complete, baseline: nil, current: observation) == .satisfied)
        let changed = TutorExpectation(kind: .anyChange)
        let old = TutorObservation(targetFound: true, fingerprint: prefix)
        #expect(evaluateExpectation(changed, baseline: old, current: observation) == .satisfied)
    }

    @Test func missingAtBaseline() throws {
        var engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: [
            ["title": "A", "expect": ["kind": "element_disappears"]]
        ])
        let verified = engine.evaluate(TutorObservation())
        #expect(!verified)
    }

    @Test("mac-R22 result") func oneRefusal() throws {
        for kind in ["checked", "value_equals"] {
            let expectation: [String: Any] = ["kind": kind, "value": kind == "checked" ? true as Any : "secret"]
            var engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: [
                ["title": "A", "expect": expectation], ["title": "B"]
            ])
            let before = engine.state.revision
            for _ in 0..<2 {
                let verified = engine.evaluate(TutorObservation(targetFound: true, redacted: true))
                #expect(!verified && engine.currentStep.status == .active)
                #expect(engine.state.revision == before + 1 && engine.state.lastEvent == "expect_refused")
                #expect(engine.state.baseline == nil)
                #expect(engine.snapshot().str("expectRefusal")?.contains(kind) == true)
                #expect(!json(engine.snapshot()).contains("secret"))
            }
            try engine.advance(by: .agent)
            #expect(engine.snapshot()["expectRefusal"] == nil)
        }
    }
}

extension TutorPinTests {
    @Test func sheetAncestry() {
        let control = AXUIElementCreateApplication(-1)
        let window = AXUIElementCreateApplication(-2)
        let sheet = AXUIElementCreateApplication(-3)
        func belongs(_ parent: AXUIElement) -> Bool {
            tutorBelongs(control, to: sheet, parent: { $0 == control ? parent : nil }, windowOf: { _ in window })
        }
        #expect(belongs(sheet))
        #expect(!belongs(window))
    }

    @Test func emptyFrameIsGone() {
        let control = AXUIElementCreateApplication(-1)
        let spec = TutorTargetSpec(title: "A")
        var presence = TutorPresence()
        _ = presence.stillPresent(step: "a", spec: spec, found: control)
        let present = presence.stillPresent(step: "a", spec: spec, found: nil) { _ in .zero }
        #expect(!present)
    }
}

extension TutorPinTests {
    @Test func resolveNamedNumbers() throws {
        let session = AgentSession().desktop.session(.current, pid: -8304)
        let spec = ["element": 5]
        let expectation: [String: Any] = ["kind": "element_appears", "target": spec]
        let step: [String: Any] = ["id": "a", "title": "A", "target": spec, "expect": expectation]
        let engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: [step])
        let old = AXUIElementCreateApplication(-1), new = AXUIElementCreateApplication(-2)
        session.elementByID[5] = old
        let pins = try TutorRuntime.pins(for: engine, numbered: session)
        func edit(_ patch: [String: Any]) throws -> [String: AXUIElement] {
            var updated = engine
            try updated.update(step: nil, patch: patch)
            return try TutorRuntime.pins(for: updated, previous: engine, keeping: pins, numbered: session, patch: patch)
        }
        session.elementByID[5] = new
        let target = try edit(["target": spec])
        #expect(target["target:a"] == new && target["expect:a"] == old)
        let changed = try edit(["expect": expectation])
        #expect(changed["target:a"] == old && changed["expect:a"] == new)
        session.elementByID[5] = nil
        #expect(try edit(["target": spec, "expect": expectation]) == pins)
    }

    @Test func advanceAfterLosingTarget() throws {
        let first: [String: Any] = ["title": "A", "auto_advance": true, "expect": ["kind": "element_appears"]]
        var engine = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: [first, ["title": "B"]])
        engine.setResolution(.focused(frame: .zero, clipped: false))
        _ = engine.evaluate(TutorObservation(targetFound: true))
        let revision = engine.state.revision
        engine.setResolution(.targetNotFound(windowFrame: .zero))
        #expect(engine.state.lastEvent == "target_lost")
        var edited = engine
        try edited.update(step: 2, patch: ["title": "new"])
        let cancelled = edited.fireAutoAdvance(expectedRevision: revision)
        let advanced = engine.fireAutoAdvance(expectedRevision: revision)
        #expect(!cancelled && advanced && engine.state.current == 1)
    }
}

extension TutorPinTests {
    @Test func repinResetsVerification() throws {
        let first = AXUIElementCreateApplication(-1), second = AXUIElementCreateApplication(-2)
        let step: [String: Any] = ["id": "a", "title": "A", "target": ["element": 5], "auto_advance": true,
                                   "expect": ["kind": "checked", "target": ["element": 5]] as [String: Any]]
        let observation = TutorObservation(targetFound: true, checked: true)
        var verified = try TutorEngine.start(title: nil, app: "fixture", bundleID: nil, steps: [step, ["title": "B"]])
        _ = verified.evaluate(observation)
        let old = ["target:a": first, "expect:a": first]
        var same = old
        same["target:a"] = AXUIElementCreateApplication(-1)
        same["target:b"] = second
        TutorRuntime.rearmIfRepinned(&verified, old: old, new: same)
        #expect(verified.currentStep.status == .verified && verified.state.baseline == observation)
        #expect(verified.state.autoAdvanceRevision != nil)
        for key in ["target:a", "expect:a"] {
            var engine = verified
            var new = old
            new[key] = second
            _ = engine.evaluate(TutorObservation(targetFound: true, redacted: true))
            #expect(engine.state.expectRefusal != nil)
            TutorRuntime.rearmIfRepinned(&engine, old: old, new: new)
            #expect(engine.currentStep.status == .active && engine.state.baseline == nil)
            #expect(engine.state.expectRefusal == nil && engine.state.autoAdvanceRevision == nil)
        }
    }

    @Test func repinDropsOldPresence() {
        let first = AXUIElementCreateApplication(-1), second = AXUIElementCreateApplication(-2)
        let spec = TutorTargetSpec(element: 5)
        var presence = TutorPresence()
        func observed(_ pin: AXUIElement, _ found: AXUIElement?) -> Bool {
            presence.stillPresent(step: "a", spec: spec, found: found, pin: pin) { _ in
                CGRect(x: 0, y: 0, width: 10, height: 10)
            }
        }
        #expect(observed(first, first))
        #expect(observed(first, nil))
        #expect(!observed(second, nil))
    }
}
