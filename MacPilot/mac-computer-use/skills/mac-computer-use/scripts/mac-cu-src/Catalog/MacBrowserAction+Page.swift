#if canImport(HubCatalog)
import HubCatalog
#endif

extension MacBrowserAction {
    /// Reading and using a page.
    var pageEntry: Entry {
        switch self {
        case .page: Self.readEntry
        case .click: Self.clickEntry
        case .fill: Self.fillEntry
        case .key: Self.keyEntry
        case .wait: Self.waitEntry
        default: Self.scriptEntry
        }
    }

    private static let readEntry = Self.page.make("""
        Read the text of the page and its links, buttons and fields with their numbers
        """, [
        "read", "text", "content", "elements", "links", "buttons", "fields", "inspect", "snapshot", "dom", "see"
    ], [textLimit, tree]).with { entry in
        entry.effect = Effect(
            proves: """
                the elements that have a size, in the order of the document. offscreen marks those outside the visible \
                part, which are left out first when there are too many. A password is shown as (hidden)
                """,
            unproved: """
                elements in a shadow DOM, in frames and on a canvas are not listed. A longer label, value or address \
                ends with …, and the answer names a cut of the text or of the list
                """)
        entry.limits = [
            Limit("elements", MacLimits.pageElements), Limit("label or value", MacLimits.pageLabel, "characters"),
            Limit("address of a link", MacLimits.pageAddress, "characters")
        ]
    }

    private static let missing = """
        An answer that starts with No element means that nothing was done: read the page again
        """

