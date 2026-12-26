package import ABPortal
package import AppKit
package import Combine
import Foundation

/// 창에 보이는 세션 하나. 보는 동안에는 아무것도 가져오지 않고, 사람이 시킬 때만 제어권을 쥔다.
///
/// 포털 연결 하나는 끝까지 보거나 끝까지 조작한다. 그래서 바꿀 때는 앞의 연결이 정리된 뒤에 다음 연결을 연다.
@MainActor
package final class BrowserPageModel: ObservableObject, Identifiable {
    package enum Phase: Equatable, Sendable {
        /// 창이 가려져 있거나 아직 열리지 않았다.
        case idle
        case connecting
        case live
        /// 세션이 끝났다.
        case ended
        case failed(String)
    }

    /// 페이지 위 줄에 적는 것. 그림이 바뀔 때마다 화면 트리를 다시 그리지 않으려고 값으로 견준다.
    package struct Strip: Equatable, Sendable {
        package var gate = PortalGateLabel.page
        package var host = ""
        package var composition = ""
        package var showsFull = true
        package var hasPicture = false
        package var hasRegion = false
    }

    package typealias LinkMaker = @MainActor (PortalOptions, any PortalDisplay) async throws -> any PortalLink

    package let id: BrowserSession.ID
    package let page = PortalPage()
    @Published package private(set) var phase = Phase.idle
    @Published package private(set) var control = PortalControl.agent
    /// WebKit 페이지의 그림. Chromium 페이지는 `page`가 직접 그린다.
    @Published package private(set) var picture: NSImage?
    /// 제어권을 얻지 못한 까닭.
    @Published package private(set) var refusal: String?
    @Published package private(set) var strip = Strip()

    /// 이 창이 바라는 것과 그것에 맞추는 연결. `wish`는 일어나는 일이, 나머지는 `bring()`의 작업 하나가 바꾼다.
    private let makeLink: LinkMaker
    private let panel: BrowserPanelModel
    private var wish = PageWish.rest
    private var working: Task<Void, Never>?
    private var connection: PageConnection?
    /// WebKit에 제어권을 청하고 답을 기다리는 것과, 얻은 것.
    private var asked: PageClaim?
    private var taken: PageClaim?
    /// 같은 세션을 보이던 앞의 페이지가 정리되는 중이다. 그 뒤에 시작한다.
    private var before: Task<Void, Never>?
    private var isShown = false
    /// 페이지를 닫은 까닭. 닫힌 페이지는 아무것도 바라지 않는다.
    private var closed: PortalEnding?
    private var isClosed: Bool { closed != nil }
    private var areaChanges: AnyCancellable?
    private var pictures: Task<Void, Never>?

    package init(
        id: BrowserSession.ID, panel: BrowserPanelModel, after: Task<Void, Never>? = nil, link: @escaping LinkMaker
    ) {
        self.id = id
        self.panel = panel
        makeLink = link
        before = after
        page.takesInput = false
        page.changed = { [weak self] in self?.updateStrip() }
        if id.backend == .webkit {
            areaChanges = panel.$area.sink { [weak self] in self?.noteWebKitOwner(in: $0) }
        }
    }

    /// 정해진 상태를 그리는 검사용.
    package convenience init(
        fixture id: BrowserSession.ID, panel: BrowserPanelModel, phase: Phase, control: PortalControl,
        picture: NSImage? = nil
    ) {
        self.init(id: id, panel: panel) { _, _ in throw CancellationError() }
        self.phase = phase
        self.control = control
        self.picture = picture
    }

    private func updateStrip() {
        let now = Strip(
            gate: page.label, host: page.host, composition: page.composition, showsFull: page.showsFull,
            hasPicture: page.hasPicture, hasRegion: page.hasRegion)
        if now != strip { strip = now }
    }

    /// 이 창으로 제어권을 쥐었거나, 얻는 중이거나, 돌려주는 중이다.
    package var holdsControl: Bool {
        wish.claim != nil || connection?.claim != nil || asked != nil || taken != nil
    }

    /// 이 창으로 제어권을 이미 얻었다.
    var hasControl: Bool { taken != nil || connection.map { $0.isOpen && $0.claim != nil } == true }
}

// MARK: - 바라는 것을 바꾸는 일

extension BrowserPageModel {
    /// 가려진 창은 페이지를 읽지 않는다. 가렸다고 제어를 그만두지는 않는다.
    package func setShown(_ shown: Bool) {
        guard shown != isShown, !isClosed else { return }
        isShown = shown
        if id.backend == .webkit {
            showPictures(shown)
        }
        switch phase {
        case .ended, .failed: return
        case .idle, .connecting, .live: if wish.claim == nil { want(resting) }
        }
    }

