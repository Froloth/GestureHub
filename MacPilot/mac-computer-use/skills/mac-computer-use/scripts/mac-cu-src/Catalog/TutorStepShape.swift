#if canImport(HubCatalog)
import HubCatalog
#endif

/// The steps of a walkthrough. The old list takes the keys and the kinds also without `_`: its code ignores case and
/// `_`.
enum TutorStepShape {
    static let step = Shape([
        Parameter("id", .string, "Without it step-1, step-2 and so on")
    ] + fields(titleIsRequired: true))

    /// `id` cannot change. What a patch can remove says so.
    static let patch = Shape(fields(titleIsRequired: false).map { field in
        guard let removal = removals[field.name] else { return field }
        return field.with { $0.description += ". \(removal)" }
    })

    private static let removals = [
        "detail": "An empty text removes it", "target_label": "An empty text removes it",
        "expect": "null removes the check"
    ]

    /// `{}` is refused by its group. A target of empty texts would mean the same: the whole window.
    static func check(_ step: Arguments, at place: String) throws {
        let expect = try step.value("expect", as: Any.self) as? Arguments
        let targets = [
            ("\(place).target", try step.value("target", as: Arguments.self)),
            ("\(place).expect.target", try expect?.value("target", as: Arguments.self))
        ]
        for case let (name, target?) in targets {
            if let role = try target.value("role", as: String.self), let refusal = tutorRoleRefusal(role) {
                throw InputError("\(name).role", refusal, help: #"help {"tool":"tutor","action":"start"}"#)
            }
            guard try !isNamed(target) else { continue }
            throw InputError(name, "has only empty texts. For the whole window use window_only", nearest: "window_only",
                             help: #"help {"tool":"tutor","action":"start"}"#)
        }
    }

    private static let texts = ["identifier", "title", "role"]

    private static func isNamed(_ target: Arguments) throws -> Bool {
        if try target.isSent("element") || target.isSent("rect") { return true }
        return try target.value("window_only", as: Bool.self) == true || hasText(target)
    }

    private static func hasText(_ target: Arguments) throws -> Bool {
        try texts.contains { key in
            try target.value(key, as: String.self)?.contains { !$0.isWhitespace } == true
        }
    }

    // MARK: A check that can never be met

    /// Why `expect` looks for a control and can never find one, as `TutorStep.unreachable` says it of a step that is
    /// there: the target of `expect` counts, and only without it that of the step.
    static func unreachable(_ step: Arguments) throws -> String? {
        guard let expect = try step.value("expect", as: Any.self) as? Arguments else { return nil }
        let target = try expect.value("target", as: Arguments.self) ?? step.value("target", as: Arguments.self)
        return tutorUnreachable(try expect.require("kind"),
                                namesControl: try target.map { try $0.isSent("element") || hasText($0) } ?? false,
                                windowOnly: try target?.value("window_only", as: Bool.self) == true,
                                isOwn: try expect.isSent("target"))
    }

    private static let needsControl = """
        The target of expect, or without it that of the step, must name a control with element, identifier, title or \
        role
        """

    private static let windowCounts = "With window_only true in the target of expect itself, the window is what counts"

    private static let notCompared = """
        In a password field or a sign-in sheet nothing is compared: expectRefusal in the answer says so, and tutor wait \
        returns once for it, with lastEvent expect_refused. Then ask the person, and use tutor next
        """

    /// What `MacArguments` does for a caller of the old list.
    private static let isCut: [ToolList: String] = [.macCU: "A longer text is cut there, and the answer says so"]

    private static let isOnlyNamed: [ToolList: String] = [
        .macCU: "Without such a target tutor start takes it all the same, and the answer says that it can never be met"
    ]

    private static func ofControl(_ kind: Choice, _ purpose: String, _ fields: [Parameter] = []) -> Variant {
        Variant(kind, purpose, fields).with { $0.notes = isOnlyNamed }
    }

    private static func spelled(_ field: Parameter, _ old: String) -> Parameter {
        field.with { $0.old = [OldSpelling(old, keepsName: true)] }
    }

    private static func fields(titleIsRequired: Bool) -> [Parameter] {
        [
            Parameter("title", .limited(characters: MacLimits.stepTitle), """
                One line that says what the person does
                """, required: titleIsRequired).with { $0.notes = isCut },
            Parameter("detail", .limited(characters: MacLimits.stepDetail, mayBeEmpty: true), "More text under it")
                .with { $0.notes = isCut },
            spelled(Parameter("target_label", .limited(characters: MacLimits.stepLabel, mayBeEmpty: true), """
                Name of the control in the pane. Without it the title or the identifier of the target
                """).with { $0.notes = isCut }, "targetLabel"),
            Parameter("target", .object(target), "What to highlight. Without it the whole window"),
            spelled(Parameter("action_hint", .cases(of: TutorActionHint.self), "The verb in the pane").with { field in
                field.fallback = titleIsRequired ? .string(TutorActionHint.click.rawValue) : nil
                field.ignoresCase = true
            }, "actionHint"),
            Parameter("expect", .union([.object(expect), .null]), """
                How tutor sees that the step is done. Without it only the person or next goes on
                """),
            spelled(Parameter("auto_advance", .boolean, """
                true goes on by itself \(MacLimits.advanceSeconds) s after a look has found expect met; the last step then \
                completes the walkthrough. Otherwise the step waits for the person or for next
                """).with { $0.fallback = titleIsRequired ? .bool(false) : nil }, "autoAdvance")
        ]
    }

    // MARK: target

    /// The order of the search is that of TutorRuntime.swift, `tutorFindTarget`.
    static let target = Shape([
        Parameter("element", .integer(0...MacLimits.open), """
            Its number in the latest get_app_state of your session. Protected apps cannot be read, so use title there. \
            For a number that is not there identifier, title or rect are used; without one of them it is an error, \
            also with role. While a window without it is in front, resolution is target_not_found
            """),
        Parameter("identifier", .text, "Its accessibility identifier, the id in the tree"),
        Parameter("title", .text, """
            Its title, description or help text. The whole text wins over a part, in any case
            """),
        Parameter("role", .text, """
            Only elements with this accessibility role, with or without AX, in any case. The role, not the subrole: a \
            switch is AXCheckBox, and AXSwitch is an error that says so
            """),
        Parameter("rect", .object(rect), """
            A place in the window, used when nothing else is found. It is highlighted, and it is no control for expect
            """),
        spelled(Parameter("window_only", .boolean, "true highlights the whole window")
            .with { $0.fallback = false }, "windowOnly")
    ], groups: [.some(["element", "identifier", "title", "role", "rect", "window_only"])])

    private static let rect: Shape = {
        func side(_ name: String, _ type: ValueType) -> Parameter {
            Parameter(name, type, required: true).with { $0.unit = "points from the top left of the window" }
        }
        let length = ValueType.number(0...MacLimits.rectSide, not: [0, MacLimits.rectSide])
        return [side("x", .number), side("y", .number), side("width", length).with { $0.unit = "points" },
                side("height", length).with { $0.unit = "points" }]
    }()

    // MARK: expect

    static let expect = Shape([
        Parameter("target", .object(target), "Where to look. Without it the target of the step")
    ], by: Parameter.selector("kind").with { $0.ignoresCase = true }, [
        ofControl("checked", """
            A checkbox, radio button or switch is on, or with value false off. \(needsControl). \(notCompared)
            """, [
            Parameter("value", .boolean).with { $0.fallback = true }
        ]),
        ofControl(Choice("value_equals", old: ["valueEquals"]), """
            The control has exactly this value. Spaces at both ends do not count. \(needsControl). \(notCompared)
            """, [
                Parameter("value", .union([.text, .number]), required: true)
            ]),
        ofControl(Choice("element_appears", old: ["elementAppears"]), "The target is there. \(needsControl). \(windowCounts)"),
        ofControl(Choice("element_disappears", old: ["elementDisappears"]), """
            The target is gone. It must have been there when the step began, and another window in front does not make \
            it gone. \(needsControl). \(windowCounts)
            """),
        Variant(Choice("window_title_contains", old: ["windowTitleContains"]), """
            The title of the window has this text, in any case
            """, [
            Parameter("value", .string, required: true)
        ]),
        Variant(Choice("any_change", old: ["anyChange"]), """
            Value, title, state or place of the control, or the title of the window, is different from the start of the \
            step. Without a control only the title of the window and the number of its direct parts count
            """)
    ])
}
