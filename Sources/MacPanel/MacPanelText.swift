import AppKit
import Foundation
import MacControl

/// 창과 메뉴가 함께 쓰는 말.
@MainActor
enum MacPanelText {
    static func resource(_ resource: MacPanelState.Resource) -> String {
        switch resource {
        case .focus: String(localized: "데스크톱 포커스")
        case .approval: String(localized: "앱 사용 승인")
        case .tutor: String(localized: "튜터")
        case .app(let key): app(key)
        case .browser(let engine): String(localized: "브라우저 · \(engine)")
        case .device(let id): id
        }
    }

    /// 조정자는 앱을 번들 ID나 이름의 소문자로 부른다.
    static func app(_ key: String) -> String {
        guard let url = url(key) else { return key }
        return FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: "")
    }

    static func icon(_ key: String) -> NSImage? {
        url(key).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private static func url(_ key: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) }

    static func tool(_ name: String) -> String {
        switch name {
        case "act": String(localized: "앱 조작")
        case "get_app_state": String(localized: "창 읽기")
        case "browser": String(localized: "브라우저")
        case "tutor": String(localized: "튜터")
        default: name
        }
    }

    static func activity(_ activity: MacSession.Activity) -> String {
        switch activity {
        case .idle: String(localized: "대기 중(유휴)")
        case let .running(tool, target, _):
            [self.tool(tool), target.isEmpty ? nil : app(target)].compactMap(\.self).joined(separator: " · ")
        case let .waiting(resource, position, _):
            String(localized: "대기 #\(position) · \(self.resource(resource))")
        }
    }

    static func mode(_ name: String) -> String {
        switch name {
        case "input": String(localized: "조작 방식")
        case "show": String(localized: "작업 표시")
        default: name
        }
    }

    static func value(_ value: String, of mode: String) -> String {
        switch (mode, value) {
        case ("input", "auto"): String(localized: "뒤에서 조작하고, 안 될 때만 앞으로")
        case ("input", "background"): String(localized: "항상 뒤에서 조작")
        case ("input", "foreground"): String(localized: "항상 앞으로 가져와 조작")
        case ("show", "glow"): String(localized: "빛과 포인터")
        case ("show", "steps"): String(localized: "빛과 포인터, 목표와 단계")
        case ("show", "off"): String(localized: "표시 안 함")
        default: value
        }
    }
}
