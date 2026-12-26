import ABPortal

/// 이 창으로 청한 제어 하나. 넘김이 청했으면 끝을 한 번 알린다.
@MainActor
final class PageClaim {
    let options: PortalOptions
    /// 제어권을 얻은 뒤 한 번. 창을 열지 못하면 거짓이다.
    var opened: (() -> Bool)?
    /// 그만두기로 했을 때의 끝.
    var ending = PortalEnding.closed
    private var ended: ((PortalEnding) -> Void)?

    init(_ options: PortalOptions, opened: (() -> Bool)? = nil, ended: ((PortalEnding) -> Void)? = nil) {
        self.options = options
        self.opened = opened
        self.ended = ended
    }

    func finish(_ ending: PortalEnding) {
        defer { ended = nil }
        ended?(ending)
    }
}

/// 이 창이 바라는 것. 일어나는 일은 모두 이 값만 바꾼다. 연결은 `bring()`의 작업 하나가 맞춘다.
enum PageWish {
    case rest, watch
    case control(PageClaim)

    var claim: PageClaim? {
        guard case .control(let claim) = self else { return nil }
        return claim
    }
}

@MainActor
final class PageConnection {
    let link: any PortalLink
    let display: LinkDisplay
    /// 보기만 하는 연결에는 없다.
    let claim: PageClaim?
    var isOpen = false
    var settled: CheckedContinuation<Void, Never>?

    init(link: any PortalLink, display: LinkDisplay, claim: PageClaim?) {
        self.link = link
        self.display = display
        self.claim = claim
    }
}

/// 어느 연결이 알리는지 가린다. 끝난 연결이 늦게 보낸 것은 버린다.
@MainActor
final class LinkDisplay: PortalDisplay {
    private weak var model: BrowserPageModel?

    init(model: BrowserPageModel) { self.model = model }

    func portalDidOpen(_ status: PortalStatus) { model?.didOpen(status, from: self) }
    func portalDidReceive(_ frame: PortalFrame) { model?.didReceive(frame, from: self) }
    func portalDidRead(_ status: PortalStatus) { model?.didRead(status, from: self) }
    func portalDidEnd(_ ending: PortalEnding) { model?.didEnd(ending, from: self) }
}
