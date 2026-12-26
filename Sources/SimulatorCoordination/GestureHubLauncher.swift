import Foundation
import GestureCore

/// MCP/CLI가 시뮬레이터 작업을 시작할 때 상주 메뉴바 앱을 조용히 띄운다.
/// 번들 식별자와 앱 이름은 `EngineEnvironment.shared`를 통해 외부 호스트에 맞게 바꿀 수 있다.
public enum GestureHubLauncher {
    public static var bundleIdentifier: String {
        get { EngineEnvironment.shared.companionAppBundleIdentifier }
        set { EngineEnvironment.shared.companionAppBundleIdentifier = newValue }
    }

    public static var appName: String {
        get { EngineEnvironment.shared.companionAppName }
        set { EngineEnvironment.shared.companionAppName = newValue }
    }

    public static func shouldAutoLaunch(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        EngineEnvironment.shared.shouldAutoLaunchCompanionApp(environment: environment)
    }

    public static func appBundleURL(executablePath: String = CommandLine.arguments.first ?? "") -> URL? {
        EngineEnvironment.shared.companionAppBundleURL(executablePath: executablePath)
    }

    public static func isAppRunning() -> Bool {
        EngineEnvironment.shared.isCompanionAppRunning()
    }

    public static func ensureMenuBarAppRunning(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        executablePath: String = CommandLine.arguments.first ?? ""
    ) {
        EngineEnvironment.shared.ensureCompanionMenuBarAppRunning(
            environment: environment,
            executablePath: executablePath
        )
    }
}
