#if canImport(HubCatalog)
import HubCatalog
#endif

/// `structuredContent` of the answers of the Mac tools.
enum MacResult {
    static let name = "mac_result"

    private static let effects = ActionEffect.allCases.map { effect in
        let name = effect.word(on: .new), old = effect.word(on: .old)
        // The old list says refused for none, and that is the name of another effect.
        return Choice(name, old: effect == .none || old == name ? [] : [old])
    }

    static let reasons = RecoveryReason.allCases

    private static func words(_ of: (RecoveryReason) -> String) -> ValueType {
        .choice(Set(reasons.map(of)).sorted().map { Choice($0) })
    }

    private static let recovery = Shape([
        Parameter("action", words { $0.instruction.action }, "What to do now", required: true),
        Parameter("resume_when", words { $0.instruction.resume }, """
            What must be true before you go on; none means do not go on
            """, required: true),
        Parameter("guidance", .list(of: .choice(["manual", "tutor", "defer"])), """
            What to offer the person: do it alone, with tutor, or later
            """)
    ], by: .selector("reason"), reasons.map { Variant(Choice($0.rawValue), $0.instruction.hint) })

    private static let waiting = Shape([
        Parameter("resource", .string, "What the other session waits for", required: true),
        Parameter("resourceLabel", .string),
        Parameter("position", .integer, "1 is next"),
        Parameter("session", .string),
        Parameter("label", .string),
        Parameter("agent", .string),
        Parameter("project", .text),
        Parameter("pid", .integer)
    ])

    static let entry = Entry(name, "", """
        What structuredContent says in the answers of get_app_state, act and the browser tool of mac-cu, and in the \
        errors of tutor. The other answers of tutor have the state of the walkthrough, see tutor status
        """, [
        Parameter("effect", .choice(effects), """
            verified: each action was read back, or after end of act the app before it is in front again. The old list \
            does not make this difference and says unverifiable. sent, in the old list unverifiable: the actions were \
            taken or their events were sent, but not every action was confirmed. partial: an error after something \
            may have changed, also when only an app was started or a window came to the front, or a refused browser fill \
            moved the focus or the selection of the page; scrolling a page of the browser alone does not count. none: what the call names is \
            not there, so nothing was done; the old list says refused. refused: an error before anything changed. \
            Every error has one of them. An error with sent and the reason partial_execution: a browser did not answer \
            in time, or no read confirmed what was selected, and what was done is not known. An answer without effect does not say what changed: a read has \
            none, and in the old list a good answer to end of act and of the browser has none either
            """),
        Parameter("completed", .integer(0...MacLimits.open), "Actions that ended without an error"),
        Parameter("failedStep", .integer(1...MacLimits.open), "The action that failed; the first is 1"),
        Parameter("skipped", .integer(0...MacLimits.open), "Actions after it that were not started"),
        Parameter("advisoryRisk", .list(of: .choice(["pay", "delete", "send", "credential"])), """
            A control, menu item or key that you used or tried looks like one that pays, deletes, sends or signs \
            in. Nothing held it back; tell the person. click_at and drag are not looked at
            """),
        Parameter("capture_id", .string, "Belongs to the picture in this answer. Give it with click_at and drag"),
        Parameter("receipt", .string, "For a second try of this action in the foreground"),
        Parameter("chain", .string, "The ID of your chain"),
        Parameter("expiresInSeconds", .number(0...MacLimits.open), "What is left of the chain"),
        Parameter("hint", .string, "What to do, in one or two sentences"),
        Parameter("recovery", .object(recovery), "After an error: why, and what may come next"),
        Parameter("next_call", .anyObject, "A read that you can send as it is"),
        Parameter("coordination", .object([
            Parameter("waiting", .list(of: .object(waiting)), """
                Other sessions that wait for what you hold. End your chain soon
                """, required: true)
        ])),
        Parameter("gesturehub", .anyObject, "The app belongs to a simulator or a device; the call was refused")
    ], kind: .document).with { entry in
        entry.keywords = [
            "effect", "result", "results", "answer", "verified", "unverifiable", "confirmed", "sent", "partial",
            "refused", "none", "advisoryrisk", "advisory", "risk", "recovery", "reason", "resume", "retry", "hint",
            "structuredcontent", "structured", "meaning", "mean", "error", "errors", "act", "mac"
        ]
        entry.examples = [
            #"{"effect":"sent","completed":1,"receipt":"R"}"#,
            #"""
            {"effect":"partial","completed":1,"failedStep":2,"skipped":1,"hint":"Check what happened.",\#
            "recovery":{"reason":"partial_execution","action":"reconcile","resume_when":"outcome_verified"}}
            """#
        ]
    }
}
