import Foundation
#if canImport(HubCatalog)
import HubCatalog
#endif

/// The actions of the tool `tutor`.
enum TutorAction: String, CaseIterable, Sendable {
    case start
    case update
    case status
    case wait
    case next
    case prev
    case goto
    case focus
    case stop

    var entry: Entry {
        switch self {
        case .start: Self.startEntry
        case .update: Self.updateEntry
        case .status: make("""
            Read where the walkthrough is, without a change
            """, ["read", "progress", "where", "step", "done", "state"]).with { entry in
            entry.effect = Effect(proves: Self.answer)
            entry.distinctions = [
                Distinction("mac-cu --status", "shows the sessions of the Mac tools and who waits", on: [.macCU])
            ]
        }
        case .wait: Self.waitEntry
        case .next: make("""
            Mark the step as done and go to the next one; after the last step the walkthrough is completed
            """, [
            "forward", "advance", "skip", "continue", "step", "done"
        ]).with { entry in
            entry.effect = Effect(changes: "the pane on the screen", proves: Self.answer,
                                  unproved: "whether the person did the step")
        }
        case .prev: make("Go back one step", ["back", "previous", "earlier", "step"]).with { entry in
            entry.effect = Effect(proves: Self.answer)
            entry.errors = [Failure("unknown", "it is already the first step", cure: "tutor status shows the step")]
        }
        case .goto: Self.gotoEntry
        case .focus: make("Bring the app and its window to the front again and flash the highlight", [
            "front", "show", "highlight", "again", "lost", "hidden", "behind", "activate"
        ]).with { entry in
            entry.effect = Effect(changes: "the front app of the person", proves: Self.answer)
        }
        case .stop: make("""
            End the walkthrough and close its pane and highlight
            """, ["close", "cancel", "finish", "quit", "end", "remove", "hide"]).with { entry in
            entry.effect = Effect(proves: Self.answer)
        }
        }
    }

    private func make(_ purpose: String, _ keywords: [String], _ shape: Shape = []) -> Entry {
        Entry("tutor", rawValue, purpose, shape).with { entry in
            entry.lists = MacTool.both
            entry.keywords = ["walkthrough", "guide", "tutorial"] + keywords
            entry.needs = [MacTool.accessibility]
            entry.needs.append(walkthrough)
            entry.examples = ["{\"action\":\"\(rawValue)\"}"]
        }
    }

    private var walkthrough: Requirement {
        switch self {
        case .start: Self.noOtherWalkthrough
        case .status, .wait: Self.anyWalkthrough
        case .stop: Self.stoppableWalkthrough
        default: Self.ownWalkthrough
        }
    }

    static let noOtherWalkthrough = Requirement.state("""
        no walkthrough of another session is active: there is one at a time on the Mac
        """)
    static let stoppableWalkthrough = Requirement.state("""
        a walkthrough that tutor start began in your session, also one that is completed or cancelled. An active one of \
        another session is refused while its connection is there
        """)
    static let anyWalkthrough = Requirement.state("a walkthrough that tutor start began, of any session")
    static let ownWalkthrough = Requirement.state("""
        a walkthrough that tutor start began in your session. That of another session is refused while its connection \
        is there; after that any session may use it, if it was started with persist true
        """)

    /// What every action answers with, from `TutorEngine.snapshot` and `TutorRuntime.View`. For all but status and stop
    /// the window is looked at again before the answer, mac-R20.
    static let answer = """
        the answer has status (active, completed or cancelled), currentStep, steps with the status of each one \
        (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, \
        auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). \
        On the new list searchLimitReached true beside target_not_found says that only the first \
        \(MacLimits.searchedElements) elements of the window were looked at, and there are more. \
        appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. \
        targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says \
        why expect is not compared, in a password field or a sign-in sheet
        """

    // MARK: start

    private static let startEntry = Self.start.make("""
        Show a person how to do something on this Mac: a pane with steps and a highlight on the control. The person \
        does each step; tutor never clicks or types
        """, [
            "teach", "coach", "show", "how", "help", "step", "steps", "highlight", "spotlight", "point", "myself",
            "themselves", "user", "person", "manually", "instructions", "lesson", "training", "onboarding", "settings",
            "system", "explain", "next", "auto", "automatically", "advance", "switch", "turn"
        ], [
            Parameter("app", .string, """
                Name or bundle identifier. It is started when it is not running. System Settings and other protected \
                apps work too
                """, required: true),
            Parameter("steps", .list(of: .object(TutorStepShape.step), count: MacLimits.steps), required: true),
            Parameter("title", .text, "Name of the walkthrough. Without it the name of the app"),
            Parameter("window", .text, """
                Part of the title of the window to work in, in any case. Without it the focused, else the main, else \
                the first window. When no title has it, nothing is highlighted and resolution is window_hidden
                """),
            MacTool.queue(MacLimits.tutorQueueDefault, """
                How long to wait when another session shows a walkthrough. There is one at a time on the Mac
                """),
            Parameter("persist", .boolean, """
                true keeps it open after your connection ends. Then any session may go on with it
                """).with { $0.fallback = false }
        ]).with { entry in
        entry.distinctions = [Distinction("act", "operates the app itself")]
        entry.effect = Effect(
            changes: """
                starts the app, brings it and its window to the front, and shows a pane and a highlight. A walkthrough \
                of your own session is replaced
                """,
            proves: answer,
            unproved: "whether the person sees it. No approval of the app is asked, and nothing is operated")
        entry.limits = [
            Limit("elements that are searched for a target", MacLimits.searchedElements),
            Limit("time between two looks at expect", MacLimits.pollSeconds, "s, and about 1 s while its target is not found"),
            Limit("time from the look that finds expect met to the next step with auto_advance", MacLimits.advanceSeconds, "s")
        ]
        entry.errors = [
            MacTool.failure(.accessibility, "the permission Accessibility is missing"),
            MacTool.failure(.resourceBusy, "another session shows a walkthrough, and the wait in the queue is over")
        ]
        entry.validation = Validation("""
            the id of each step is different, also from the step-1, step-2 and so on of the steps without one, and each \
            target names something
            """, revision: 2) { call, _ in
            let steps = try call.value("steps", as: [Arguments].self) ?? []
            for (index, step) in steps.enumerated() { try TutorStepShape.check(step, at: "steps[\(index)]") }
            let ids = try steps.enumerated().map { index, step in
                try step.value("id", as: String.self)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? "step-\(index + 1)"
            }
            let help = #"help {"tool":"tutor","action":"start"}"#
            if let twice = ids.first(where: { id in ids.count { $0 == id } > 1 }) {
                throw InputError("steps.id", "two steps have the id \(twice)", help: help)
            }
            guard !call.list.isOld, let first = try MacArguments.unreachable(call).first else { return }
            throw InputError(first.place, first.reason, help: help)
        }
        entry.examples = [startExample]
    }

