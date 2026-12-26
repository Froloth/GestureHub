#if canImport(HubCatalog)
import HubCatalog
#endif

/// The tools that read and operate one app. Each has one unnamed action.
enum DesktopAction: String, CaseIterable, Sendable {
    case read = "get_app_state"
    case act

    var entry: Entry {
        switch self {
        case .read: Self.readEntry
        case .act: Self.actEntry
        }
    }

    // MARK: get_app_state

    private static let readEntry = Entry(Self.read.rawValue, "", """
        Read the front window of a Mac app as numbered elements, with a picture when you ask for one
        """, [
            MacTool.app,
            Parameter("query", .text, """
                Shows only elements whose line has this text, in any case. It does not find what comes after the \
                \(MacLimits.treeText) characters of a text. Such a read does not count as the check \
                before a second try in the foreground
                """),
            MacTool.screenshot,
            MacTool.guides,
            Parameter("chain", .string, """
                The ID of your chain, to read while it holds the front. A read does not make it longer
                """).with { $0.refusals = [beginning] },
            MacTool.queue(MacLimits.queueDefault, """
                Only for the question about a permission or the approval of the app: how long to wait when another \
                session holds the desktop focus
                """)
        ]).with { entry in
        entry.lists = MacTool.both
        entry.keywords = [
            "mac", "macos", "desktop", "window", "accessibility", "tree", "elements", "ui", "screen", "screenshot",
            "picture", "image", "capture", "inspect", "describe", "find", "list", "controls", "buttons", "text",
            "status", "popover", "menubar", "observe", "look", "check", "contents", "open",
            "guides", "coordinates", "position", "size", "place", "unit"
        ]
        entry.phrases = ["what is on my screen", "window contents", "read a window", "see a Mac app", "list the buttons"]
        entry.needs = [MacTool.accessibility, MacTool.appApproval, MacTool.picture]
        entry.effect = Effect(
            changes: """
                starts the app in the background when it is not running. Gives numbers for act; they stay the same \
                while this window is in front, and a different window starts again at 0
                """,
            proves: """
                what accessibility says about one window: the open popover of a status item, else the focused, else \
                the main, else the first window; and the status items of the app on the right of the menu bar. The \
                titles of its menus, such as File, are there only when it has no window and no status items
                """,
            unproved: """
                what the app draws without telling accessibility: it is missing in the tree, but it is in the picture. A \
                longer text ends with …. Line breaks are shown as spaces. The value of a secure field is never read
                """)
        entry.limits = [
            Limit("elements in the tree", MacLimits.treeElements), Limit("depth of the tree", MacLimits.treeDepth),
            Limit("text of one title, description, value or placeholder", MacLimits.treeText, "characters"),
            Limit("numbered boxes", MacLimits.guideBoxes),
            Limit("width of the picture, at most", MacLimits.pictureWidth, "pixels")
        ]
        entry.errors = MacTool.refusals(busy: """
            a call of another session on this app ran for more than \(MacLimits.sectionSeconds) s, or a question to the \
            person could not open because another session uses the desktop focus or waits for it
            """)
        entry.examples = [#"{"app":"TextEdit"}"#, #"{"app":"com.apple.finder","query":"invoice","screenshot":true}"#]
    }

    private static let beginning = Refusal("begin", on: MacTool.both, """
        only act begins a chain. In the mode auto its first call needs receipt, expected and observed of a background \
        try; the page of act has the table
        """, nearest: .call(
        Call("act", """
            {"app":"Notes","chain":"begin","foreground":true,"receipt":"R","expected":"the next field has the focus",\
            "observed":"nothing changed","actions":[{"type":"press_key","key":"tab"}]}
            """)
    ))

    // MARK: act

    private static func evidence(_ name: String, _ description: String) -> Parameter {
        // The old list takes it in silence without foreground.
        Parameter(name, .text, description).with { $0.needs = [Rule("foreground", is: true, on: [.new])] }
    }

    private static func foreground(_ modes: String) -> String { """
        Brings the app to the front for the actions and then puts the app before it back. \
        \(modes)When a click on a status item, outside of a chain, opens its popover, that popover keeps the desktop \
        focus until it closes: the next act calls on this app need no foreground, receipt or chain, the \
        same is refused meanwhile as during a chain, and end cannot end it
        """ }

    /// `desktopAct` and `desktopConsumeAttempt` decide it. The rows of auto stand apart from the ID of a chain.
    static let foregroundTable = """
        Any key (also Esc), click, scroll or pointer move of the person, and another app in front, stop input in the \
        foreground. Tell the person before you use it
        What a call needs for the foreground, by the mode (mac-cu --mode). auto is the default:
        \(table(first: "", next: "only chain with its ID", single: "", begin: "only chain begin"))
        """

    /// The old list keeps its longer rows.
    static let earlierTable = """
        In the foreground a key, a click, a scroll, a drag or a move of the pointer by the person, Esc, and another app \
        that comes to the front stop the input. Tell the person before you use it. Input in the background does not stop
        What a call needs to work in the foreground, by the mode of the person. auto is the default:
        \(table(first: ". The app stays in the background. One single action can give a receipt", next: "chain with its ID. \(nothingElse)",
                 single: ". It always works in the foreground", begin: "chain begin. \(nothingElse)"))
        """
    private static let nothingElse = "No foreground, receipt, expected or observed"

    private static func table(first: String, next: String, single: String, begin: String) -> String { """
          auto, first call of all: neither foreground nor chain\(first)
          auto, second try: foreground true + receipt + expected + observed, and the same single action. Before it, \
        get_app_state without query
          auto, first call of a chain: the same as the second try, plus chain begin
          auto or foreground, next calls of the chain: \(next), any actions
          foreground, single call: nothing\(single)
          foreground, first call of a chain: \(begin)
          background, every call: foreground true and chain are refused
        """ }

    private static let chain = Parameter("chain", .string, """
        Keeps the app in front over several calls. begin starts it, and the answer has its ID in chain. Give that ID in \
        the next calls, and end it with end. It ends \(MacLimits.chainSeconds) awake seconds (plus any in-flight call) \
        after the last action that is not wait, and at once when an action fails, the input is cancelled, another \
        window of the app comes to the front or its last one closes. While it lasts, approvals of other apps are refused, also yours
        """).with { field in
        field.notes = [
            .new: "so are changes in a browser with the engine apple_events",
            .macCU: "so are changes with the tool browser, with every engine, but not its reads"
        ]
    }

    private static let end = Parameter("end", .boolean, """
        true ends the chain and puts the app before it back
        """).with { field in
        field.fallback = false
        field.needs = [Rule("chain", when: true)]
        // The code reads none of the others with end, and the old list takes them in silence.
        field.excludes = [Rule("actions", when: true)]
            + ["tree", "screenshot", "guides", "goal"].map { Rule($0, when: true, on: [.new]) }
    }

    private static func receipt(_ condition: String, others: String, end: String) -> String { """
        From the answer to the background action, in the mode auto, \(condition): \
        with element, on a status item or an enabled element of the front window; press_key and type_text with \
        the keyboard focus in that window; click_at and drag on its elements, also disabled ones; menu while the \
        app has a window. wait gives none. Good once, for \(MacLimits.receiptSeconds) s from the start of the \
        action, until your next act on this app\(others); a \
        refusal before that does not count. When it is gone, \(end)never repeat input to get a new one
        """ }

    private static let actShape = Shape([
        MacTool.app,
        Parameter("actions", .list(of: .object(ActItem.shape), count: 1...MacLimits.open), """
            Done in this order. The first failure stops the rest
            """),
        MacTool.queue(MacLimits.queueDefault, """
            How long to wait for each, the app and the desktop focus, when another session holds it
            """),
        Parameter("foreground", .boolean, foreground("")).with { field in
            field.earlier = foreground("The person chooses the mode with mac-cu --mode input=auto, background or foreground. ")
                + ". In a chain go on with its ID"
            field.fallback = false
        },
        evidence("receipt", receipt("""
            when one single action gave no error, or its command was only off behind another app
            """, others: " or an action of another session on it", end: "")).with { field in
            field.earlier = receipt("only when one single action gave no error", others: ", or until another session dispatches an action (writes) to it", end: "read what happened; ")
        },
        evidence("expected", "What the action should have done"),
        evidence("observed", "What the read showed instead. It must differ from expected"),
        chain,
        end,
        Parameter("tree", .choice(["delta", "full"]), """
            delta answers with the changed lines when they are few
            """).with { $0.fallback = "delta" },
        MacTool.screenshot.with { $0.description = """
            Adds a picture of the window. Without the permission Screen Recording a text comes instead, and System \
            Settings can open once for the person
            """ },
        MacTool.guides.with { $0.description = """
            As in get_app_state: @x,y w×h at the elements, in the unit of click_at, and numbered boxes on the picture. \
            The answer has the full tree
            """ },
        Parameter("goal", .text, "One line about your aim. The person sees it in the mode show=steps, \(MacTool.hook)")
    ], groups: [.some(["actions", "end"])])

    private static let actEntry = Entry(Self.act.rawValue, "", """
        Operate a Mac app: click, type, press keys, scroll, choose menu items, drag. In the background unless you ask \
        for the foreground or the person chose that mode
        """, actShape).with { entry in
        entry.lists = MacTool.both
        entry.keywords = actKeywords
        entry.phrases = actPhrases
        entry.distinctions = [Distinction("tutor start", "shows the person what to do and operates nothing")]
        entry.needs = [MacTool.accessibility, MacTool.appApproval, MacTool.picture]
        entry.validation = Validation("""
            end takes the ID of the chain, not begin. The names in key are checked before the first action
            """) { call, _ in try check(call) }
        entry.effect = actEffect
        entry.notes = [.new: foregroundTable, .macCU: earlierTable]
        entry.limits = [
            Limit("text of one title, description, value or placeholder in the tree", MacLimits.treeText, "characters")
        ]
        entry.errors = actErrors
            + MacTool.refusals(busy: "another session holds the app, the browser or the desktop focus", surface: """
                \(MacTool.protectedApps). Or the target is the app that runs the Mac tools, or one of its windows that \
                takes clicks lies above the place of a click, scroll or drag; get_app_state and tutor work on that app
                """)
        entry.examples = actExamples
    }

    private static func check(_ call: Arguments) throws {
        let help = #"help {"tool":"act"}"#
        if try call.value("end", as: Bool.self) == true, try call.value("chain", as: String.self) == "begin" {
            throw InputError("chain", "end needs the ID that the answer to begin gave", help: help)
        }
        for (index, action) in try (call.value("actions", as: [Arguments].self) ?? []).enumerated() {
            guard try action.option("type", as: ActItem.self) == .pressKey else { continue }
            do {
                _ = try keyCombination(action.require("key"))
            } catch let error as ToolError {
                throw InputError("actions[\(index)].key", error.message, help: help)
            }
        }
    }

    private static let actKeywords = [
        "mac", "macos", "desktop", "window", "click", "double", "right", "context", "button", "mouse", "type", "text",
        "write", "enter", "press", "keys", "keyboard", "shortcut", "hotkey", "select", "scroll", "menu", "menubar",
        "popup", "drag", "drop", "move", "coordinates", "pixel", "point", "set", "value", "field", "checkbox", "slider",
        "row", "foreground", "background", "front", "chain", "receipt", "popover", "keep", "release", "retry", "user",
        "person", "takeover", "over", "interrupt", "stop", "escape", "control", "open", "new", "document", "file",
        "save", "automate", "operate", "position", "status", "item", "perform", "wait", "pause", "queue", "delete",
        "backspace", "input", "monitoring", "block", "browser", "focus"
    ]

    private static let actPhrases = [
        "start an app", "tap a button", "quit an app", "close a window", "copy and paste", "fill in a form", "tick a box", "right click", "undo",
        "answer an alert", "launch a Mac app", "switch to an app", "press a button", "choose from a menu", "chain blocks the browser"
    ]

    private static let actEffect = Effect(
        changes: """
            what the actions change in the app. In the background the pointer and the keyboard of the person stay as \
            they are. An app that comes to the front all the same is put back; the answer says when that failed
            """,
        proves: """
            that every action was handed to the app, not what the app did with it. (verified) after set_value or \
            select_text says that it was read back and is right; without it the value or the selection is not \
            confirmed and can be different. When a foreground action put another window of the app in front or closed \
            its last one, the answer names the window that is in front now, or says that there is none: read the app \
            before the next action. After an error: completed, skipped and failedStep. See help \
            {"tool":"mac_result"}
            """,
        unproved: """
            whether the app did what you want. Compare the tree or the picture in the answer with your aim before you \
            go on. Never send the actions again only because nothing confirms them
            """)

    private static let actExamples = [
        #"{"app":"TextEdit","actions":[{"type":"menu","path":["File","New"]}]}"#,
        #"{"app":"TextEdit","actions":[{"type":"click","element":12},{"type":"type_text","text":"Hello\n"}]}"#,
        #"{"app":"Preview","actions":[{"type":"drag","x_px":9,"y_px":8,"to_x_px":90,"to_y_px":8,"capture_id":"C"}]}"#,
        #"{"app":"Notes","chain":"C","end":true}"#
    ]

    private static let readback: Failure = {
        let first = "foreground came without a read of the same window after the background action"
        // On the old list a command that is off is no error.
        var failure = MacTool.failure(.foregroundReadback, """
            \(first), or in auto a single press_key or menu is off behind another app, with a receipt
            """)
        failure.earlier = first
        return failure
    }()

    private static let actErrors = [
        MacTool.failure(.staleTarget, """
            an element, the window or its place changed after the read, or the mouse would miss an element that is \
            out of view
            """),
        readback,
        MacTool.failure(.foregroundExplanation, "expected or observed is missing, or they are the same"),
        MacTool.failure(.receiptInvalid, "the receipt is missing, used, too old or not of this action"),
        MacTool.failure(.targetChanged, """
            the second try differs from the background action, or the app put another of its windows in front, or \
            closed its last one, before the last action was done; the rest was not sent
            """),
        MacTool.failure(.authentication, "a password field or a sign-in sheet has the focus or is the target"),
        MacTool.failure(.cancelled, """
            the person took over, another app came to the front, it became unclear what has the focus, or the call \
            itself was cancelled. An action that failed meanwhile has this reason \
            too, and its text stays. Without the permission Input Monitoring for the app that runs the Mac tools only a \
            change of the app or the window is seen, and a window that your own action opened or closed stops it too; \
            the answer says when the permission is missing
            """),
        MacTool.failure(.partialExecution, "an action failed after an earlier one, or it, may have changed something")
    ]
}
