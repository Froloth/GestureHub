import AppKit
package import Foundation
import HubCore
package import MacControl

/// 권한 화면이 macOS에 묻고 시키는 일. 검사는 이것을 바꿔 끼우므로 실제 권한을 건드리지 않는다.
package struct PermissionSystem: Sendable {
    /// 읽는 일. 아무것도 묻지 않는다.
    package var accessibility: @Sendable () -> Bool
    package var screenRecording: @Sendable () -> Bool
    /// 켜진 뒤에 받은 화면 기록은 새 프로세스만 안다. 최대 5초 막힌다. Mac 영역이 돌지 않으면 없다.
    package var newProcessScreenRecording: @MainActor @Sendable () -> (@Sendable () -> Bool)?
    package var browsers: @Sendable () -> [PermissionBrowser]
    /// macOS가 사람의 답을 기다리는 동안 막힐 수 있다.
    package var automation: @Sendable (PermissionBrowser) -> Int32

    /// 사람이 눌렀을 때만 하는 일.
    package var ask: @MainActor @Sendable (MacMenu.Access) -> Void
    package var requestAutomation: @Sendable (PermissionBrowser) async -> Int32
    package var open: @MainActor @Sendable (PermissionPane) -> Bool
    package var reveal: @MainActor @Sendable () -> Void
    package var relaunch: @MainActor @Sendable ([PermissionService]) throws -> Void
}

extension PermissionSystem {
    /// 이 앱과 이 Mac. `launchLock`은 클라이언트가 앱을 띄울 때 쥐는 파일이다.
    @MainActor
    package static func live(_ application: URL = Bundle.main.bundleURL, launchLock: URL,
                             ask: @escaping @MainActor @Sendable (MacMenu.Access) -> Void = { MacMenu.ask($0) },
                             menu: @escaping @MainActor @Sendable () -> MacMenu?) -> Self {
        Self(
            accessibility: { PermissionGate.shared.accessibilityGranted },
            screenRecording: { PermissionGate.shared.screenRecordingGranted },
            newProcessScreenRecording: {
                guard let running = menu() else { return nil }
                return { running.isGranted(.screenRecording) }
            },
            browsers: { installedBrowsers() },
            automation: { PermissionGate.shared.automationStatus($0.id) },
            // 떠 있는 안내는 시스템 설정을 한 번 더 열고 앱을 끌어다 놓으라는 말을 되풀이하므로 쓰지 않는다.
            ask: ask,
            requestAutomation: { await requestAutomation($0) },
            open: { pane in pane.url.map { NSWorkspace.shared.open($0) } ?? false },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([application]) },
            relaunch: { services in
                try PermissionRelaunch(
                    identifier: Bundle.main.bundleIdentifier, application: application, process: getpid(),
                    lock: launchLock, defaults: .standard, run: { try $0.start() }, quit: { quit() }
                ).start(resetting: services)
            }
        )
    }

    private static func installedBrowsers() -> [PermissionBrowser] {
        PermissionBrowser.supported.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { url in
                PermissionBrowser(id: id, name: PermissionsText.name(of: url))
            }
        }
    }

    /// 확인 창은 아직 시트로 붙어 있고, 붙은 시트는 앱이 끝나는 것을 막는다.
    @MainActor
    private static func quit() {
        RunLoop.main.perform(inModes: [.common]) {
            MainActor.assumeIsolated {
                for window in NSApp.windows { window.preventsApplicationTerminationWhenModal = false }
                NSApp.terminate(nil)
            }
        }
    }

    /// 꺼진 브라우저를 뒤에서 열고, macOS가 사람에게 묻게 한다.
    private static func requestAutomation(_ browser: PermissionBrowser) async -> Int32 {
        guard await openBrowser(browser.id) else { return Int32(procNotFound) }
        return await askOnceReady(read: { PermissionGate.shared.automationStatus(browser.id) },
                                  ask: { PermissionGate.shared.requestAutomation(browser.id) })
    }

    /// 막 열린 브라우저는 잠시 -600으로 답한다. 묻지 않는 읽기로 기다리고, 묻는 일은 한 번만 한다.
    static func askOnceReady(
        read: @escaping @Sendable () -> Int32, ask: @escaping @Sendable () -> Int32,
        tries: Int = 20, pause: Duration = .milliseconds(500)
    ) async -> Int32 {
        for attempt in 1...tries {
            if AutomationStatus(await offMain(read)) != .notRunning { return await offMain(ask) }
            if attempt < tries { try? await Task.sleep(for: pause) }
        }
        return Int32(procNotFound)
    }

    private static func openBrowser(_ id: String) async -> Bool {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        return await withCheckedContinuation { done in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                done.resume(returning: error == nil)
            }
        }
    }
}

/// 오래 막힐 수 있는 일이라 Swift 동시성의 스레드에 두지 않는다.
func offMain<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
    await withCheckedContinuation { done in
        DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) }
    }
}