    private static let startExample = #"""
        {"action":"start","app":"System Settings","title":"Turn off Bluetooth",\#
        "steps":[{"title":"Open Bluetooth in the sidebar","target":{"title":"Bluetooth"},\#
        "expect":{"kind":"window_title_contains","value":"Bluetooth"},"auto_advance":true},\#
        {"title":"Turn off the switch","target":{"title":"Bluetooth","role":"AXCheckBox"},"action_hint":"toggle",\#
        "expect":{"kind":"checked","value":false},"auto_advance":true}]}
        """#

    // MARK: Others

    private static let updateEntry = Self.update.make("Change a step or the name of the walkthrough while it runs", [
        "edit", "change", "correct", "rename", "step", "text", "target", "fix"
    ], Shape([
        Parameter("step", .integer(MacLimits.steps), """
            The first step is 1; a number above totalSteps is an error. Without it the current step
            """),
        Parameter("step_patch", .object(TutorStepShape.patch), """
            Only the fields to change; the others stay. A field is replaced as a whole
            """),
        Parameter("title", .text, "New name of the walkthrough, not of the step")
    ], groups: [.some(["step_patch", "title"])])).with { entry in
        entry.validation = Validation("each target names something") { call, _ in
            guard let patch = try call.value("step_patch", as: Arguments.self) else { return }
            try TutorStepShape.check(patch, at: "step_patch")
        }
        entry.effect = Effect(changes: """
            the pane. When target or expect of the current step changes, or its element now is another control, a step \
            that was verified is open again. Other fields leave the automatic next step alone. auto_advance true on a \
            step that is verified already goes on after \(MacLimits.advanceSeconds) s, or opens the step again when \
            the thing was undone
            """,
                              proves: answer)
        entry.examples = [
            #"{"action":"update","step":2,"step_patch":{"detail":"It is in the first row","expect":null}}"#,
            #"{"action":"update","title":"Turn off Bluetooth and Wi-Fi"}"#
        ]
    }

    private static let gotoEntry = Self.goto.make("""
        Go to a step and open it. Going forward marks the step that you leave as skipped, also a verified one; those \
        between keep their status
        """, [
        "jump", "go", "step", "number"
    ], [
        Parameter("step", .integer(MacLimits.steps), "The first step is 1; a number above totalSteps is an error",
                  required: true)
    ]).with { entry in
        entry.effect = Effect(proves: answer)
        entry.examples = [#"{"action":"goto","step":3}"#]
    }

    private static let waitEntry = Self.wait.make("""
        Wait for the next event: the person goes on, back or skips, a step is seen as done, the control is lost or \
        found again, expect cannot be compared, or the walkthrough ends. Read lastEvent, and wait again while status is \
        active
        """, [
        "until", "person", "user", "finish", "finished", "done", "block", "progress", "event"
    ], [
        Parameter("seconds", .number(MacLimits.tutorWait), "Longest wait").with { field in
            field.unit = "seconds"
            field.fallback = .number(MacLimits.tutorWaitDefault)
            field.old = ["timeout"]
        },
        Parameter("since_revision", .integer, """
            Returns at once when revision is already higher. Give the one from the last answer, so that you miss \
            nothing between two calls. Without it only what happens from now on counts. With it nothing waits while \
            the walkthrough is of another session that is still connected: the answer comes at once, with \
            ownedBySession false and timedOut false. To wait there, leave it out
            """)
    ]).with { entry in
        entry.effect = Effect(proves: answer + """
            . timedOut true says that revision did not go above since_revision in that time, or without \
            since_revision that it did not change; call it again. When another walkthrough took the place of the one \
            that you wait for, the answer is the last state of yours, with status cancelled and lastEvent replaced
            """)
        entry.examples = [#"{"action":"wait","seconds":60,"since_revision":4}"#]
    }
}