    /// 끝났거나 끊긴 세션을 다시 연다.
    package func retry() {
        guard isShown, !isClosed, id.backend == .chromium, case .rest = wish else { return }
        phase = .connecting
        want(.watch)
    }

    package func takeControl() {
        guard !isClosed, wish.claim == nil else { return }
        do {
            let options = try PortalOptions(session: id.name, owner: BrowserSession.person, isWatching: false)
            want(.control(PageClaim(options)))
        } catch {
            refusal = PortalEnding(error).reason
        }
    }

    /// `browserctl portal`과 사람에게 넘기기. 제어권을 얻은 뒤에 `opened`를, 끝나면 `ended`를 한 번 부른다.
    /// 아직 얻지 못한 앞의 청은 여기서 끝난다. 이미 얻은 페이지에는 부르지 않는다.
    /// 돌려주는 값은 이 청만 끝낸다. 이미 끝났으면 아무 일도 없다.
    @discardableResult
    package func handOver(
        _ options: PortalOptions, opened: @escaping () -> Bool, ended: @escaping (PortalEnding) -> Void
    ) -> @MainActor () -> Void {
        if let closed {
            ended(closed)
            return {}
        }
        let claim = PageClaim(options, opened: opened, ended: ended)
        want(.control(claim),
             giving: .failed(message: "Another request for session \(id.name) took its place."))
        return { [weak self] in
            guard let self, wish.claim === claim else { return }
            want(resting)
        }
    }

    package func returnControl() {
        if wish.claim != nil {
            want(resting, giving: .returned)
        } else if !holdsControl {
            // 앞서 닫힌 창의 반환이 닿지 못해 남은 제어권.
            Task { await panel.control(id, ["op": "release", "owner": BrowserSession.person]) }
        }
    }

    /// 창이 닫혔거나 다른 세션으로 갔다. 이 창으로 얻은 제어권을 돌려준 뒤에 돌아온다. 여러 번 불러도 된다.
    /// 앱이 끝나면서 닫는 것은 사람이 닫은 것과 다르다. 청한 쪽은 `ending`을 듣는다.
    package func close(_ ending: PortalEnding = .closed) async {
        isShown = false
        closed = closed ?? ending
        showPictures(false)
        want(.rest, giving: ending)
        while let working { await working.value }
    }

    /// 사람이 아무것도 시키지 않았을 때 바라는 것.
    private var resting: PageWish { isShown && id.backend == .chromium ? .watch : .rest }

    /// 앞의 청을 그만두면 그 끝은 `ending`이다. 이미 나간 청의 끝은 그것이 정리된 뒤에 알린다.
    private func want(_ next: PageWish, giving ending: PortalEnding = .closed) {
        let given = wish.claim
        wish = next
        if let given, given !== next.claim {
            given.ending = ending
            if connection?.claim !== given, asked !== given, taken !== given { given.finish(ending) }
        }
        bring()
    }
}

// MARK: - 바라는 것에 맞추는 일

extension BrowserPageModel {
    private var isMet: Bool {
        switch wish {
        case .rest: connection == nil && taken == nil
        case .watch: connection != nil && connection?.claim == nil
        case .control(let claim): connection?.claim === claim || taken === claim
        }
    }

    /// 작업은 하나뿐이다. 한 걸음씩 가고, 앞의 연결이 정리되기 전에는 다음 연결을 만들지 않는다.
    private func bring() {
        guard working == nil, before != nil || !isMet else { return }
        working = Task {
            await before?.value
            before = nil
            while !isMet { await step() }
            if case .rest = wish, phase == .live || phase == .connecting, id.backend == .chromium { phase = .idle }
            working = nil
            // 답을 기다리는 동안 세션이 끝났거나 다시 열렸을 수 있다. 바뀐 것이 없으면 목록은 다시 알리지 않는다.
            noteWebKitOwner(in: panel.area)
        }
    }

    private func step() async {
        if let connection {
            // 연결이 그 자리에서 끝을 알릴 수도 있다.
            await withCheckedContinuation { settled in
                connection.settled = settled
                connection.link.end(connection.claim?.ending ?? .closed)
            }
        } else if let claim = taken {
            taken = nil
            await panel.control(id, ["op": "release", "owner": BrowserSession.person])
            claim.finish(claim.ending)
        } else if let claim = wish.claim, id.backend == .webkit {
            await takeWebKit(claim)
        } else {
            await connect()
        }
    }

