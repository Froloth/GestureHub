#if canImport(HubCatalog)
import HubCatalog
#endif

/// The actions of the tool `browser` that only the name `mac-cu` serves.
enum MacBrowserAction: String, CaseIterable, Sendable {
    case tabs
    case open
    case navigate
    case selectTab = "select_tab"
    case closeTab = "close_tab"
    case back
    case forward
    case reload
    case page
    case click
    case fill
    case key
    case wait
    case js
    case screenshot
    case network
    case responseBody = "response_body"
    case console
    case cookies
    case quit

    /// The tool has a name of its own in the catalog: other lists have a tool `browser` with other engines.
    static let tool = "mac-cu browser"

    var entry: Entry {
        switch self {
        case .tabs, .open, .navigate, .selectTab, .closeTab, .back, .forward, .reload, .quit: tabEntry
        case .page, .click, .fill, .key, .wait, .js: pageEntry
        case .screenshot, .network, .responseBody, .console, .cookies: recordEntry
        }
    }

    /// What the tool says of an engine without the action. Nil: each engine has it.
    var otherEngine: String? {
        switch self {
        case .key: OtherEngine.key
        case .responseBody: OtherEngine.responseBody
        case .quit: OtherEngine.quit
        default: nil
        }
    }

    /// What differs between the engines, in the order of `MacBrowserEngine`. An engine without a text cannot do the
    /// action.
    struct Engines {
        var apple: String?
        var ext: String?
        var devtools: String?
        /// Whether the action runs a script in the page.
        var isScript = true
        /// Whether the action takes the ID of a tab. Its form is that of the engine.
        var hasTab = false
        var appleNeeds: [Requirement] = []
        /// Whether the action asks a browser something with apple_events.
        var sendsEvents = true

        init(_ apple: String?, _ ext: String?, _ devtools: String?, isScript: Bool = true,
             hasTab: Bool = false, appleNeeds: [Requirement] = []) {
            (self.apple, self.ext, self.devtools) = (apple, ext, devtools)
            (self.isScript, self.hasTab, self.appleNeeds) = (isScript, hasTab, appleNeeds)
        }

        /// The same for extension and devtools.
        init(_ apple: String?, both: String, isScript: Bool = true, hasTab: Bool = false,
             appleNeeds: [Requirement] = []) {
            self.init(apple, both, both, isScript: isScript, hasTab: hasTab, appleNeeds: appleNeeds)
        }

        static let same = Self("", both: "")

        func variants(namesTab: (MacBrowserEngine) -> Bool) -> [Variant] {
            zip(MacBrowserEngine.allCases, [apple, ext, devtools]).compactMap { engine, text in
                text.map {
                    engine.variant($0, needsScript: isScript, engine == .appleEvents ? appleNeeds : [], tab: hasTab,
                                   namesTab: namesTab(engine), sendsEvents: sendsEvents)
                }
            }
        }
    }

    /// `more`: the rest of the example, such as `,"element":3`.
    func make(_ purpose: String, _ keywords: [String], _ fields: [Parameter] = [], more: String = "",
              engines: Engines = .same) -> Entry {
        // The picture of the window asks the browser nothing, so it does not know the tab.
        let variants = engines.variants { engine in
            self != .tabs && self != .quit && (self != .screenshot || engine != .appleEvents)
        }
        let fallback: Constant? = engines.apple == nil ? nil : "apple_events"
        let selector = Parameter.selector("engine", default: fallback)
        return Entry(Self.tool, rawValue, purpose, Shape(fields + [Self.queue], by: selector, variants)).with { entry in
            entry.lists = [.macCU]
            entry.old = [OldName("browser", rawValue, on: [.macCU])]
            entry.keywords = ["browser", "chrome", "web"] + keywords
            entry.needs = [MacTool.accessibility]
            entry.errors = Self.errors
            if !browserReads.contains(rawValue) { entry.errors.append(Self.ownFocus) }
            if engines.apple != nil {
                entry.errors.append(MacTool.failure(.protectedSurface, """
                    browser names the app that runs the Mac tools, or a security surface of macOS
                    """))
            }
            entry.examples = variants.map { variant in
                let id = engines.hasTab ? MacBrowserEngine(rawValue: variant.value.name)?.tabExample : nil
                let tab = id.map { ",\"tab\":\($0)" } ?? ""
                return "{\"action\":\"\(rawValue)\",\"engine\":\"\(variant.value.name)\"\(tab)\(more)}"
            }
        }
    }

    private static let errors = [
        MacTool.failure(.accessibility, "the permission Accessibility is missing"),
        MacTool.failure(.approvalDenied, "the person did not allow the browser"),
        MacTool.failure(.approvalTimeout, "nobody answered the question for \(MacLimits.approvalSeconds) s"),
        MacTool.failure(.resourceBusy, "another session uses the browser, or a script still runs in it")
    ]

    /// MCPHandler.swift. For another session the call waits in the queue before it.
    private static let ownFocus = Failure("unknown", """
        Desktop focus is held: your own foreground chain of act, or a popover of a status item that act opened, holds \
        it. Then every change in a browser is refused at once
        """, cure: "End your chain with act end true, or close the popover, then call again")

    private static let queue = MacTool.queue(MacLimits.queueDefault, """
        How long to wait when another session holds the browser or the desktop focus
        """)

    // MARK: Fields that several actions have

    static let url = Parameter("url", .string, "Whole address with https://", required: true)

    static let element = MacTool.element("Its number from the latest browser page")

    static let textLimit = Parameter("text_limit", .integer(0...MacLimits.open), """
        How much text of the page to give; an emoji can count as two or more
        """).with { field in
            field.unit = "characters"
            field.fallback = .integer(MacLimits.pageText)
        }

    static let tree = Parameter("tree", .choice(["delta", "full"]), """
        delta gives only what changed since your last page, when that is little
        """)
        .with { $0.fallback = "delta" }

    /// The page after an action. The code reads the other two only with `read`.
    static let reading = [
        Parameter("read", .boolean, """
            Adds the page after the action. When only that fails, the answer says Page read failed
            """).with { $0.fallback = false }
    ] + [textLimit, tree].map { field in field.with { $0.needs = [Rule("read", is: true)] } }

    static let limit = Parameter("limit", .integer(MacLimits.rows), """
        How many of the newest rows. The newest is the last one
        """).with { field in
        field.fallback = .integer(MacLimits.rowsDefault)
    }
}
