// The `browser` tool of mac-cu 2.3.0: arguments, actions and result text.
// Moved from mac-pilot 6965390 mac-cu-src/Browser.swift (see THIRD_PARTY_NOTICES.md).
import ABCore
import Foundation
import HubCatalog

/// What a host such as the MCP server (BH-2) or the menu bar app (BH-5) adds around the tool.
/// BrowserKit itself asks for no permission and reads no window.
public protocol BrowserHost: AnyObject {
    /// Called before an engine is used. Throw to refuse.
    func approve(engine: String, bundleID: String?) throws
    func approve(browser: AppleBrowser) throws
    /// A line put before the result, such as the browser window's title, or nil.
    func windowLabel(pid: pid_t) -> String?
}
public extension BrowserHost {
    func approve(browser: AppleBrowser) throws {
        try approve(engine: "apple_events", bundleID: browser.bundleID)
    }
    func windowLabel(pid: pid_t) -> String? { nil }
}

/// A tool result: text, and a base64 JPEG for `screenshot`.
public struct BrowserResult: Equatable {
    public var text: String
    public var jpeg: String?
    var effect: String?
}

/// One owner's `browser` tool. It keeps the last page read per tab, so a repeated `page` returns only the changes.
public final class BrowserTool {
    let list: ToolList
    private let devTools: DevToolsEngines
    private let extensions: ExtensionEngines
    private let appleEvents: AppleEventsEngines
    private let hosted: [String: HostedEngine]
    private let requiresHost: Bool
    private weak var host: BrowserHost?
    var waitingForBrowser: (() -> Void)?
    private var pages: [String: BrowserPage] = [:]
    private var pageOrder: [String] = []
    private var lastPage: [String: String] = [:]
    /// Backend routes: the control generation and document of this caller's latest `page` read per engine and session. Element numbers are
    /// used only against that document, so a number read elsewhere or before a navigation is refused.
    private var readDocuments: [String: String] = [:]
    /// The temporary sessions that this caller knows about.
    private var toldTemporary: Set<String> = []

    func temporaryNote(_ engine: String, _ args: [String: Any]) -> String? {
        guard let browser = hosted[engine]?.temporaryBrowser(args), toldTemporary.insert(browser).inserted else {
            return nil
        }
        return TemporaryProfile.note
    }

    public convenience init(home: BrowserHome, hosted: [String: HostedEngine] = [:], host: BrowserHost? = nil, list: ToolList = .browserHub) {
        self.init(devTools: DevToolsEngines(home: home), extensions: ExtensionEngines(home: home), hosted: hosted, host: host, list: list)
    }

    public init(devTools: DevToolsEngines, extensions: ExtensionEngines,
                appleEvents: AppleEventsEngines = AppleEventsEngines(), hosted: [String: HostedEngine] = [:],
                host: BrowserHost? = nil, list: ToolList = .browserHub) {
        self.list = list
        self.devTools = devTools
        self.extensions = extensions
        self.appleEvents = appleEvents
        self.hosted = hosted
        requiresHost = host != nil
        self.host = host
    }

    func resetPages() {
        pages.removeAll()
        pageOrder.removeAll()
        lastPage.removeAll()
        readDocuments.removeAll()
    }

    /// The engine a daemon extension added under `name`, if any.
    public func hostedEngine(_ name: String) -> HostedEngine? { hosted[name] }

    func authorize(_ name: String, args: [String: Any]) throws -> AppleBrowser? {
        if !list.isOld, args.str("action") == "click" || args.str("action") == "fill" {
            if args["backend"] != nil, let route = hosted[name] {
                try checkScope(route, name, args)
            } else {
                try Self.checkRef(args.str("ref") ?? readDocuments[name], of: name)
            }
        }
        let browser = name == "apple_events" ? try AppleBrowser.resolve(args.str("browser")) : nil
        if requiresHost {
            guard let host else { throw BrowserError(.refused, "The browser approval host disconnected.") }
            if let browser {
                try host.approve(browser: browser)
            } else if name == "extension" || name == "devtools" {
                // Consent for the separate devtools Chrome must not open the person's own Chrome.
                try host.approve(engine: name, bundleID: name == "extension" ? "com.google.Chrome" : "mac-cu.devtools")
            }
        }
        return browser
    }