    private func connect() async {
        let claim = wish.claim
        do {
            let options = try claim?.options
                ?? PortalOptions(session: id.name, owner: BrowserSession.person, isWatching: true)
            let display = LinkDisplay(model: self)
            let link = try await makeLink(options, display)
            // 연결을 만드는 동안 바라는 것이 바뀌었다. 시작하지 않은 연결은 가져온 것이 없다.
            guard isWanted(claim) else { return }
            if phase != .live { phase = .connecting }
            if claim != nil { refusal = nil }
            connection = PageConnection(link: link, display: display, claim: claim)
            page.link = link
            page.begin(options, keepsPicture: page.hasPicture)
            link.start()
        } catch {
            guard isWanted(claim) else { return }
            let ending = PortalEnding(error)
            wish = .rest
            phase = .failed(ending.reason ?? "")
            claim?.finish(ending)
        }
    }

    /// `claim`의 연결을 아직 바란다. 보기만 하는 연결에는 `claim`이 없다.
    private func isWanted(_ claim: PageClaim?) -> Bool {
        if case .rest = wish { return false }
        return wish.claim === claim
    }
}

// MARK: - 포털이 알리는 것

extension BrowserPageModel {
    func didOpen(_ status: PortalStatus, from display: LinkDisplay) {
        guard let connection, connection.display === display, isWanted(connection.claim) else { return }
        connection.isOpen = true
        phase = .live
        didRead(status, from: display)
        guard let claim = connection.claim else { return }
        panel.setHeld(id, true)
        page.takesInput = true
        page.focus()
        guard let opened = claim.opened else { return }
        claim.opened = nil
        if !opened() { want(resting, giving: .failed(message: "GestureHub cannot open a window now.")) }
    }

    func didReceive(_ frame: PortalFrame, from display: LinkDisplay) {
        guard connection?.display === display else { return }
        page.show(frame)
    }

    func didRead(_ status: PortalStatus, from display: LinkDisplay) {
        guard connection?.display === display else { return }
        if control != status.control { control = status.control }
        page.apply(status)
    }

    func didEnd(_ ending: PortalEnding, from display: LinkDisplay) {
        guard let ended = connection, ended.display === display else { return }
        let given = wish.claim
        let endedByItself = isWanted(ended.claim)
        connection = nil
        page.link = nil
        page.takesInput = false
        if ended.claim != nil {
            control = .agent
            panel.setHeld(id, false)
        }
        if ending.isSessionGone {
            wish = .rest
            phase = .ended
            if given !== ended.claim { given?.finish(ending) }
            Task { await panel.refresh() }
        } else if ended.claim != nil {
            refusal = ending.reason
            if endedByItself { wish = resting }
        } else if endedByItself, let reason = ending.reason {
            wish = .rest
            phase = .failed(reason)
        }
        ended.claim?.finish(ending)
        ended.settled?.resume()
        bring()
    }
}

// MARK: - WebKit

extension BrowserPageModel {
    /// 답은 청한 쪽의 것이다. 그사이 그만두었으면 다음 걸음이 돌려준다.
    private func takeWebKit(_ claim: PageClaim) async {
        refusal = nil
        asked = claim
        let isTaken = await panel.control(id, ["op": "take", "owner": BrowserSession.person])
        asked = nil
        if isTaken {
            taken = claim
        } else {
            if wish.claim === claim { wish = resting }
            claim.finish(.failed(message: panel.problem ?? ""))
        }
    }

    /// 세션이 끝나거나 다시 열리면 WebKit이 제어권을 거둔다. 같은 이름의 새 세션은 이 창의 것이 아니다.
    private func noteWebKitOwner(in area: BrowserPanelModel.Area) {
        guard let claim = taken, working == nil else { return }
        switch area {
        case .failed: return
        case .running(let state) where state.session(id)?.controller == .person(BrowserSession.person): return
        case .stopped, .running: break
        }
        taken = nil
        wish = resting
        claim.finish(.controlLost)
    }

    /// 이 앱 안의 페이지라서 그림만 뜬다. 세션의 차례, 세대, 유휴 시간은 그대로다.
    private func showPictures(_ shown: Bool) {
        pictures?.cancel()
        pictures = nil
        guard shown else { return }
        pictures = Task { [weak self, name = id.name] in
            while !Task.isCancelled {
                let taken = await WebKitWindow.picture(of: name)
                guard !Task.isCancelled, let self else { return }
                show(taken)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func show(_ taken: NSImage?) {
        if let taken { picture = taken }
        let next: Phase = taken != nil || WebKitWindow.find(id.name) != nil ? .live : .ended
        guard next != phase else { return }
        // 끝난 세션은 목록에서도 바로 사라진다.
        if next == .ended { Task { await panel.refresh() } }
        phase = next
    }
}
