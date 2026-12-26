import AppKit
import HubCatalog
import Synchronization

/// What the entries of the browser need. The live state knows each of them. Another one is unknown, never a guess.
package enum BrowserNeed {
    package static let chromium = Requirement.state("pinned Chromium executable")
    package static let anyChrome = Requirement.state("Chrome, Chromium, Edge or a pinned Chromium")
    package static let session = Requirement.state("open session")
    package static let visible = Requirement.state("visible page")
    package static let control = Requirement.state("agent control, re-read page after handback")
    static let chrome = Requirement.state("Google Chrome installed")
    static let connected = Requirement.state("connected extension and native host")
    static let automation = Requirement.permission("Automation for the chosen application")
    static let script = Requirement.state("JavaScript from Apple Events allowed in the browser")
    static let accessibility = Requirement.permission("Accessibility")
    static let recording = Requirement.permission("Screen Recording")
    static let uncovered = Requirement.state("uncovered browser window")
    /// The same two for a call that can choose a menu option by script instead.
    static let typing = Requirement.permission("Accessibility, except with option")
    static let typingWindow = Requirement.state("uncovered browser window, except with option")
    static let shown = Requirement.state("window and tab shown")

    /// The words of the Mac tools: the same person answers the same question there, once for both.
    package static let approvals = [
        "apple_events": Requirement.approval("the person allows the browser once for each session, or for always"),
        "extension": .approval("the person allows Google Chrome once for each session, or for always"),
        "devtools": .approval("the person allows Google Chrome (devtools) once for each session, or for always")
    ]
}

/// What the live states of `help` read. Nothing here asks the person, starts a browser or a service, or waits in a
/// queue. nil: this process cannot know it, or the answer did not come in time.
package struct BrowserProbe: Sendable {
    package struct Refusal: Error, Equatable, Sendable {
        let reason: String
        let cure: String
        package init(_ reason: String, cure: String) { (self.reason, self.cure) = (reason, cure) }
    }

    package struct Extension: Sendable {
        let id: String
        let isCompatible: Bool
        package init(id: String, compatible: Bool) { (self.id, isCompatible) = (id, compatible) }
    }

    /// The Chrome that a new session would start. An installed one is not pinned.
    package struct Executable: Sendable {
        let path: String
        let isPinned: Bool
        package init(_ path: String, isPinned: Bool) { (self.path, self.isPinned) = (path, isPinned) }
    }

    /// Why no call starts Chromium, and why no call starts any Chrome for `automated_chrome`.
    package var pinned: @Sendable () -> Result<Void, Refusal> = { .success(()) }
    package var anyChrome: @Sendable () -> Result<Void, Refusal> = { .success(()) }
    /// Why each call for a Chromium of this client is refused, also one that starts none.
    package var pin: @Sendable () -> Refusal? = { nil }
    /// The sessions of both backends, also those whose browser crashed. Empty without a running service.
    package var sessions: @Sendable () -> [BackendSessionRow]? = { nil }
    package var extensions: @Sendable () -> [Extension]? = { nil }
    package var hasChrome: @Sendable () -> Bool = { false }
    /// The answer of macOS for Google Chrome, the default browser.
    package var automation: @Sendable () -> Int32? = { nil }
    package var hasAccessibility: @Sendable () -> Bool? = { nil }
    package var hasScreen: @Sendable () -> Bool? = { nil }
    /// Why this service lets no real mouse or key event out.
    package var input: Refusal?
    /// What stands between the caller and the service.
    package var service: @Sendable () -> LiveState = { .available }

    package init() {}

    package static let findsChrome: @Sendable () -> Bool = {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil
    }

    /// Looks once for each question, so a Chromium installed a moment ago counts.
    package mutating func start(_ locate: @escaping @Sendable () -> Result<Executable, Refusal>) {
        anyChrome = { locate().map { _ in } }
        pinned = {
            locate().flatMap { found in
                found.isPinned ? .success(()) : .failure(Refusal(
                    "no pinned Chromium is installed, and \(Names.some([found.path])) is a browser of the person",
                    cure: "The person runs browserctl install, or sets a pin"
                ))
            }
        }
    }
}

/// One question to another program, an actor or the main thread. Nobody waits longer than 0.3 s. A question has one
/// thread for all who share this: the next one waits for its turn, or gives up at once when the last one is overdue.
package final class Patience: Sendable {
    private struct Turn: Sendable {
        let done = DispatchGroup()
        let end: DispatchTime
    }

    private let turns = Mutex<[String: Turn]>([:])
    private let limit: DispatchTimeInterval

    package init(limit: DispatchTimeInterval = .milliseconds(300)) { self.limit = limit }

    package func ask<Answer: Sendable>(_ name: String, _ question: @escaping @Sendable () -> Answer?) -> Answer? {
        let mine = Turn(end: .now() + limit), answer = Late<Answer>()
        mine.done.enter()
        while let other = turns.withLock({ turns -> Turn? in
            if let other = turns[name] { return other }
            turns[name] = mine
            return nil
        }) {
            guard other.done.wait(timeout: min(mine.end, other.end)) == .success else {
                mine.done.leave()
                return nil
            }
        }
        Thread.detachNewThread { [self] in
            let found = question()
            answer.value.withLock { $0 = found }
            turns.withLock { $0[name] = nil }
            mine.done.leave()
        }
        guard mine.done.wait(timeout: mine.end) == .success else { return nil }
        return answer.value.withLock { $0 }
    }

    private final class Late<Answer: Sendable>: Sendable {
        let value = Mutex<Answer?>(nil)
    }
}