    static func checkRef(_ ref: String?, of engine: String) throws {
        guard let ref, ref.hasPrefix(engine + "/"), ref.count > engine.count + 1 else { throw stale }
    }

    private static func fillText(_ args: [String: Any]) throws -> String {
        guard let value = args.str("text") else {
            throw BrowserError(.invalidRequest, "Give fill a string in text. Use an empty string to clear the field.", code: "invalid_arguments")
        }
        return value
    }

    private func engine(_ name: String, action: String, browser: AppleBrowser?, profile: String? = nil,
                args: [String: Any] = [:]) throws -> BrowserEngine {
        if let hostedEngine = hosted[name] {
            return try hostedEngine.engine(action: action, args: args)
        }
        switch name {
        case "devtools":
            return try devTools.engine(action: action)
        case "apple_events":
            guard let browser else { throw BrowserError(.refused, "No approved browser.") }
            return appleEvents.engine(browser: browser)
        case "extension":
            return try extensions.engine(action: action, profile: profile, profileKey: list.isOld ? "profile" : "extension_profile")
        case "automated_chrome":
            throw BrowserError(.unsupported, "The automated_chrome engine runs in the BrowserHub daemon; call it through the daemon.")
        default: throw BrowserError(.invalidRequest, "engine is \"apple_events\", \"extension\", \"devtools\" or \"automated_chrome\".")
        }
    }

    private func pageResponse(_ engine: BrowserEngine, engineName: String, args: [String: Any]) throws -> String {
        // The numbers belong to the generation from before the read. A takeover during it makes them stale.
        let (page, lease) = try reading(engineName, args) { lease in
            (BrowserPage(try engine.pageData(textLimit: args.int("text_limit") ?? 4000)), lease)
        }
        guard let documentID = page.documentID else {
            if !list.isOld { throw Self.stale }
            return page.fullPage
        }
        if !list.isOld, args["backend"] == nil {
            let ref = engineName + "/" + documentID
            readDocuments[engineName] = ref
            return try pageText(page, engineName: engineName, args: args, documentID: documentID) + "\nref: " + ref
        }
        if let hostedEngine = hosted[engineName], args["backend"] != nil {
            let generation = lease?.generation ?? hostedEngine.generation(args)
            guard let ref = hostedEngine.pageRef(args, generation: generation, document: documentID) else {
                if !list.isOld { throw Self.stale }
                return try pageText(page, engineName: engineName, args: args, documentID: documentID)
            }
            readDocuments[engineName + "\n" + (args.str("session") ?? "default")] = (generation ?? "?") + "\n" + documentID
            return try pageText(page, engineName: engineName, args: args, documentID: documentID) + "\nref: " + ref
        }
        return try pageText(page, engineName: engineName, args: args, documentID: documentID)
    }

    /// Runs a read of page content. The answer goes out only when no person had the session meanwhile.
    private func reading<T>(_ engineName: String, _ args: [String: Any], sent: [String] = [],
                            _ read: (SessionLease?) throws -> T) throws -> T {
        guard let hostedEngine = hosted[engineName] else { return try read(nil) }
        func controlled(_ sent: [String]) -> BrowserError {
            BrowserError(.refused, "A person controls this session or had it during this call; page content is not shown. "
                + "Wait for the handback, then read the page again.", sent: sent, code: "human_required")
        }
        let before = try hostedEngine.lease(args)
        if before?.human == true { throw controlled([]) }
        let answer = Result { try read(before) }
        guard try hostedEngine.lease(args) == before else {
            // The engine refused before the dispatch, so nothing went out.
            if case let .failure(error as BrowserError) = answer, error.sent.isEmpty, !error.commandDispatched { throw controlled([]) }
            throw controlled(sent)
        }
        return try answer.get()
    }

