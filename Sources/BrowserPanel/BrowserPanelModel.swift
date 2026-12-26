import AppKit
package import Combine
package import Foundation

/// 앱이 브라우저 영역에 닿는 길. 검사는 자기 것을 준다.
package struct BrowserSource: Sendable {
    /// 영역이 돌지 않으면 없다. 읽는 일은 영역을 띄우지 않는다.
    package var read: @Sendable () async throws -> BrowserPanelState?
    /// 터미널의 사람과 같은 권한으로 부르는 `browser` 도구.
    package var call: @Sendable ([String: String]) async throws -> String
    /// 브라우저 영역의 폴더. 영역이 돌지 않아도 있다.
    package var home: @Sendable () async throws -> URL

    package init(
        read: @escaping @Sendable () async throws -> BrowserPanelState?,
        call: @escaping @Sendable ([String: String]) async throws -> String,
        home: @escaping @Sendable () async throws -> URL
    ) {
        self.read = read
        self.call = call
        self.home = home
    }
}

/// 세션 목록을 다시 읽어 창과 메뉴에 준다. 영역이 변화를 알리지 않는다.
@MainActor
package final class BrowserPanelModel: ObservableObject {
    package enum Area: Equatable, Sendable {
        case stopped
        case running(BrowserPanelState)
        case failed(String)
    }

    @Published package private(set) var area: Area
    /// 사람이 시킨 일이 실패한 까닭.
    @Published package var problem: String?

    package var state: BrowserPanelState? {
        guard case .running(let state) = area else { return nil }
        return state
    }

    package let source: BrowserSource?
    private var polling: Task<Void, Never>?
    private var isShown = false
    /// 읽기의 차례. 늦게 끝난 앞의 읽기가 새 상태를 덮지 않는다.
    private var readsStarted = 0
    private var readShown = 0
    /// 이 앱의 창이 제어권을 쥔 세션. `browserctl portal`이 넘긴 것은 영역에 그 명령의 이름으로 있다.
    private var held: Set<BrowserSession.ID> = []

    package init(source: BrowserSource) {
        self.source = source
        area = .stopped
    }

    /// 정해진 상태를 그리는 검사용. 길이 없으므로 동작은 아무 일도 하지 않는다.
    package init(fixture: Area, source: BrowserSource? = nil) {
        self.source = source
        area = fixture
    }

    package func start() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await refresh()
                let isActive = isShown || state?.sessions.isEmpty == false || state?.agents.isEmpty == false
                try? await Task.sleep(for: .seconds(isActive ? 1 : 5), tolerance: .milliseconds(200))
            }
        }
    }

    /// 창이 보이는 동안에는 자주 읽는다.
    package func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if polling != nil { start() }
    }

    package func refresh() async {
        guard let source else { return }
        readsStarted += 1
        let number = readsStarted
        let next: Area
        do {
            next = try await source.read().map(Area.running) ?? .stopped
        } catch is CancellationError {
            return
        } catch {
            next = .failed(BrowserPanelText.reason(error))
        }
        guard number > readShown else { return }
        readShown = number
        show(next)
    }

    private func show(_ next: Area) {
        var next = next
        if case .running(var state) = next {
            state.name(held)
            next = .running(state)
        }
        if next != area { area = next }
    }

    /// 이 앱의 창이 `id`의 제어권을 얻었거나 놓았다. 다음 읽기가 나머지를 바로잡는다.
    func setHeld(_ id: BrowserSession.ID, _ isHeld: Bool) {
        guard held.contains(id) != isHeld else { return }
        if isHeld { held.insert(id) } else { held.remove(id) }
        show(area)
        Task { await refresh() }
    }

    /// 다른 사람이 쥔 제어권을 되돌린다. 그 터미널이 없어졌을 때 쓴다.
    package func recover(_ id: BrowserSession.ID) async {
        await control(id, ["op": "release", "force": "true"])
    }

    @discardableResult
    func control(_ id: BrowserSession.ID, _ arguments: [String: String]) async -> Bool {
        guard let source else { return false }
        let base = ["action": "control", "backend": id.backend.rawValue, "session": id.name]
        do {
            _ = try await source.call(base.merging(arguments) { _, new in new })
            problem = nil
            await refresh()
            return true
        } catch {
            problem = BrowserPanelText.reason(error)
            await refresh()
            return false
        }
    }
}
