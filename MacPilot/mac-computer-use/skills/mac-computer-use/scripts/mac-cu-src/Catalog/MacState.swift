import AppKit
#if canImport(HubCatalog)
import HubCatalog
#endif
#if canImport(HubCore)
import HubCore
#endif

/// What the live states of `help` read from this Mac. Nothing here asks the person, opens an app, sends an event or
/// waits in a queue. A test puts its own answers in place of each one.
struct MacProbe: @unchecked Sendable {
    typealias App = (name: String, bundleID: String?, pid: pid_t)

    var hasAccessibility = { PermissionGate.shared.accessibilityGranted }
    var hasScreen = { PermissionGate.shared.screenRecordingGranted }
    /// System Settings opens only at the first question of the process.
    var wasAsked: (PermissionGate.Kind) -> Bool = { PermissionGate.shared.count($0) > 0 }
    var automation: (String) -> Int32 = PermissionGate.shared.automationStatus
    /// The apps that are always allowed.
    var allowed: () -> Set<String> = ReadEnvironment().allowed
    var front: () -> App? = {
        NSWorkspace.shared.frontmostApplication.map { ($0.localizedName ?? "?", $0.bundleIdentifier, $0.processIdentifier) }
    }
    var hasSheet: (pid_t) -> Bool = { frontSheetAsksForSecret($0) }
    var isRunning: (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    var isInstalled: (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    /// Whether a host of the extension left its socket. Nobody connects to it.
    var hasExtension = {
        let files = try? FileManager.default.contentsOfDirectory(atPath: macConfiguration.sockets.path)
        return files?.contains { $0.hasSuffix(".sock") } == true
    }
}

/// Whether the front window of an app, or a sheet on it, asks for a password. An app that does not answer soon has none:
/// each question has 0.3 s, and after 1 s no other one starts.
func frontSheetAsksForSecret(
    _ pid: pid_t, now: @escaping () -> ContinuousClock.Instant = { .now },
    read: @escaping (AXUIElement, String) -> CFTypeRef? = rawAXAttribute
) -> Bool {
    let end = now() + .seconds(1)
    func readSoon(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        guard now() < end else { return nil }
        // The time of an element is not that of its app.
        AXUIElementSetMessagingTimeout(node, 0.3)
        return read(node, name)
    }
    let probe = axCredentialProbe(readSoon)
    guard let window = element(readSoon(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute)) else { return false }
    return ([window] + probe.children(window)).contains { isCredentialSheet($0, probe) }
}

/// Whether the tools can do now what an entry needs, for one session.
struct MacState: @unchecked Sendable {
    /// Names and bundle identifiers in small letters.
    let approved: Set<String>
    let walkthrough: TutorRuntime.Standing
    var probe = MacProbe()
    private let front = Front()

    /// The look at the window in front. A page has the states of several needs, and one look is enough for all.
    private final class Front {
        private let lock = NSLock()
        private var found: [Finding]?

        func callAsFunction(_ look: () -> [Finding]) -> [Finding] {
            lock.withLock {
                let found = self.found ?? look()
                self.found = found
                return found
            }
        }
    }

    init(_ client: AgentSession, _ probe: MacProbe = MacProbe()) {
        approved = client.approvedApps.union(client.remoteLeases.keys)
        walkthrough = client.services.tutor.standing(for: client)
        self.probe = probe
    }

    private enum Finding {
        case missing(String, cure: String)
        /// The first use decides.
        case asked(String)
        /// Some calls work, and others not.
        case limit(String)
    }

    private static let chrome = "com.google.Chrome"

    /// nil: nothing of it belongs to the Mac tools.
    func live(_ needs: [Requirement]) -> LiveState? {
        let known = needs.compactMap(findings), found = known.flatMap(\.self)
        guard !known.isEmpty else { return nil }
        for case let .missing(reason, cure) in found { return .unavailable(reason: reason, cure: cure) }
        var limits: [String] = [], questions: [String] = []
        for case let .limit(text) in found { limits.append(text) }
        for case let .asked(text) in found { questions.append(text) }
        let text = (limits + questions).joined(separator: ". ")
        if text.isEmpty { return .available }
        return limits.isEmpty ? .open(text) : .partly(text)
    }

    private func findings(_ need: Requirement) -> [Finding]? {
        switch need {
        case MacTool.accessibility:
            probe.hasAccessibility() ? [] : [missing("Accessibility", .accessibility)]
        case MacBrowserAction.recording: probe.hasScreen() ? [] : [missing("Screen Recording", .screenRecording)]
        case MacTool.picture: probe.hasScreen() ? [] : [.limit("""
            a picture is not possible, because the permission Screen Recording is missing. \
            \(cure("Screen Recording", .screenRecording))
            """)]
        case MacTool.appApproval: apps + front { surfaces }
        case MacBrowserEngine.appleEvents.approval: browser("Google Chrome", Self.chrome, "the default browser")
        case MacBrowserEngine.extension.approval: browser("Google Chrome", Self.chrome, "")
        case MacBrowserEngine.devtools.approval: browser("Google Chrome (devtools)", "mac-cu.devtools", "")
        case MacBrowserEngine.automation: automation
        case MacBrowserEngine.script: [.asked("the browser must allow JavaScript from Apple Events, which only a call shows")]
        case MacBrowserEngine.loaded: loaded
        case MacBrowserEngine.installed: probe.isInstalled(Self.chrome) ? [] : [
            .missing("Google Chrome is not installed", cure: "Use engine apple_events with browser Safari")
        ]
        case TutorAction.anyWalkthrough: walkthrough == .absent ? [noWalkthrough] : []
        case TutorAction.noOtherWalkthrough: walkthrough == .foreign ? [.missing(
            "another session shows a walkthrough", cure: """
                tutor status shows it. With enough time for the queue the call waits for its end
                """
        )] : []
        case TutorAction.stoppableWalkthrough: walkthrough == .ended ? [] : own
        case TutorAction.ownWalkthrough: own
        default: nil
        }
    }

    // MARK: Permissions of macOS

    private func missing(_ name: String, _ kind: PermissionGate.Kind) -> Finding {
        .missing("the permission \(name) is missing", cure: cure(name, kind))
    }

    private func cure(_ name: String, _ kind: PermissionGate.Kind) -> String {
        let host = macConfiguration.displayName
        let place = "System Settings, Privacy & Security, \(name)"
        return probe.wasAsked(kind)
            ? "The person turns \(host) on in \(place), then quits \(host) in the menu bar and opens it again"
            : "The next call that needs it opens \(place), and the person turns \(host) on there"
    }

    private var automation: [Finding] {
        let text = "macOS asks the person once for Google Chrome, the default browser"
        switch probe.automation(Self.chrome.lowercased()) {
        case 0: return []
        case Int32(errAEEventNotPermitted): return [.missing(
            "the person did not allow \(macConfiguration.displayName) to control Google Chrome, the default browser", cure: """
                The person turns Google Chrome on under \(macConfiguration.displayName) in System Settings, Privacy & \
                Security, Automation. Another browser has a permission of its own
                """
        )]
        case Int32(errAEEventWouldRequireUserConsent): return [.asked(text)]
        default: return [.asked("Google Chrome, the default browser, is not open. macOS can ask the person for it once")]
        }
    }

    // MARK: What the person allows

    private var allowed: Set<String> { approved.union(probe.allowed()) }

    private var apps: [Finding] {
        let names = allowed.sorted()
        guard !names.isEmpty else { return [.asked("the person is asked for each app at its first use")] }
        return [.limit("""
            allowed are \(Names.some(names)). The person is asked for \
            another app at its first use
            """)]
    }

    private func browser(_ name: String, _ bundleID: String, _ what: String) -> [Finding] {
        guard allowed.isDisjoint(with: [name.lowercased(), bundleID.lowercased()]) else { return [] }
        return [.asked("the person is asked for \(name)\(what.isEmpty ? "" : ", " + what)")]
    }

    /// The window in front is read only in an app that the person allowed.
    private var surfaces: [Finding] {
        guard let app = probe.front() else { return [] }
        if isProtectedTarget(name: app.name, bundleID: app.bundleID) {
            return [.limit("\(Names.some([app.name])), the app in front, is protected: only tutor can point at it")]
        }
        let keys = [app.name, app.bundleID].compactMap { $0?.lowercased() }
        guard !allowed.isDisjoint(with: keys), probe.hasAccessibility(), probe.hasSheet(app.pid) else { return [] }
        return [.limit("the window in front, of \(Names.some([app.name])), asks for a password or a sign-in: the person completes it")]
    }

    // MARK: Conditions

    private var loaded: [Finding] {
        if probe.hasExtension() { return [] }
        guard probe.isRunning(Self.chrome) else {
            return [.asked("the call opens Google Chrome, and only then the extension can connect")]
        }
        return [.missing("Google Chrome is open, and no extension of the Mac tools is connected",
                         cure: "The person loads or turns on the extension in chrome://extensions")]
    }

    private var own: [Finding] {
        switch walkthrough {
        case .absent, .ended: [noWalkthrough]
        case .foreign: [.missing("the walkthrough belongs to another session",
                                 cure: "tutor status shows it. Wait until it ends")]
        case .free: []
        }
    }

    private var noWalkthrough: Finding { .missing("no walkthrough is open", cure: "tutor start begins one") }
}

private let oldSearch = MacCatalog.catalog.indexed(on: .macCU)
private let newSearch = MacCatalog.catalog.indexed(on: .new)

/// The answer to a call of `help`. It waits for nobody: not for a call of the same session, and in no queue.
func macHelpResult(_ arguments: [String: Any], for client: AgentSession, _ probe: MacProbe = MacProbe()) -> [String: Any] {
    let state = MacState(client, probe), list = client.list
    // An old client sends null for what it leaves out.
    let input = list == .old ? arguments.filter { !($0.value is NSNull) } : arguments
    do {
        let source = input["query"] == nil ? MacCatalog.catalog : (list == .new ? newSearch : oldSearch)
        let catalog = source.with { state.live($0) ?? .unknown }
        return try textResult(catalog.help(input, on: list == .new ? .new : .macCU))
    } catch {
        return refusalResult(ToolError(error.localizedDescription, reason: .invalidCall), on: list)
    }
}