    private func pageText(_ page: BrowserPage, engineName: String, args: [String: Any], documentID: String) throws -> String {
        let lastKey = engineName + "\n" + (args.str("browser") ?? "") + (args["backend"] != nil ? "\n" + (args.str("session") ?? "default") : "")
        let key = lastKey + "\n" + documentID
        let priorTab = lastPage[lastKey]
        let previous = pages.updateValue(page, forKey: key)
        lastPage[lastKey] = key
        pageOrder.removeAll { $0 == key }
        pageOrder.append(key)
        if pageOrder.count > 32 { pages.removeValue(forKey: pageOrder.removeFirst()) }
        guard args.str("tree") != "full", priorTab == key, let previous else { return page.fullPage }
        return page.compact(since: previous)
    }

    /// Runs one `browser` call with the mac-cu 2.3.0 arguments.
    public func call(_ input: [String: Any]) throws -> BrowserResult {
        let args = try BrowserCatalog.checked(input, on: list)
        let name = try resolvedEngineName(args)
        return try callApproved(args, name: name, browser: authorize(name, args: args))
    }

    func callApproved(_ args: [String: Any], name engineName: String, browser: AppleBrowser?) throws -> BrowserResult {
        // Extension tab selection and Chrome Apple Events act on the same active tab, also for a read. The Mac area
        // shares this section and takes it first, before the private section of its own extension.
        let bundle = engineName == "extension" ? "com.google.Chrome" : browser?.bundleID
        let shared = try bundle.map { try BrowserContext.current.take(.appSection($0), seconds: sectionWait) }
        defer { shared?.release() }
        let section = bundle.map { appleEvents.section(for: $0) }
        if let section, !section.try() {
            waitingForBrowser?()
            try enterSection(section)
        }
        defer { section?.unlock() }
        let owner = engineName == "devtools" ? devTools.section : engineName == "extension" ? extensions.section : nil
        if let owner { try enterSection(owner) }
        defer { owner?.unlock() }
        guard !requiresHost || host != nil else {
            throw BrowserError(.refused, "The browser approval host disconnected.")
        }
        guard let requestedAction = args.str("action") else { throw BrowserError(.invalidRequest, "browser needs \"action\".") }
        let action = requestedAction == "select" ? "select_tab" : requestedAction
        if let hostedEngine = hosted[engineName], let text = try hostedEngine.perform(action: action, args: args) {
            return BrowserResult(text: text, jpeg: nil)
        }
        if args["backend"] != nil {
            guard browserActions.contains(action) else { throw BrowserError(.invalidRequest, "Unknown browser action \"\(action)\".") }
            if list.isOld, action == "click" || action == "fill", let hostedEngine = hosted[engineName] { try checkScope(hostedEngine, engineName, args) }
        }
        let engine = try self.engine(engineName, action: action, browser: browser, profile: args.str("profile"), args: args)
        (engine as? CDPEngine)?.begin(list.isOld ? nil : action)
        let appleEngine = engine as? AppleEventsEngine
        _ = appleEngine?.takeRetryNote()
        appleEngine?.action = list.isOld ? nil : action
        defer {
            appleEngine?.action = nil
            (engine as? CDPEngine)?.expectedDocument = nil
            appleEngine?.expectedDocument = nil
        }
        let feedback = (engine as? CDPEngine)?.transport as? BrowserWindowFeedback
        func notices(sent: Bool) -> [String] {
            if sent && ["click", "fill", "key"].contains(action) { feedback?.settleInput() }
            return feedback?.takeDialogs() ?? []
        }
        do {
            var result = try run(action, args, engine, engineName, appleEngine)
            let notes = notices(sent: true)
            if !notes.isEmpty { result.text += "\n" + notes.joined(separator: "\n") }
            return result
        }
        catch let error as BrowserError {
            // A read sent again is told, also when the action failed later.
            var notes = notices(sent: !error.sent.isEmpty)
            if let note = appleEngine?.takeRetryNote() { notes.append(note) }
            var failure = named(error, action)
            for note in notes { failure = BrowserError(error.kind, failure.message + "\n" + note, sent: failure.sent, code: failure.code) }
            if !list.isOld, error.sent == [action], error.code == "action_failed", ["click", "key", "fill"].contains(action) {
                return BrowserResult(text: failure.message, effect: "sent")
            }
            throw failure
        }
    }

