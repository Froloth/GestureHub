import AppKit
package import Combine
package import Foundation
import MacControl

/// 권한의 상태를 한 곳에서 읽는다. 설정의 권한 탭, Mac 창, 메뉴가 이 하나를 함께 쓴다.
@MainActor
package final class PermissionsModel: ObservableObject {
    /// 어디까지 읽는지. 메뉴는 늘 싸게 읽고, 보이는 창은 더 읽는다.
    package enum Scope: Int, Sendable { case menu, access, everything }

    private struct Watcher {
        let scope: Scope
        let isVisible: () -> Bool
    }

    /// 요청한 뒤 창이 화면에 있는 동안 새 프로세스로 화면 기록을 확인하는 횟수. 2초마다이므로 90초쯤이다.
    static let screenChecks = 45

    @Published package private(set) var state: PermissionsState
    @Published package private(set) var problem: PermissionProblem?
    @Published package private(set) var isRelaunching = false
    package let application: URL

    private let system: PermissionSystem?
    private var activation: AnyCancellable?
    /// 새 프로세스가 본 화면 기록.
    private var newProcessGrant: Bool?
    private var needsScreenCheck = true
    /// 사람이 화면 기록을 켜기를 기다리며 더 확인할 횟수.
    private var screenChecksLeft = 0
    private var isCheckingScreen = false
    private var isListingBrowsers = false
    /// 답을 기다리는 읽기. 답하지 않는 브라우저 하나는 자기 줄만 붙잡는다.
    private var reading: Set<String> = []
    /// 브라우저마다 끝난 요청의 수. 요청보다 먼저 시작한 읽기는 그 답을 덮지 않는다.
    private var answers: [String: Int] = [:]
    private var watchers: [UUID: Watcher] = [:]

    package init(system: PermissionSystem, application: URL = Bundle.main.bundleURL) {
        self.system = system
        self.application = application
        state = PermissionsState()
    }

    /// 정해진 상태를 그리는 검사용. 동작은 아무 일도 하지 않는다.
    package init(fixture: PermissionsState, problem: PermissionProblem? = nil, application: URL) {
        system = nil
        self.application = application
        state = fixture
        self.problem = problem
    }

    /// 화면에 있는 권한 화면이 읽는 만큼. 없으면 메뉴만큼 읽는다.
    package var visibleScope: Scope {
        watchers.values.filter { $0.isVisible() }.map(\.scope).max { $0.rawValue < $1.rawValue } ?? .menu
    }

    /// 사람은 시스템 설정에서 권한을 바꾸고 앱으로 돌아온다.
    package func start() {
        guard activation == nil else { return }
        refresh()
        activation = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.returned() }
            }
    }

    private func returned() {
        let scope = visibleScope
        if scope != .menu || screenChecksLeft > 0 { needsScreenCheck = true }
        refresh(scope)
    }

    /// 창이 화면에 있는 동안 2초마다 읽는다. 아무것도 묻지 않고, 꺼진 브라우저를 열지 않는다.
    package func watch(_ scope: Scope, isVisible: @escaping () -> Bool) async {
        let id = UUID()
        watchers[id] = Watcher(scope: scope, isVisible: isVisible)
        defer { watchers[id] = nil }
        needsScreenCheck = true
        refresh(scope)
        while true {
            do {
                try await Task.sleep(for: .seconds(2), tolerance: .milliseconds(300))
            } catch {
                return
            }
            if isVisible() { refresh(scope) }
        }
    }

    package func refresh(_ scope: Scope = .menu) {
        guard let system else { return }
        var next = state
        next.access[.accessibility] = system.accessibility() ? .allowed : .missing
        if system.screenRecording() {
            screenChecksLeft = 0
            next.access[.screenRecording] = .allowed
        } else if let check = system.newProcessScreenRecording() {
            next.access[.screenRecording] = newProcessGrant.map { $0 ? .needsRestart : .missing }
            if needsScreenCheck || (screenChecksLeft > 0 && scope != .menu) { checkScreenRecording(check) }
        } else {
            next.access[.screenRecording] = .missing
        }
        if next != state { state = next }
        if scope == .everything { readBrowsers(system) }
    }

    package func perform(_ action: PermissionAction) {
        guard let system, !isRelaunching else { return }
        problem = nil
        switch action {
        case .request(let access):
            if access == .screenRecording { screenChecksLeft = Self.screenChecks }
            system.ask(access)
            open(access.pane, system)
        case .openSettings(let pane):
            if pane == .screenRecording { screenChecksLeft = Self.screenChecks }
            open(pane, system)
        case .requestAutomation(let browser): request(browser, system)
        case .revealApp: system.reveal()
        case .relaunch(let services):
            do {
                try system.relaunch(services)
                isRelaunching = true
            } catch {
                problem = services.isEmpty ? .notRelaunched : .notReset
            }
        }
        refresh(.access)
    }

    private func open(_ pane: PermissionPane, _ system: PermissionSystem) {
        if !system.open(pane) { problem = .settingsNotOpened }
    }

    private func checkScreenRecording(_ check: @escaping @Sendable () -> Bool) {
        guard !isCheckingScreen else { return }
        isCheckingScreen = true
        needsScreenCheck = false
        screenChecksLeft = max(0, screenChecksLeft - 1)
        Task {
            newProcessGrant = await offMain(check)
            isCheckingScreen = false
            if newProcessGrant == true { screenChecksLeft = 0 }
            refresh()
        }
    }

    private func readBrowsers(_ system: PermissionSystem) {
        guard !isListingBrowsers else { return }
        isListingBrowsers = true
        Task {
            let found = await offMain(system.browsers)
            isListingBrowsers = false
            let known = state.browsers ?? []
            let rows = found.map { browser in
                PermissionsState.Browser(browser, status: known.first { $0.id == browser.id }?.status)
            }
            if rows != state.browsers { state.browsers = rows }
            for browser in found { read(browser, system) }
        }
    }

    /// 브라우저마다 따로 읽는다. macOS가 묻는 동안에는 읽기도 막히므로 읽지 않는다.
    private func read(_ browser: PermissionBrowser, _ system: PermissionSystem) {
        guard !state.asking.contains(browser.id), reading.insert(browser.id).inserted else { return }
        let started = answers[browser.id]
        Task {
            let status = AutomationStatus(await offMain { system.automation(browser) })
            reading.remove(browser.id)
            guard !state.asking.contains(browser.id), started == answers[browser.id] else { return }
            show(status, of: browser)
        }
    }

    private func show(_ status: AutomationStatus, of browser: PermissionBrowser) {
        guard let index = state.browsers?.firstIndex(where: { $0.id == browser.id }),
              state.browsers?[index].status != status else { return }
        state.browsers?[index].status = status
    }

    private func request(_ browser: PermissionBrowser, _ system: PermissionSystem) {
        guard state.asking.insert(browser.id).inserted else { return }
        Task {
            let status = AutomationStatus(await system.requestAutomation(browser))
            answers[browser.id, default: 0] += 1
            state.asking.remove(browser.id)
            show(status, of: browser)
            if status == .notRunning { problem = .browserNotOpened(browser.name) }
        }
    }
}
