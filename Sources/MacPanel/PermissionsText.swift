import Foundation
import MacControl

/// 권한 탭, Mac 창, 메뉴가 함께 쓰는 말.
package enum PermissionsText {
    /// `권한`이라는 키는 시뮬레이터의 개인정보 보호 구역이 쓴다.
    package static var title: String { String(localized: "앱 권한", defaultValue: "권한") }

    static func name(of app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacing(/\.app$/, with: "")
    }

    static func access(_ access: MacMenu.Access) -> String {
        switch access {
        case .accessibility: String(localized: "손쉬운 사용")
        case .screenRecording: String(localized: "화면 기록")
        }
    }

    static func purpose(_ access: MacMenu.Access) -> String {
        switch access {
        case .accessibility: String(localized: "에이전트가 Mac 앱의 화면 요소를 읽고 조작할 때 필요합니다.")
        case .screenRecording: String(localized: "에이전트가 창의 그림을 볼 때 필요합니다.")
        }
    }

    static func status(_ status: AccessStatus?) -> String {
        switch status {
        case .allowed: String(localized: "허용됨")
        case .needsRestart: String(localized: "다시 시작하면 적용됨")
        case .missing: String(localized: "허용 안 됨")
        case nil: String(localized: "확인 중")
        }
    }

    static func status(_ status: AutomationStatus?) -> String {
        switch status {
        case .allowed: String(localized: "허용됨")
        case .denied: String(localized: "거부됨")
        case .notAsked: String(localized: "아직 묻지 않음")
        case .notRunning: String(localized: "실행 중이 아니어서 알 수 없음")
        case .failed(let code): String(localized: "확인하지 못함(오류 \(String(code)))")
        case nil: String(localized: "확인 중")
        }
    }

    static func problem(_ problem: PermissionProblem) -> String {
        switch problem {
        case .settingsNotOpened: String(localized: "시스템 설정을 열 수 없습니다.")
        case .notRelaunched: String(localized: "앱을 다시 시작하지 못했습니다.")
        case .notReset:
            String(localized: "초기화와 다시 시작을 준비하지 못했습니다. 바뀐 권한은 없습니다. GestureHub를 종료하고 다시 여세요.")
        case .browserNotOpened(let name): String(localized: "\(name)을(를) 열지 못해 권한을 요청하지 못했습니다.")
        }
    }

    /// 먼저 묻는 단추는 줄임표로 끝난다.
    static func resetButton(_ services: [PermissionService], asks: Bool) -> String {
        switch (services, asks) {
        case (PermissionService.allCases, _): String(localized: "모든 권한 초기화 후 다시 시작…")
        case ([.automation], true): String(localized: "자동화 권한 초기화 후 다시 시작…")
        case ([.automation], false): String(localized: "자동화 권한 초기화 후 다시 시작")
        case (_, true): String(localized: "권한 초기화 후 다시 시작…")
        case (_, false): String(localized: "권한 초기화 후 다시 시작")
        }
    }

    static func resetTitle(_ services: [PermissionService]) -> String {
        switch services {
        case [.accessibility]: String(localized: "손쉬운 사용 권한을 초기화하고 다시 시작할까요?")
        case [.screenRecording]: String(localized: "화면 기록 권한을 초기화하고 다시 시작할까요?")
        case [.automation]: String(localized: "브라우저 자동화 권한을 초기화하고 다시 시작할까요?")
        default: String(localized: "모든 권한을 초기화하고 다시 시작할까요?")
        }
    }

    static func resetMessage(_ services: [PermissionService]) -> String {
        services.count > 1
            ? String(localized: "손쉬운 사용, 화면 기록, 브라우저 자동화를 모두 다시 허용해야 합니다. 진행 중인 에이전트 작업은 중단됩니다.")
            : String(localized: "이 권한을 다시 허용해야 합니다. 진행 중인 에이전트 작업은 중단됩니다.")
    }

    /// 메뉴 항목 하나. 빠진 권한을 이름으로 말한다.
    package static func menuTitle(_ state: PermissionsState) -> String {
        guard state.missing.isEmpty else {
            let names = state.missing.map(access).joined(separator: ", ")
            return String(localized: "권한 설정(\(names) 필요)…")
        }
        return state.needsRestart ? String(localized: "권한 설정(다시 시작 필요)…") : String(localized: "권한 설정…")
    }
}