    private func run(_ action: String, _ args: [String: Any], _ engine: BrowserEngine, _ engineName: String, _ appleEngine: AppleEventsEngine?) throws -> BrowserResult {
        func req(_ k: String) throws -> String {
            if let v = args.str(k), !v.isEmpty { return v }
            throw BrowserError(.invalidRequest, "\(action) needs \"\(k)\".")
        }
        func idx() throws -> Int { guard let v = args.int("element") else { throw BrowserError(.invalidRequest, "\(action) needs \"element\" from the page action.") }; return v }
        let limit = args.int("limit") ?? 50
        var effect: String?
        var text: String, image: String?
        switch action {
        case "tabs": text = try engine.tabs()
        case "open", "navigate", "back", "forward", "reload":
            let url = action == "open" || action == "navigate" ? try req("url") : ""
            let navigation = try navigate(engine, action, url)
            text = navigation.text
            effect = navigation.effect
        case "select_tab": let t = try req("tab"); try engine.nav(action, t); text = "Selected tab \(t)."
        case "close_tab": let t = try req("tab"); try engine.nav(action, t); text = "Closed tab \(t)."
        case "js":
            let code = try req("code")
            text = json(try reading(engineName, args, sent: [action]) { _ in try engine.runJS(code) })
        case "page": text = try pageResponse(engine, engineName: engineName, args: args)
        case "click":
            let i = try idx()
            try checkDocument(engine, engineName, args)
            text = try engine.click(i)
        case "fill":
            let i = try idx()
            try checkDocument(engine, engineName, args)
            if let option = args.str("option") {
                if let cdp = engine as? CDPEngine, cdp.transport is BrowserWindowFeedback, let reason = try cdp.unseen() {
                    throw BrowserError(.refused, reason)
                }
                if let appleEngine { text = try appleEngine.choose(i, option) }
                else if let cdp = engine as? CDPEngine { text = try cdp.choose(i, option) }
                else { throw BrowserError(.unsupported, "This engine cannot select a menu option.") }
            } else { text = try engine.fill(i, Self.fillText(args)) }
        case "key":
            text = try press(req("key"), on: engine)
        case "wait":
            text = try reading(engineName, args) { _ in
                try waitForPage(engine, selector: args.str("selector"), seconds: args.dbl("seconds") ?? 10)
            }
            effect = text == "ready" ? "verified" : nil
        case "screenshot":
            guard let jpeg = try reading(engineName, args, { _ in try engine.screenshot() }) else { throw BrowserError(.browser, "No screenshot of the browser window.") }
            (image, text) = (jpeg, engine is AppleEventsEngine ? "Screenshot of the browser window." : "Screenshot of the page.")
        case "network":
            text = try reading(engineName, args) { _ in try engine.network(filter: args.str("filter"), limit: limit) }
        case "response_body":
            let id = try req("request_id")
            text = try reading(engineName, args) { _ in try engine.responseBody(id) }
        case "console": text = try reading(engineName, args) { _ in try engine.console(limit: limit) }
        case "cookies":
            // Backend routes never show cookie values to the agent.
            if !list.isOld, let appleEngine {
                text = try appleEngine.cookieNames()
            } else if args["backend"] != nil || !list.isOld {
                guard let cdp = engine as? CDPEngine else { throw BrowserError(.unsupported, "cookies are not available here.") }
                text = try reading(engineName, args) { _ in try cdp.cookieNames() }
            } else { text = try reading(engineName, args) { _ in try engine.cookies() } }
        case "quit": try engine.quit(); text = hosted[engineName]?.quitText(args) ?? "Closed the devtools Chrome."
        default: throw BrowserError(.invalidRequest, "Unknown browser action \"\(action)\".")
        }
        if args.bool("read") == true, ["click", "fill", "key", "navigate", "select_tab"].contains(action) {
            do { text += "\n\n" + (try pageResponse(engine, engineName: engineName, args: args)) }
            catch let error as BrowserError where error.code == "policy_blocked" {
                throw BrowserError(error.kind, text + "\n\n" + error.message, sent: [action], code: error.code)
            }
            catch { text += "\n\nPage read failed: " + ((error as? BrowserError)?.message ?? error.localizedDescription) }
        }
        if let note = appleEngine?.takeRetryNote() { text += "\n\n" + note }
        if let hostedEngine = hosted[engineName] {
            do { try hostedEngine.finished(action: action, args: args) }
            catch let error as BrowserError { throw BrowserError(error.kind, text + "\n\n" + error.message, sent: error.sent.isEmpty && BackendWrites.contains(action) && effect != "none" ? [action] : error.sent, code: error.code) }
            if action != "quit", let note = temporaryNote(engineName, args) {
                text = note + "\n" + text
            }
            if let label = hostedEngine.label(args) { text = label + "\n" + text }
        }
        if action != "quit", let pid = engine.pid, let label = host?.windowLabel(pid: pid) { text = label + "\n" + text }
        return BrowserResult(text: text, jpeg: image, effect: effect)
    }

