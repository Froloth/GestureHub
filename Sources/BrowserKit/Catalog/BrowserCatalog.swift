import ABCore
import Foundation
import HubCatalog

/// Build only when help or routing asks. Importing the catalog must not inspect a session or launch a browser.
public enum BrowserCatalog {
    public static let summary = "Choose an engine. Read tabs, then page. Use its ref and numbers. "
        + "With webkit call open before tabs. "
        + "Use command with chromium for snapshot refs, waits, downloads and emulation."

    static let routed = BackendKind.allCases.map(\.rawValue)
    static let engines = routed + ["automated_chrome", "devtools", "extension", "apple_events"]
    package static let chromium = Choice("chromium", old: ["automated_chrome"])
    package static let session = Parameter(
        "session", .limited(bytes: SessionID.maxLength),
        "ASCII letters, digits, dot, underscore or hyphen. No leading dot.").with { value in
            value.fallback = "default"
            value.command = [.option("--session")]
    }
    static let queue = Parameter(
        "queue_seconds", .number(0...120),
        "Maximum wait for another writer. This is separate from the page timeout.").with { value in
            value.fallback = 15
            value.unit = "seconds"
            value.old = ["wait"]
            value.command = [.option("--wait")]
    }
    static let profile = Parameter(
        "profile", .limited(bytes: 32),
        "private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, "
            + "never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. "
            + "An open session keeps its profile, even a temporary one.").with { value in
                value.command = [.option("--profile")]
    }
    static let presentation = Parameter(
        "presentation", .cases(of: Presentation.self),
        "Offscreen when first opened unless visible is requested. Omit to keep an existing mode. "
            + "Quit before changing mode or profile.").with { $0.command = [.option("--presentation")] }

    package static let actions: [Entry] = BrowserOperation.all.filter { !$0.oldOnly }.map(\.current)
        + legacyActions
    package static let legacyActions: [Entry] = BrowserOperation.all.map(\.legacy)
}

struct BrowserOperation: Sendable {
    let action: String
    let purpose: String
    let proof: String
    let caution: String
    let words: [String]

    init(_ name: String, _ purpose: String, _ proof: String, _ caution: String, _ words: [String] = []) {
        action = name
        self.purpose = purpose
        self.proof = proof
        self.caution = caution
        self.words = words
    }

    var oldOnly: Bool { ["capabilities", "console"].contains(action) }
    var writing: Bool { BackendActions.writes.contains(action) }
    var readsPage: Bool { ["click", "fill", "key", "navigate", "select_tab"].contains(action) }
    var element: Bool { ["click", "fill"].contains(action) }

    static let all = navigation + input + observation

    private static let navigation = [
        Self("tabs", "List browser windows and tabs with their IDs.", "Reported titles, URLs and selection.",
             "IDs and selection can change. List again before switching or closing.",
             ["active tab", "list browser tabs", "find tabs"]),
        Self("open", "Open a URL in a new tab and wait for readiness.", "The navigation was requested.",
             "A ready document can still be loading application data. Check tabs and page.",
             ["new browser tab", "separate browser", "private window", "incognito", "temporary profile", "persistent profile",
              "keep sign-in"]),
        Self("navigate", "Load a URL in the current tab.", "The engine accepted the request.",
             "Form edits may be lost. Read the destination to check redirects.", ["visit website", "same tab", "go to URL", "open link", "load page"]),
        Self("select_tab", "Switch to the tab whose ID from tabs you give as tab.", "Tab selection returned.",
             "The tab can move or disappear. Use page for fresh numbers.",
             ["activate tab", "change tab", "switch tabs", "tab switcher", "select by ID"]),
        Self("close_tab", "Close the specified tab.", "The close command returned.",
             "A site may ask for confirmation. Check the remaining tabs.", ["remove tab", "discard tab", "close tab by ID", "close current tab", "close popup"]),
        Self("back", "Go to the previous history entry.", "The history request returned.",
             "On apple_events at the beginning, readiness alone does not prove movement.", ["history previous", "go back", "previous page", "undo navigation", "last URL"]),
        Self("forward", "Go to the next history entry.", "The history request returned.",
             "On apple_events at the end, readiness alone does not prove movement.", ["history next", "next page", "go forward", "redo navigation", "next URL"]),
        Self("reload", "Reload the selected page.", "The request returned.",
             "A ready document can still be fetching data. Unsaved changes may be lost.", ["refresh", "load again", "refresh website", "page refresh", "reload tab"]),
        Self("quit", "Close an owned browser or session.", "The close operation returned.",
             "Named profiles persist. Temporary storage and unsent edits can be lost.",
             ["close browser session", "kill the browser", "quit browser", "end session", "stop browser"])
    ]

