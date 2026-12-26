import AppKit
package import Combine
package import CoreGraphics
import Foundation
import HubCore
package import MacControl

/// 조정자의 상태를 화면에 옮기고 사람의 동작을 조정자에 넘긴다. 영역이 변화를 알리지 않으므로 다시 읽는다.
@MainActor
package final class MacPanelModel: ObservableObject {
    package struct Picture: Sendable {
        package let app: String
        package let image: CGImage?

        package init(app: String, image: CGImage?) {
            self.app = app
            self.image = image
        }
    }

    /// Mac 영역이 돌지 않으면 없다.
    @Published package private(set) var state: MacPanelState?
    /// 그림이 비어 있으면 찍을 창을 찾지 못한 것이다.
    @Published package private(set) var picture: Picture?
    @Published package private(set) var modesNotSaved = false
    /// 화면 기록이 이 프로세스에서 이미 허용되었을 때만 참이다.
    @Published package private(set) var canCapture = false

    private let area: () -> HostedMac?
    private var polling: Task<Void, Never>?
    private var isShown = false
    private var isCapturing = false

    package init(area: @escaping () -> HostedMac?) { self.area = area }

    /// 정해진 상태를 그리는 검사용. 영역이 없으므로 동작은 아무 일도 하지 않는다.
    package init(fixture: MacPanelState?, picture: Picture? = nil, canCapture: Bool = false) {
        area = { nil }
        state = fixture
        self.picture = picture
        self.canCapture = canCapture
    }

    package func start() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                refresh()
                let isActive = isShown || state?.sessions.isEmpty == false
                try? await Task.sleep(for: .seconds(isActive ? 1 : 5), tolerance: .milliseconds(200))
            }
        }
    }

    /// 창이 보이는 동안에는 자주 읽고, 창에만 있는 값도 읽는다.
    package func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if !shown { picture = nil }
        // 5초를 기다리던 읽기를 바로 시작한다.
        if polling != nil { start() } else { refresh() }
    }

    package func refresh() {
        guard let mac = area() else {
            if state != nil { state = nil }
            if picture != nil { picture = nil }
            return
        }
        var next = MacPanelState(mac.snapshot())
        let menu = mac.menu
        let captures = PermissionGate.shared.screenRecordingGranted
        if captures != canCapture { canCapture = captures }
        next.allowedApps = isShown ? menu.allowedApps() : state?.allowedApps ?? []
        if next != state { state = next }
        if picture != nil, picture?.app != next.target { picture = nil }
        // 이 프로세스에서 Mac 도구가 이미 화면을 찍었을 때만 스스로 찍는다. 처음 찍을 때 macOS가 다시 물을 수 있다.
        if isShown, picture == nil, captures, PermissionGate.shared.count(.capture) > 0 { capture(menu) }
    }

    package func perform(_ action: MacPanelAction) {
        guard let mac = area() else { return }
        switch action {
        case .releaseFocus(let session): mac.releaseFocus(session)
        case .showTutor: mac.bringTutorFront()
        case .endTutor: mac.stopTutor()
        case let .setMode(name, value): modesNotSaved = !mac.menu.setMode(name, value)
        case .showPicture: capture(mac.menu)
        case .revealAllowedApps:
            let file = mac.menu.savedApps
            let exists = FileManager.default.fileExists(atPath: file.path)
            NSWorkspace.shared.activateFileViewerSelecting([exists ? file : file.deletingLastPathComponent()])
        }
        refresh()
    }

    private func capture(_ menu: MacMenu) {
        guard !isCapturing, canCapture, let app = state?.target else { return }
        isCapturing = true
        Task {
            let image = await offMain { menu.picture(of: app) }
            isCapturing = false
            guard isShown, state?.target == app else { return }
            picture = Picture(app: app, image: image)
        }
    }
}