    /// Backend routes: refuses, before an engine is made or a browser started, an element of a read that names another
    /// session or backend, or of a session this caller never read.
    private func checkScope(_ hostedEngine: HostedEngine, _ engineName: String, _ args: [String: Any]) throws {
        if args["ref"] != nil, args.str("ref") == nil { throw BrowserError(.invalidRequest, "ref must be a string.", code: "invalid_arguments") }
        if let ref = args.str("ref") { return try hostedEngine.checkRef(ref, generation: nil, document: nil, args: args) }
        guard readDocuments[engineName + "\n" + (args.str("session") ?? "default")] != nil else {
            throw BrowserError(.refused, "Read this session's page with the page action before you click or fill.", code: "stale_ref")
        }
    }

    private static let stale = BrowserError(.refused, "Read the current page again and use its ref.", code: "stale_ref")

    /// Backend routes: refuses, before any input, an element number of another session, another document or a read
    /// this caller did not make. A `ref` argument names the read; without one the caller's latest read counts.
    private func checkDocument(_ engine: BrowserEngine, _ engineName: String, _ args: [String: Any]) throws {
        if list.isOld && args["backend"] == nil { return }
        let current: String?
        if let apple = engine as? AppleEventsEngine {
            current = try apple.currentDocument()
        } else {
            current = try engine.evaluate(currentDocumentScript) as? String
        }
        guard let current else {
            throw BrowserError(.refused, "This tab has no current page read; nothing was sent. Read the page again.", code: "stale_ref")
        }
        if !list.isOld {
            (engine as? CDPEngine)?.expectedDocument = current
            (engine as? AppleEventsEngine)?.expectedDocument = current
        }
        guard let hostedEngine = hosted[engineName], args["backend"] != nil else {
            guard (args.str("ref") ?? readDocuments[engineName]) == engineName + "/" + current else { throw Self.stale }
            return
        }
        // Read after the page check: a takeover and handback with the page unchanged still makes earlier reads stale.
        let generation = hostedEngine.generation(args)
        if let ref = args.str("ref") { return try hostedEngine.checkRef(ref, generation: generation ?? "?", document: current, args: args) }
        guard let read = readDocuments[engineName + "\n" + (args.str("session") ?? "default")] else {
            throw BrowserError(.refused, "Read this session's page with the page action before you click or fill.", code: "stale_ref")
        }
        guard let generation, read == generation + "\n" + current else {
            throw BrowserError(.refused, "The page changed since your last page read; nothing was sent. Read the page again.", code: "stale_ref")
        }
    }
}