    private static let clickEntry = Self.click.make("Click an element of the page by its number", [
        "press", "button", "link", "tap", "submit", "check"
    ], [element] + reading, more: #","element":3"#, engines: .init(
        "A script calls click() on the element. " + missing,
        both: """
            A real mouse click at its middle. An element that is hidden or covered gives an error. In a tab that is \
            not shown it is a click by script, and the answer says so
            """)).with { entry in
        entry.effect = Effect(proves: "that the click was sent", unproved: """
            whether the page reacted. Use read or browser wait
            """)
    }

    private static let fillEntry = Self.fill.make("""
        Replace the value of a field, or choose an option of a pull-down list
        """, [
        "type", "write", "enter", "text", "input", "form", "field", "select", "dropdown", "pull", "choose", "option",
        "list", "set", "value"
    ], [
        element,
        Parameter("text", .text, """
            The whole new value; an empty text clears the field, and gives a range or color a value of the browser. A \
            \(formats). For a select element it is the value attribute of the option, not the words that the page \
            shows; another text is an error with the options. browser js reads them, for example \
            [...document.querySelector('select').options].map(o => [o.value, o.text])
            """, required: true)
    ] + reading, more: #","element":4,"text":"KR""#, engines: .init(
        "A script sets the value and sends the events input and change",
        both: """
            The text is inserted like typed text. For a select element, for one of the fields with a form of its own, \
            and for an empty text, a script sets it and sends the events input and change
            """)).with { entry in
        entry.effect = Effect(proves: "filled: the text was given to the field", unproved: """
            whether the field has it now. A number field can drop what is no number, with extension and devtools a \
            field with maxlength drops the rest; the answer is filled all the same. The proof is to read the value \
            back, with read or browser page
            """)
        entry.errors += refusedFields
    }

    /// `fieldCheck` in Browser.swift has them.
    private static let formats = """
        date is YYYY-MM-DD, a time HH:MM, a datetime-local YYYY-MM-DDTHH:MM, a month YYYY-MM, a week YYYY-Www, a color \
        #rrggbb, and a range a number inside min, max and step
        """

    /// Every one of them comes before the text, so the field is as it was.
    private static let refusedFields = [
        Failure("unknown", """
            Element N is not a text field, such as a button, a link, a checkbox or a file field; or it is disabled or \
            read-only. No text was sent, and the old value stays
            """, cure: "Read the page and choose another element"),
        Failure("unknown", """
            Element N (date) does not take this value; so does each field that has a form of its own. The old value \
            stays
            """, cure: "Send the text in the form that the error names"),
        Failure("unknown", """
            no option of the select element has that text as its value. The error has the options, and the old choice \
            stays
            """, cure: "Send the value of an option, not its words"),
        Failure("unknown", """
            Element N does not take the focus, with extension and devtools. The error names the element that has it, \
            when that has a number. No text was sent
            """, cure: "Read the page; fill the other element only if it is the field that you want")
    ]

    // MARK: key

    /// `cdpKeys` in Browser.swift, which is private.
    static let keyNames = [
        "enter", "return", "tab", "escape", "esc", "backspace", "delete", "space", "up", "down", "left", "right",
        "pageup", "pagedown", "home", "end"
    ]
    static let modifierNames = ["alt", "option", "ctrl", "control", "cmd", "command", "meta", "shift"]
    static let editingKeys = ["a", "c", "x", "v", "z"]

    private static let keyField = Parameter("key", .string, """
        One character, or one of: \(keyNames.joined(separator: ", ")); arrow in front of up, down, left and right is \
        fine. In front of it, with +, any of: \(modifierNames.joined(separator: ", ")). Capitals of the names do not \
        count. backspace deletes to the left and delete to the right, unlike act press_key, where delete is Backspace. \
        The key + with a modifier is cmd++; cmd+ alone is an error. Function keys do not work. cmd with \
        \(editingKeys.joined(separator: ", ")) selects all, copies, cuts, pastes and undoes
        """, required: true)

    private static let keyEntry = Self.key.make("""
        Press a key in the page, alone or with modifiers. Not with apple_events: there use act press_key on the \
        browser
        """, [
            "press", "keyboard", "shortcut", "enter", "hotkey", "delete", "backspace"
        ], [
            keyField
        ] + reading, more: #","key":"Enter""#, engines: .init(nil, both: "")).with { entry in
        entry.validation = Validation("key is a key of this list, with modifiers of this list") { call, _ in
            do { _ = try browserKeyEvent(try call.require("key")) } catch let error as ToolError {
                throw InputError("key", error.message, help: #"help {"tool":"browser","action":"key"}"#)
            }
        }
        entry.effect = Effect(proves: "that the key was sent to the page", unproved: """
            which element had the focus. Click or fill it first
            """)
    }

    // MARK: wait, js

    private static let waitEntry = Self.wait.make("""
        Wait until the page is loaded and an element is there. It ends as soon as both are true
        """, [
        "until", "appears", "appear", "element", "selector", "loaded", "load", "ready", "finish", "timeout", "hold",
        "shows", "result"
    ], [
        Parameter("selector", .string, """
            CSS selector of the element, such as #result. It need not be visible. Without it only the page counts, and \
            ready can be about the page before. After a new address give one that the old page does not have. An \
            invalid one ends the call at once
            """),
        Parameter("seconds", .number(MacLimits.pageWait), "Longest wait").with { field in
            field.unit = "seconds"
            field.fallback = .number(MacLimits.pageWaitDefault)
        }
    ], more: ##","selector":"#result""##).with { entry in
        entry.effect = Effect(proves: """
            ready: the page is complete and has the element. done; mac-cu cannot check: no error, and nothing was \
            checked, because the browser does not allow JavaScript from Apple Events. The page was not ready after …: \
            an error with the last cause and the time that was really waited
            """)
    }

    private static let scriptEntry = Self.js.make("Run JavaScript in the page and give its value", [
        "javascript", "script", "evaluate", "code", "execute", "eval", "console", "query", "dom", "scroll", "options"
    ], [
        Parameter("code", .string, "The value of the last expression comes back as JSON", required: true)
    ], more: #","code":"document.title""#, engines: .init(
        "Nothing waits for a Promise, so await does not work and a Promise comes back as {}",
        both: "Use await for a Promise. Without it the answer is {}")).with { entry in
        entry.effect = Effect(changes: "whatever the code does to the page of the person")
    }
}
