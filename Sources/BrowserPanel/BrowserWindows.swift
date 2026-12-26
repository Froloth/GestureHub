package import ABPortal
package import Foundation

/// 브라우저 창들과 창이 보여 주는 세션. 세션 하나에 창 하나다.
@MainActor
package final class BrowserWindows {
    /// 창을 열거나 앞으로 가져온다. 둘째 값이 참일 때만 앱이 포커스를 가져온다. 열 수 없으면 거짓이다.
    package var open: (BrowserPlace, Bool) -> Bool = { _, _ in false }
    package var close: (UUID) -> Void = { _ in }

    package let panel: BrowserPanelModel
    private let link: BrowserPageModel.LinkMaker
    private var pages: [BrowserSession.ID: BrowserPageModel] = [:]
    private var places: [UUID: BrowserPlace] = [:]
    /// 화면에 뜬 창. 아무것도 고르지 않은 창도 든다.
    private var seen: Set<UUID> = []
    /// 창이 떠났으나 아직 정리되지 않은 페이지와, 세션마다 마지막 정리.
    private var leaving: [BrowserPageModel] = []
    private var closings: [BrowserSession.ID: Task<Void, Never>] = [:]
    /// 넘김이 열라고 했으나 아직 뜨지 않은 창과, 넘김이 연 창. 연 창은 마지막 넘김과 함께 닫힌다.
    private var awaited: Set<BrowserPlace> = []
    private var lent: Set<UUID> = []

    package init(panel: BrowserPanelModel, link: @escaping BrowserPageModel.LinkMaker) {
        self.panel = panel
        self.link = link
    }

    package func page(for id: BrowserSession.ID) -> BrowserPageModel {
        if let page = pages[id] { return page }
        let page = BrowserPageModel(id: id, panel: panel, after: closings[id], link: link)
        pages[id] = page
        return page
    }

    /// 정해진 상태를 그리는 검사용.
    func use(_ page: BrowserPageModel) { pages[page.id] = page }

    /// 창 `window`가 `place`를 보여 준다. 앞서 보이던 세션은 창을 닫은 것과 같다.
    package func show(_ place: BrowserPlace?, in window: UUID) {
        let isNew = seen.insert(window).inserted
        let previous = places[window]
        places[window] = place
        if previous != place {
            // 사람이 이 창에서 다른 것을 골랐다. 이제 사람의 창이다.
            lent.remove(window)
            leave(previous)
        }
        // 사람이 이미 있던 창에서 고른 세션은 넘김이 기다리는 창이 아니다.
        guard isNew, let place, awaited.remove(place) != nil else { return }
        lent.insert(window)
        // 이 창을 연 넘김은 이미 끝났을 수 있다. 창이 다 뜬 뒤에 본다.
        Task { closeLent(place) }
    }

    /// 넘김이 연 창은 그 세션의 제어권을 쥐거나 청하는 것이 없으면 닫힌다.
    private func closeLent(_ place: BrowserPlace) {
        guard case .session(let id) = place, pages[id]?.holdsControl != true,
              let window = places.first(where: { $0.value == place && lent.contains($0.key) })?.key else { return }
        close(window)
    }

    package func window(showing place: BrowserPlace) -> UUID? { places.first { $0.value == place }?.key }

    /// 다른 창이 이미 보여 주는 곳이면 그 창을 앞으로 가져오고 거짓을 준다.
    package func canShow(_ place: BrowserPlace, in window: UUID) -> Bool {
        guard places.contains(where: { $0.key != window && $0.value == place }) else { return true }
        _ = open(place, true)
        return false
    }

    package func windowClosed(_ window: UUID) {
        seen.remove(window)
        lent.remove(window)
        leave(places.removeValue(forKey: window))
    }

    private func leave(_ place: BrowserPlace?) {
        guard case .session(let id) = place, !places.values.contains(.session(id)) else { return }
        guard let page = pages.removeValue(forKey: id) else { return }
        leaving.append(page)
        closings[id] = Task {
            await page.close()
            leaving.removeAll { $0 === page }
            if !leaving.contains(where: { $0.id == id }) { closings[id] = nil }
        }
    }

    /// 세션의 제어권을 사람에게 넘기고 그 창을 연다. 제어권을 얻지 못하면 창은 열리지 않는다.
    ///
    /// `ended`는 끝나는 방법마다 한 번 불린다: 창을 닫음, 반환, 관문 통과, 제어권을 잃음, 세션 끝, 거절.
    /// 사람이 아니라 에이전트가 시켰으면 창이 포커스를 가져오지 않는다. 돌려주는 값은 청한 쪽이 떠났을 때 이 넘김을 끝낸다.
    @discardableResult
    package func handOver(
        _ options: PortalOptions, isFromPerson: Bool, ended: @escaping @MainActor (PortalEnding) -> Void
    ) -> @MainActor () -> Void {
        let id = BrowserSession.ID(backend: .chromium, name: options.sessionName)
        let page = page(for: id)
        guard !page.hasControl else {
            ended(.heldByAnother)
            return {}
        }
        return page.handOver(options) { [weak self] in
            guard let self, open(.session(id), isFromPerson) else { return false }
            if !places.values.contains(.session(id)) { awaited.insert(.session(id)) }
            return true
        } ended: { [weak self, weak page] ending in
            ended(ending)
            guard let self else { return }
            // 다음 넘김이 이 페이지를 이어 쓰면 창도 그 넘김의 것이다.
            closeLent(.session(id))
            guard let page, pages[id] === page, !page.holdsControl,
                  !places.values.contains(.session(id)) else { return }
            pages[id] = nil
        }
    }

    /// 앱이 끝나기 전에 창들이 쥔 제어권을 함께 돌려준다. 닫히는 중인 창도 든다. 쥔 것이 없으면 기다릴 것도 없다.
    package func returnControl() -> Task<Void, Never>? {
        let work = (leaving + pages.values).filter(\.holdsControl).map { page in Task { await page.close(.appEnded) } }
        guard !work.isEmpty else { return nil }
        return Task {
            for one in work { await one.value }
        }
    }
}
