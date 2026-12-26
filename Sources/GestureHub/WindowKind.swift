import AppKit
import GestureKit
import MacPanel
import SimulatorPanel
import SwiftUI

/// 앱 창의 종류. 새 종류는 여기에 한 줄, `GestureHubApp`에 화면 하나, 메뉴에 구역 하나를 더한다.
enum WindowKind: String, CaseIterable, Identifiable {
    case simulator, mac, browser

    var id: String { rawValue }
    /// SwiftUI가 창의 위치와 복원 기록을 이 이름으로 나눈다.
    var sceneID: String { rawValue }
    var tabbingIdentifier: String { "GestureHub.\(rawValue)" }

    var closeAllTitle: LocalizedStringKey {
        switch self {
        case .simulator: "시뮬레이터 창 모두 닫기"
        case .mac: "Mac 창 닫기"
        case .browser: "브라우저 창 모두 닫기"
        }
    }

    private static let lastUsedKey = "lastWindowKind"

    static func lastUsed(in defaults: UserDefaults = .standard) -> WindowKind {
        defaults.string(forKey: lastUsedKey).flatMap(WindowKind.init) ?? .simulator
    }

    /// 권한을 초기화하고 다시 시작한 앱은 권한 탭을 연다(`PermissionRelaunch`).
    static func showsPermissions(arguments: [String]) -> Bool { arguments.contains("--show-permissions") }

    static func isMenuBarOnly(arguments: [String]) -> Bool {
        arguments.contains("--menubar") && !showsPermissions(arguments: arguments)
    }

    /// 복원할 창이 없을 때 처음 여는 종류. 메뉴 막대로만 뜨거나 권한 탭을 열면 다른 창을 열지 않고, 자체 시험은 시뮬레이터 창을 쓴다.
    static func first(arguments: [String], defaults: UserDefaults = .standard) -> WindowKind? {
        if arguments.contains("--menubar") || showsPermissions(arguments: arguments) { return nil }
        if PermissionReturn.isDue(in: defaults) { return nil }
        return arguments.contains(where: isTest) ? .simulator : lastUsed(in: defaults)
    }

    static func restores(arguments: [String]) -> Bool { !arguments.contains { $0 == "--menubar" || isTest($0) } }

    private static func isTest(_ argument: String) -> Bool {
        argument.hasSuffix("-selftest") || argument == "--l10n-snapshot"
    }

    func saveAsLastUsed(in defaults: UserDefaults = .standard) { defaults.set(rawValue, forKey: Self.lastUsedKey) }
}

/// 앱이 뜨거나 다시 열릴 때 무엇을 보일지. 권한을 초기화한 앱은 어떻게 떠도 권한 탭으로 간다.
struct LaunchRoute {
    enum Start { case permissions, menuBar, windows }

    private let defaults: UserDefaults
    /// 도우미보다 먼저 다른 것이 앱을 띄웠으면, 도우미의 `open`은 새로 뜨는 대신 다시 열기로 온다.
    private var reopensUntil: Date?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    mutating func launch(arguments: [String], now: Date = Date()) -> Start {
        let isDue = PermissionReturn.take(from: defaults, now: now)
        if WindowKind.showsPermissions(arguments: arguments) { return .permissions }
        if isDue {
            reopensUntil = now + 60
            return .permissions
        }
        return WindowKind.isMenuBarOnly(arguments: arguments) ? .menuBar : .windows
    }

    /// 이미 도는 앱을 다시 열 때 권한 탭을 열지.
    mutating func reopensPermissions(now: Date = Date()) -> Bool {
        let isLate = reopensUntil.map { now < $0 } ?? false
        reopensUntil = nil
        return PermissionReturn.take(from: defaults, now: now) || isLate
    }
}

/// 한 종류의 열린 창들. 순서, 앞 창, 정렬과 닫기를 다른 종류와 섞지 않는다.
@MainActor
final class WindowKindController {
    struct Entry {
        let id: UUID
        weak var window: NSWindow?
        weak var model: AppModel?
        /// 다른 코드가 만들고 다스리는 창. 세기만 하고 정렬하거나 닫지 않는다.
        var isAdopted = false
    }

    let kind: WindowKind
    /// 연 순서.
    private(set) var entries: [Entry] = []

    init(kind: WindowKind) { self.kind = kind }

    func register(id: UUID, window: NSWindow, model: AppModel?) {
        window.tabbingIdentifier = kind.tabbingIdentifier
        let entry = Entry(id: id, window: window, model: model)
        if let index = entries.firstIndex(where: { $0.id == id }) { entries[index] = entry } else { entries.append(entry) }
    }

    /// 다른 코드가 만든 이 종류의 창. 이미 있으면 그대로 두고, 없어진 창은 지운다.
    func adopt(_ windows: [NSWindow]) {
        entries.removeAll { $0.window == nil }
        for window in windows where !owns(window) {
            entries.append(Entry(id: UUID(), window: window, isAdopted: true))
        }
    }

    func unregister(id: UUID) { entries.removeAll { $0.id == id } }

    func owns(_ window: NSWindow) -> Bool { entries.contains { $0.window === window } }

    var visible: [Entry] { entries.filter { $0.window?.isVisible == true } }
    /// 정렬하고 닫고 앞으로 가져오는 창.
    var ownVisible: [Entry] { visible.filter { !$0.isAdopted } }
    var hasKeyWindow: Bool { entries.contains { $0.window?.isKeyWindow == true } }

    func closeAll() { entries.filter { !$0.isAdopted }.compactMap(\.window).forEach { $0.close() } }

    func arrange(_ mode: SimulatorWindowArrangement) {
        let managed = ownVisible.compactMap { entry in
            entry.window.map { (window: $0, aspect: CGFloat(entry.model?.geometry.aspect ?? 0.85)) }
        }
        guard !managed.isEmpty,
              let screen = managed.first?.window.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let frames = switch mode {
        case .tile:
            WindowArranger.tileFrames(count: managed.count, aspectRatios: managed.map(\.aspect), in: screen.visibleFrame)
        case .cascade:
            WindowArranger.cascadeFrames(count: managed.count,
                                         windowSize: managed.first?.window.frame.size ?? CGSize(width: 900, height: 760),
                                         in: screen.visibleFrame)
        }
        NSApp.setActivationPolicy(.regular)
        for (entry, frame) in zip(managed, frames) {
            entry.window.setFrame(frame, display: true, animate: true)
            entry.window.orderFrontRegardless()
        }
        managed.last?.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
