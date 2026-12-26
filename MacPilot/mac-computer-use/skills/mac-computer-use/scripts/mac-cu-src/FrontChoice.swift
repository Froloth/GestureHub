import AppKit
import ApplicationServices
#if canImport(HubInput)
import HubInput
#endif

/// Each overlapping background act remembers the app behind any temporary foreground targets.
/// Resolve existing entries at capture, while both acts are registered, so completion order is irrelevant.
/// An app that the person chooses during the acts takes the place of that app in all of them.
final class BackgroundFront {
    private let lock = NSLock()
    private var previous: [pid_t: pid_t?] = [:]
    /// Also the targets of acts that ended while others run. A late window of theirs is no choice of the person.
    private var targets: Set<pid_t> = []

    func begin(_ target: pid_t, front: pid_t?) -> pid_t? {
        lock.withLock {
            var prior = front
            var visited = Set<pid_t>()
            while let current = prior, visited.insert(current).inserted, let earlier = previous[current] ?? nil {
                prior = earlier
            }
            previous[target] = .some(prior)
            targets.insert(target)
            return prior
        }
    }

    /// The app to return to after the act on this target. The target itself: the person went there.
    func app(behind target: pid_t) -> pid_t? { lock.withLock { previous[target] ?? nil } }

    /// Another app came to the front. A target and this app also come by an act, so those need a sign of the person.
    func switched(to app: pid_t, byPerson: Bool) {
        lock.withLock {
            guard byPerson || app != getpid() && !targets.contains(app) else { return }
            for target in previous.keys { previous[target] = .some(app) }
        }
    }

    func end(_ target: pid_t) {
        lock.withLock {
            previous.removeValue(forKey: target)
            if previous.isEmpty { targets = [] }
        }
    }
}

/// What the watch knows of the person since it began: the last click, and the switches that nothing explained yet.
/// The click and the switch that it makes can arrive in either order. One click explains one switch.
struct PersonSigns {
    private static let sinceCommand = 0.5
    private static let sinceClick = 1.0
    /// An earlier click, such as the one on Allow that started the act, says nothing about a later switch.
    let start: Double
    var command = -Double.infinity
    private var click: (time: Double, owner: ClickOwner)?
    private var unexplained: [pid_t: Double] = [:]

    init(since start: Double) { self.start = start }

    /// Whether the person made this switch, as far as is known now. Asked for every switch, so that each click is used
    /// up by its own.
    mutating func explains(_ app: pid_t, at now: Double) -> Bool {
        let isClick = leads(to: app, at: now)
        if isClick { click = nil }
        guard isClick || now - command < Self.sinceCommand else {
            unexplained[app] = now
            return false
        }
        // This choice is newer than all of them.
        unexplained = [:]
        return true
    }

    /// The app that this click shows as the choice of the person: that of the first switch that came before the click
    /// arrived, or else the app in front, for which macOS reports no switch. A click of the system there, such as on the
    /// Dock, can still lead to another app. That switch comes later and wins. `time` is that of the event.
    mutating func clicked(_ owner: ClickOwner, at time: Double, front: pid_t?, own: pid_t = getpid()) -> pid_t? {
        guard time > start else { return nil }
        click = (time, owner)
        let late = unexplained.filter { leads(to: $0.key, at: $0.value) }
        if let first = late.min(by: { $0.value < $1.value })?.key {
            unexplained.removeValue(forKey: first)
            click = nil
            return first
        }
        return front.flatMap { $0 != own && owner.leads(to: $0) ? $0 : nil }
    }

    private func leads(to app: pid_t, at time: Double) -> Bool {
        guard let click, click.time <= time, time - click.time < Self.sinceClick else { return false }
        return click.owner.leads(to: app)
    }
}

enum ClickOwner: Equatable {
    case app(pid_t)
    /// The Dock, the notification centre, Spotlight, the menu bar, or nobody. Such a click can lead to any app.
    case system

