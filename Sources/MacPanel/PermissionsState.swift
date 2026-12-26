import CoreServices
package import Foundation
package import MacControl

/// 손쉬운 사용이나 화면 기록의 상태.
package enum AccessStatus: Equatable, Sendable {
    case allowed
    /// 시스템 설정에서는 켰지만 이 프로세스는 다시 시작해야 쓸 수 있다.
    case needsRestart
    case missing
}

/// 화면 기록의 `앱 다시 시작`. 허용된 권한에는 필요 없고, 다시 시작만 남았으면 그것이 할 일이다.
enum RestartOffer {
    case hidden, plain, main

    init(_ status: AccessStatus?) {
        self = switch status {
        case .allowed: .hidden
        case .needsRestart: .main
        case .missing, nil: .plain
        }
    }
}

/// 한 브라우저에 Apple Events를 보내도 되는지에 대한 macOS의 답.
package enum AutomationStatus: Equatable, Sendable {
    case allowed, denied, notAsked
    /// macOS는 실행 중인 브라우저에 대해서만 답한다.
    case notRunning
    case failed(Int32)

    package init(_ status: Int32) {
        self = switch Int(status) {
        case Int(noErr): .allowed
        case errAEEventNotPermitted: .denied
        case errAEEventWouldRequireUserConsent: .notAsked
        case procNotFound: .notRunning
        default: .failed(status)
        }
    }
}

package struct PermissionBrowser: Hashable, Identifiable, Sendable {
    /// `apple_events` 엔진이 다루는 브라우저. `AppleBrowser`의 번들 ID와 같아야 한다.
    package static let supported = [
        "com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "com.brave.Browser",
        "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium"
    ]

    package let id: String
    package let name: String

    package init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// `tccutil`이 아는 이름.
package enum PermissionService: String, CaseIterable, Sendable {
    case accessibility = "Accessibility"
    case screenRecording = "ScreenCapture"
    case automation = "AppleEvents"
}

/// 창, 설정, 메뉴가 함께 읽는 권한의 한 순간.
package struct PermissionsState: Equatable, Sendable {
    package struct Browser: Equatable, Identifiable, Sendable {
        package let browser: PermissionBrowser
        /// 아직 읽지 않았으면 없다.
        package var status: AutomationStatus?
        package var id: String { browser.id }

        package init(_ browser: PermissionBrowser, status: AutomationStatus?) {
            self.browser = browser
            self.status = status
        }
    }

    /// 확인하지 않은 권한은 없다.
    package var access: [MacMenu.Access: AccessStatus] = [:]
    /// 읽기 전에는 없고, 설치된 브라우저가 없으면 비어 있다.
    package var browsers: [Browser]?
    /// macOS가 사람의 답을 기다리는 브라우저.
    package var asking: Set<String> = []

    package init() {}

    package var missing: [MacMenu.Access] { MacMenu.Access.allCases.filter { access[$0] == .missing } }
    package var needsRestart: Bool { access.values.contains(.needsRestart) }

    /// 여러 권한이나 지금 듣는 권한을 지우는 일은 먼저 묻는다.
    package func asksBeforeReset(_ services: [PermissionService]) -> Bool {
        services.count > 1 || services.contains { service in
            switch service {
            case .accessibility: access[.accessibility] == .allowed
            case .screenRecording: access[.screenRecording].map { $0 != .missing } ?? false
            case .automation: browsers?.contains { $0.status == .allowed } ?? false
            }
        }
    }
}

package enum PermissionPane: Sendable {
    case accessibility, screenRecording, automation

    package var url: URL? {
        switch self {
        case .accessibility: MacMenu.Access.accessibility.settings
        case .screenRecording: MacMenu.Access.screenRecording.settings
        case .automation: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        }
    }
}

extension MacMenu.Access {
    var pane: PermissionPane { self == .accessibility ? .accessibility : .screenRecording }
    var service: PermissionService { self == .accessibility ? .accessibility : .screenRecording }
}

/// 권한 화면에서 사람이 할 수 있는 일.
package enum PermissionAction: Equatable, Sendable {
    case request(MacMenu.Access)
    case openSettings(PermissionPane)
    case requestAutomation(PermissionBrowser)
    case revealApp
    /// 이 권한들을 초기화하고 앱을 다시 시작한다. 비어 있으면 다시 시작만 한다.
    case relaunch(resetting: [PermissionService])
}

package enum PermissionProblem: Equatable, Sendable {
    case settingsNotOpened, notRelaunched
    /// 초기화도 하지 못했다.
    case notReset
    case browserNotOpened(String)
}
