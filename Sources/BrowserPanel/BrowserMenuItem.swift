package import SwiftUI

/// 메뉴의 브라우저 구역을 값으로 만든다. 메뉴를 열지 않고도 검사할 수 있다.
package enum BrowserMenuItem: Equatable, Sendable {
    case text(String)
    case open(String, BrowserPlace)
}

extension BrowserPanelModel.Area {
    package var menuItems: [BrowserMenuItem] {
        switch self {
        case .stopped: [.text(String(localized: "브라우저가 실행 중이 아닙니다"))]
        case .failed(let reason): [.text(String(localized: "브라우저 상태를 읽지 못함: \(reason)"))]
        case .running(let state): state.menuItems
        }
    }
}

extension BrowserPanelState {
    var menuItems: [BrowserMenuItem] {
        var items = agents.map { BrowserMenuItem.text($0.label) }
        for session in sessions {
            let name = "\(session.id.name) · \(BrowserPanelText.backend(session.id.backend))"
            items.append(.open("\(name) · \(BrowserPanelText.controller(session.controller))", .session(session.id)))
            items += BrowserPanelText.waiting(session.waiters).map { .text("  " + $0) }
        }
        for use in uses {
            items.append(.text(BrowserPanelText.use(use)))
            items += BrowserPanelText.waiting(use.waiters).map { .text("  " + $0) }
        }
        return items.isEmpty ? [.text(String(localized: "열린 브라우저 세션 없음"))] : items
    }
}

/// 메뉴 막대 항목의 브라우저 구역.
package struct BrowserMenuContent: View {
    @ObservedObject private var model: BrowserPanelModel
    private let open: (BrowserPlace) -> Void

    package init(model: BrowserPanelModel, open: @escaping (BrowserPlace) -> Void) {
        self.model = model
        self.open = open
    }

    package var body: some View {
        ForEach(Array(model.area.menuItems.enumerated()), id: \.offset) { _, item in
            switch item {
            case .text(let title): Text(verbatim: title)
            case let .open(title, place): Button(title) { open(place) }
            }
        }
        Button("내 브라우저 탭…") { open(.ownBrowser) }
    }
}