    /// Whether a click there explains that `app` came to the front. A click into another app does not: the person works
    /// there, and the switch came from the act. The same for a click in a panel of this process.
    func leads(to app: pid_t) -> Bool { self == .system || self == .app(app) }

    /// `isRegular`: the owner is an app with a place in the Dock. This process counts as an app in every form.
    init(_ pid: pid_t?, isRegular: Bool, own: pid_t = getpid()) {
        guard let pid, isRegular || pid == own else { self = .system; return }
        self = .app(pid)
    }

    /// The owner of the window that a click at this point goes to. The transparent window of the Dock, as large as the
    /// screen, gets no click, so the Dock is named only where it shows.
    static func at(_ point: CGPoint) -> ClickOwner {
        let number = windowOfClick(at: point).map { CGWindowID($0) }
        let windows = number.map { CGWindowListCopyWindowInfo(.optionIncludingWindow, $0) as? [[String: Any]] ?? [] }
        let pid = windows?.first?[kCGWindowOwnerPID as String] as? pid_t
        let app = pid.flatMap { NSRunningApplication(processIdentifier: $0) }
        return ClickOwner(pid, isRegular: app?.activationPolicy == .regular)
    }
}

/// Reports each app that comes to the front, and whether the person did it. Everything runs on the main thread.
///
/// The clicks come from the monitors of AppKit, which ask for no permission for the mouse. The age of the last click
/// that the system keeps is no help: in a virtual machine it was still that of the click before when the switch came.
/// The Command key is a state of the hardware. The events of a background act never go through it.
final class FrontWatch {
    /// cmd-tab changes the app after cmd is up, so the watch must see the key while it is down.
    private static let look = 0.05
    private var signs = PersonSigns(since: ProcessInfo.processInfo.systemUptime)
    private var token: (any NSObjectProtocol)?
    private var monitors: [Any] = []
    private var timer: (any DispatchSourceTimer)?
    private let lock = NSLock()
    /// Nil after the end: what still waits on the main thread must not change the choice for another act.
    private var report: ((pid_t, Bool) -> Void)?

    init(_ report: @escaping (pid_t, Bool) -> Void) { self.report = report }

    /// Returns how the watch ends.
    static func begin(_ report: @escaping (pid_t, Bool) -> Void) -> () -> Void {
        let watch = FrontWatch(report)
        watch.start()
        return watch.end
    }

    private func start() {
        token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
        ) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            let pid = app.processIdentifier
            tell(pid, signs.explains(pid, at: ProcessInfo.processInfo.systemUptime))
        }
        onMain {
            // The first sees the clicks into other apps, the second those into windows of this process.
            monitors = [
                NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] in self?.clicked($0) },
                NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] in self?.clicked($0); return $0 }
            ].compactMap(\.self)
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        self.timer = timer
        timer.schedule(deadline: .now(), repeating: Self.look)
        timer.setEventHandler { [weak self] in
            guard CGEventSource.flagsState(.hidSystemState).contains(.maskCommand) else { return }
            self?.signs.command = ProcessInfo.processInfo.systemUptime
        }
        timer.resume()
    }

    func end() {
        lock.withLock { report = nil }
        timer?.cancel()
        token.map(NSWorkspace.shared.notificationCenter.removeObserver)
        DispatchQueue.main.async { self.monitors.forEach(NSEvent.removeMonitor) }
    }

    private func tell(_ app: pid_t, _ isPerson: Bool) { lock.withLock { report?(app, isPerson) } }

    func clicked(_ event: NSEvent) {
        let source = event.cgEvent
        // A click of an act, also one that went to a process only.
        guard source?.getIntegerValueField(.eventSourceUserData) != macCuEventTag else { return }
        let owner = (source ?? CGEvent(source: nil)).map { ClickOwner.at($0.location) } ?? .system
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let app = signs.clicked(owner, at: event.timestamp, front: front) { tell(app, true) }
    }
}