    private static let input = [
        Self("click", "Click the center of a numbered page element.", "Pointer input was sent after hit testing.",
             "Hover can change the target. A link may open another tab. Check tabs and page before retrying.",
             ["press button", "click by number", "covered element"]),
        Self("fill", "Replace a numbered text field. Explicit empty text clears it.",
             "The engine sent selection and replacement input.",
             "Check the resulting value. A missing number is refused. Use click and key on menus.",
             ["enter text", "clear field", "replace form input"]),
        Self("key", "Send one keystroke or shortcut to the focused control.", "Key events were dispatched.",
             "Focus and page response need checking.", ["keyboard shortcut", "press enter", "function key"]),
        Self("wait", "Wait for document.readyState complete and optionally a CSS match.",
             "A selector matches an existing node even when hidden.",
             "Invalid selectors stop the wait. Unsupported checks may return done. A timeout reports elapsed time.",
             ["wait page load", "CSS selector", "ready"]),
        Self("js", "Evaluate JavaScript in the selected tab.", "Returns a JSON rendering of the result.",
             "It may change the DOM or send requests. The result can include secrets.",
             ["run script", "isolated world", "page variables", "local storage", "localStorage", "sessionStorage"])
    ]

    private static let observation = [
        Self("page", "Read numbered elements and visible page text.", "Numbers identify elements in this document.",
             "Values are hidden for password fields at the time of the read. A delta may omit unchanged text. Numbers can exceed "
                + "the count shown. Read again after navigation.",
             ["DOM", "read web page", "element numbers", "page ref", "iframe"]),
        Self("screenshot", "Capture a JPEG of the browser view.", "An image of the view at capture time.",
             "Only the visible area is captured.",
             ["browser image", "screen capture", "jpeg"]),
        Self("network", "List recent network requests, newest matches last.", "Retained requests or performance rows.",
             "Early, dropped or cached requests may be absent. Full URLs can expose tokens. "
                + "Filter before applying the limit.",
             ["HTTP requests", "network traffic", "filter URL", "API calls", "XHR", "fetch", "status codes",
              "why did request fail", "headers"]),
        Self("response_body", "Read one retained network response by request ID.",
             "At most the first 20000 characters, or an estimated size for a binary response.",
             "May contain secrets. A size gives no bytes.",
             ["HTTP response content", "binary body", "JSON returned by an API request", "JSON answer", "payload", "XHR", "fetch"]),
        Self("cookies", "Inspect cookies of the selected page.", "Only cookies visible to this engine.",
             "A name does not prove the user is signed in.", ["session cookies", "cookie names", "HttpOnly"]),
        Self("control", "Check who controls a browser session.", "The current control state.",
             "Ownership can change immediately. Only a person can take or release control, "
                + "in the browser window of GestureHub or in a terminal.",
             ["who controls the browser session", "human takeover status", "handback", "agent control", "human owner"]),
        Self("capabilities", "Read the old backend capability table.", "The build declares these features.",
             "Installation and availability differ. Check with tabs, or open on webkit."),
        Self("console", "Always refuses; for Chromium run browserctl console capture on, reload the page, then "
                + "browserctl console list.", "Nothing. No engine runs it.",
             "For signed-in Chrome tabs, mac-cu browser console with engine extension reads from its first call. "
                + "Pages can detect it.")
    ]
}
