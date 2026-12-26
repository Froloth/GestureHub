#if canImport(HubCatalog)
import HubCatalog
#endif

/// The engines of the browser tool of `mac-cu`. Each one is a path of a call with its own conditions.
enum MacBrowserEngine: String, CaseIterable, Sendable {
    case appleEvents = "apple_events"
    case `extension`
    case devtools

    /// What the page does in this engine, after what the engine is.
    func variant(_ own: String, needsScript: Bool, _ more: [Requirement], tab: Bool = false,
                 namesTab: Bool = true, sendsEvents: Bool = true) -> Variant {
        let used = namesTab ? "The answer ends with Tab: and the ID of the tab that it used" : ""
        let text = [place, used, own].filter { !$0.isEmpty }.joined(separator: ". ")
        return Variant(Choice(rawValue), text, (tab ? [self.tab] : []) + fields).with { variant in
            variant.needs = needs.filter { sendsEvents || $0 != Self.automation } + (needsScript && self == .appleEvents ? [Self.script] : []) + more
        }
    }

    private var place: String {
        switch self {
        case .appleEvents: "The browser of the person, in the tab that its front window shows"
        case .extension: """
            The Chrome of the person with its sign-ins, in the tab of the last open or select_tab. Without one it is \
            the tab that was shown at the first call, also after the person shows another. All sessions share that \
            tab. Chrome shows a debugging bar. When the person presses Cancel on it, stop and tell the person: every \
            action in that tab is an error until the extension is loaded again. Only tabs, open, select_tab and \
            close_tab still work. The calls stay on that tab until open or select_tab. The first call after an update \
            of GestureHub can fail once; within a minute Chrome starts the new connection
            """
        case .devtools: """
            A separate Chrome of mac-cu without the sign-ins of the person. The first call starts it. All sessions \
            share it and its tab
            """
        }
    }

    /// A number of JSON loses the last 0 of 1.10, so window.tab is a text.
    private var tab: Parameter {
        switch self {
        case .appleEvents: Parameter("tab", .string, """
            The ID that browser tabs gives, window.tab as a text: "1.2" is the second tab of the front window
            """, required: true)
        case .extension: Parameter("tab", .union([.integer, .string]), """
            The number that browser tabs gives
            """, required: true)
        case .devtools: Parameter("tab", .union([.string, .integer]), """
            The long text that browser tabs gives
            """, required: true)
        }
    }

    /// An ID as `browser tabs` gives it, in JSON.
    var tabExample: String {
        switch self {
        case .appleEvents: #""1.2""#
        case .extension: "123456789"
        case .devtools: #""6F1B2C""#
        }
    }

    /// Whether the text is two whole positive numbers with one point between them.
    static func isWindowTab(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { part in
            part.allSatisfy { $0.isASCII && $0.isNumber } && Int(part).map { $0 > 0 } == true
        }
    }

    static let script = Requirement.state("""
        the browser allows JavaScript from Apple Events. The person turns it on: in Chrome View > Developer, in Safari \
        Develop after Settings > Advanced > Show features for web developers
        """)

    static let automation = Requirement.permission("Automation of that browser, which macOS asks for once")
    static let loaded = Requirement.state("""
        the mac-cu extension is in that Chrome. The person loads it once in chrome://extensions
        """)
    static let installed = Requirement.state("Google Chrome is installed")

    var approval: Requirement {
        switch self {
        case .appleEvents: .approval("the person allows the browser once for each session, or for always")
        case .extension: .approval("the person allows Google Chrome once for each session, or for always")
        case .devtools: .approval("the person allows Google Chrome (devtools) once for each session, or for always")
        }
    }

    private var needs: [Requirement] {
        switch self {
        case .appleEvents: [approval, Self.automation]
        case .extension: [approval, Self.loaded]
        case .devtools: [approval, Self.installed]
        }
    }

    private var fields: [Parameter] {
        switch self {
        case .appleEvents: [
            Parameter("browser", .string, """
                Name or bundle identifier: Safari, or a browser of the Chrome family. Firefox does not work. It is \
                started when it is not running
                """).with { $0.fallback = "com.google.Chrome" }
        ]
        case .extension: [
            Parameter("profile", .string, """
                The ID of one Chrome profile. Needed only when the extension runs in several; the error then lists the \
                IDs
                """)
        ]
        case .devtools: []
        }
    }
}