/// Whether the browser tool can do now what an entry needs.
package struct BrowserState: Sendable {
    private let probe: BrowserProbe
    private let list: ToolList
    /// Only the new list asks the person for a browser.
    private let approval: @Sendable (Requirement) -> LiveState

    package init(_ probe: BrowserProbe, on list: ToolList,
                 approval: @escaping @Sendable (Requirement) -> LiveState = { _ in .unknown }) {
        self.probe = probe
        self.list = list
        self.approval = approval
    }

    private enum Finding {
        case missing(String, cure: String)
        /// Some calls work, and others not.
        case limit(String)
        /// The first use decides.
        case asked(String)
    }

    package func live(_ needs: [Requirement]) -> LiveState {
        guard case let .engine(engines)? = needs.first(where: { if case .engine = $0 { true } else { false } }),
              let engine = engines.first else { return .unknown }
        // Without the service nothing else counts.
        let service = probe.service()
        if case .unavailable = service { return service }
        if ["chromium", "automated_chrome"].contains(engine), let refusal = probe.pin() {
            return .unavailable(reason: refusal.reason, cure: refusal.cure)
        }
        // One look for all needs of a call.
        let rows = Lazy { probe.sessions() }
        var found: [Finding] = []
        for need in needs {
            guard let own = findings(need, engine, rows) else { return .unknown }
            found += own
        }
        if needs.contains(BrowserNeed.chromium) {
            found += crashed(rows.rows, isQuit: needs.contains(BrowserNeed.session))
        }
        found += Self.findings(of: service, or: "only a call shows whether the browser service runs")
        for case let .missing(reason, cure) in found { return .unavailable(reason: reason, cure: cure) }
        var limits: [String] = [], questions: [String] = []
        for case let .limit(text) in found where !limits.contains(text) { limits.append(text) }
        for case let .asked(text) in found where !questions.contains(text) { questions.append(text) }
        let text = (limits + questions).joined(separator: ". ")
        if text.isEmpty { return .available }
        return limits.isEmpty ? .open(text) : .partly(text)
    }

    private final class Lazy {
        private let read: () -> [BackendSessionRow]?
        private(set) lazy var rows = read()
        init(_ read: @escaping () -> [BackendSessionRow]?) { self.read = read }
    }

    private static func findings(of state: LiveState, or unknown: String) -> [Finding] {
        switch state {
        case .available: []
        case .partly(let text): [.limit(text)]
        case .open(let text): [.asked(text)]
        case let .unavailable(reason, cure): [.missing(reason, cure: cure)]
        case .unknown: [.asked(unknown)]
        }
    }

    /// nil: nobody knows this need.
    private func findings(_ need: Requirement, _ engine: String, _ sessions: Lazy) -> [Finding]? {
        switch need {
        case .engine: []
        case .approval: BrowserNeed.approvals.values.contains(need)
            ? Self.findings(of: approval(need), or: "the person is asked for the browser at its first use") : nil
        case BrowserNeed.chromium: Self.findings(of: probe.pinned())
        case BrowserNeed.anyChrome: Self.findings(of: probe.anyChrome())
        case BrowserNeed.chrome: probe.hasChrome() ? [] : [
            .missing("Google Chrome is not installed", cure: "Install Google Chrome for this engine. Chromium opens a separate browser")
        ]
        case BrowserNeed.connected: extensions
        case BrowserNeed.automation: automation
        case BrowserNeed.script: [.asked("the browser must allow JavaScript from Apple Events, which only a call shows")]
        case BrowserNeed.accessibility: permission("Accessibility", probe.hasAccessibility())
        case BrowserNeed.recording: permission("Screen Recording", probe.hasScreen())
        case BrowserNeed.uncovered: (probe.input.map { [.missing($0.reason, cure: $0.cure)] } ?? []) + [Self.covered]
        case BrowserNeed.typing: permission("Accessibility", probe.hasAccessibility()).map(Self.onlyWithOption)
        case BrowserNeed.typingWindow:
            (probe.input.map { [Self.onlyWithOption(.missing($0.reason, cure: $0.cure))] } ?? []) + [Self.covered]
        case BrowserNeed.shown: [.asked("the call checks that the window and the tab are shown")]
        case BrowserNeed.session: open(engine, sessions.rows)
        case BrowserNeed.control: held(engine, sessions.rows)
        case BrowserNeed.visible: visible(sessions.rows)
        default: nil
        }
    }

    private static let covered = Finding.asked("the call checks that the window of the page is not covered")

    private static func onlyWithOption(_ finding: Finding) -> Finding {
        guard case let .missing(reason, cure) = finding else { return finding }
        return .limit("only with option, because \(reason). \(cure)")
    }

    private static func findings(of start: Result<Void, BrowserProbe.Refusal>) -> [Finding] {
        guard case .failure(let refusal) = start else { return [] }
        return [.missing(refusal.reason, cure: refusal.cure)]
    }

    // MARK: Sessions

    private static let silent = Finding.asked("the browser service did not say which sessions are open")

    private func own(_ engine: String, _ rows: [BackendSessionRow]) -> [BackendSessionRow] {
        rows.filter { $0.backend == (engine == "automated_chrome" ? "chromium" : engine) }
    }

    private static func names(_ rows: [BackendSessionRow]) -> String {
        Names.some(rows.map(\.session))
    }

    private func open(_ engine: String, _ rows: [BackendSessionRow]?) -> [Finding] {
        guard let rows else { return [Self.silent] }
        let own = own(engine, rows)
        guard !own.isEmpty else {
            let start = engine == "webkit" ? "open starts one" : "tabs or open starts one"
            return [.missing("no \(engine) session is open", cure: "browser " + start)]
        }
        return [.limit("only for an open session: \(Self.names(own))")]
    }

    private func held(_ engine: String, _ rows: [BackendSessionRow]?) -> [Finding] {
        guard let rows else { return [Self.silent] }
        let held = own(engine, rows).filter { $0.person != nil && !$0.isCrashed }
        return held.isEmpty ? [] : [.limit("a person controls session \(Self.names(held)), so there the call is refused until "
            + "the handback")]
    }

    /// The pinned route refuses each call of such a session until a quit. On the old lists it refuses that quit too.
    private func crashed(_ rows: [BackendSessionRow]?, isQuit: Bool) -> [Finding] {
        guard let rows else { return [Self.silent] }
        let crashed = own("chromium", rows).filter(\.isCrashed)
        guard !crashed.isEmpty, list.isOld || !isQuit else { return [] }
        return [.limit("the browser of session \(Self.names(crashed)) crashed, so there the call is refused until "
            + "browser quit with engine \(list.isOld ? "automated_chrome" : "chromium")")]
    }

    private func visible(_ rows: [BackendSessionRow]?) -> [Finding] {
        guard let rows else { return [Self.silent] }
        let hidden = own("webkit", rows).filter { !$0.detail.hasPrefix("visible") }
        let covered = Finding.asked("a new session needs presentation visible, and a covered window refuses the input")
        return (hidden.isEmpty ? [] : [.limit("session \(Self.names(hidden)) is offscreen and refuses it. Quit it, or use "
            + "another session with presentation visible")]) + [covered]
    }

    // MARK: The browser of the person

    private var extensions: [Finding] {
        guard let all = probe.extensions() else { return [.asked("the extension did not answer in time")] }
        let usable = all.filter(\.isCompatible).map(\.id)
        if usable.count == 1, all.count == 1 { return [] }
        if all.isEmpty {
            return [.missing("no BrowserHub extension is connected", cure: "The person opens Google Chrome with the "
                + "extension turned on in chrome://extensions. scripts/install-extension.sh prepares its folder")]
        }
        if usable.isEmpty {
            return [.missing("the connected extension belongs to another installation of BrowserHub",
                             cure: "The person reloads the extension in chrome://extensions")]
        }
        let key = list.isOld ? "profile" : "extension_profile"
        return [.limit("only with \(key), one of \(Names.some(usable))")]
    }

    private var automation: [Finding] {
        let name = "Google Chrome, the default browser"
        switch probe.automation() {
        case 0: return []
        case Int32(errAEEventNotPermitted): return [.missing(
            "the person did not allow GestureHub to control \(name)",
            cure: "The person turns Google Chrome on under GestureHub in System Settings, Privacy & Security, Automation. "
                + "Another browser has a permission of its own"
        )]
        case Int32(errAEEventWouldRequireUserConsent): return [.asked("macOS asks the person once for \(name)")]
        case nil: return [.asked("only the running browser service knows whether macOS lets it control \(name). "
            + "Otherwise macOS asks the person once")]
        case Int32(procNotFound): return [.asked("\(name), is not open. macOS can ask the person for it once")]
        default: return [.asked("only a call shows whether macOS lets GestureHub control \(name)")]
        }
    }

    private func permission(_ name: String, _ isGranted: Bool?) -> [Finding] {
        switch isGranted {
        case true?: []
        case false?: [.missing("the permission \(name) is missing", cure: "The person turns GestureHub on in System Settings, "
            + "Privacy & Security, \(name)")]
        case nil: [.asked("only the running browser service knows whether it has the permission \(name)")]
        }
    }
}
