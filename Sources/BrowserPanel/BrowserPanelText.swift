import ABPortal
import Foundation

/// 창과 메뉴가 함께 쓰는 말.
enum BrowserPanelText {
    static func backend(_ backend: BrowserSession.Backend) -> String {
        switch backend {
        case .chromium: "Chromium"
        case .webkit: "WebKit"
        }
    }

    static func controller(_ controller: BrowserSession.Controller) -> String {
        switch controller {
        case .agent(let label): String(localized: "에이전트 사용 중 · \(label)")
        case .person(BrowserSession.person): String(localized: "이 앱에서 제어 중")
        case .person(let name): String(localized: "사람이 제어 중 · \(name)")
        case .awaitsPerson: String(localized: "에이전트가 사람의 도움을 기다립니다")
        case .nobody: String(localized: "조작하는 에이전트 없음")
        }
    }

    static func use(_ use: BrowserUse) -> String {
        let name =
            switch use.id {
            case "apple_events": String(localized: "내 브라우저(Apple 이벤트)")
            case "extension": String(localized: "내 Chrome(확장 프로그램)")
            case "devtools": String(localized: "개발자 도구용 Chrome")
            default: use.id
            }
        return use.holder.map { "\(name) · \($0)" } ?? name
    }

    static func waiting(_ waiters: [String]) -> [String] {
        waiters.enumerated().map { String(localized: "대기 #\($0.offset + 1) · \($0.element)") }
    }

    static func gate(_ label: PortalGateLabel) -> String? {
        switch label {
        case .captcha: String(localized: "보안 확인 필요")
        case .auth: String(localized: "로그인 필요")
        case .otp: String(localized: "추가 인증 필요")
        case .payment: String(localized: "결제 확인 필요")
        case .cleared: String(localized: "인증 통과됨")
        case .page: nil
        }
    }

    /// 다른 터미널이 쥔 제어권을 돌려주는 명령.
    static func returnCommand(_ id: BrowserSession.ID, person: String) -> String {
        "browserctl browser --backend \(id.backend.rawValue) --session \(id.name) control release --owner \(person)"
    }

    /// 실패한 까닭의 전체 글.
    static func reason(_ error: any Error) -> String { PortalEnding(error).reason ?? "" }
}

extension BrowserPlace {
    /// 창 제목.
    package var title: String {
        switch self {
        case .session(let id): id.name
        case .ownBrowser: String(localized: "내 브라우저")
        }
    }
}
