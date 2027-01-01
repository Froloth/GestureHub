import ABPortal
import AppKit
import BrowserPanel
import Foundation
import GestureKit
import HubServer
import MacControl
import MacPanel
import SimulatorPanel

@MainActor
enum HubLaunch {
    private static var listener: HubListener?
    private static var signals: [DispatchSourceSignal] = []
    private static let termination = HubTermination()
    private static let quit = QuitOrder()

    /// 서버가 뜨기 전이나 Mac 영역이 멈춘 동안에는 영역이 없다.
    static func makeMacPanel() -> MacPanelModel { MacPanelModel { listener?.macArea } }

    /// 실기기의 선택과 허용은 이 프로세스의 서버가 쥔다.
    static func makeRealDevices() -> RealDevicesModel { RealDevicesModel { listener?.physical } }

    /// 권한은 Mac 영역이 돌지 않아도 읽고 요청한다. 영역이 돌면 새 프로세스의 확인을 더 쓴다.
    /// 잠금 파일은 `gesturectl`의 `AppHost.acquireLock()`이 쓰는 것과 같아야 한다.
    static func makePermissions() -> PermissionsModel {
        let lock = EngineEnvironment.shared.stateDirectory.appendingPathComponent("launch.lock")
        return PermissionsModel(system: .live(launchLock: lock) { listener?.macArea?.menu })
    }

    /// 읽는 일은 브라우저 영역을 띄우지 않는다. 영역은 에이전트의 첫 호출이 띄운다.
    static func makeBrowserWindows() -> BrowserWindows {
        let source = BrowserSource {
            guard let server = await server() else { return nil }
            guard let status = try await server.browserStatus() else {
                // 영역이 돌지 않아도 설정을 읽는다. 읽지 못하면 다음 호출도 실패한다.
                _ = try server.browserHome()
                return nil
            }
            return BrowserPanelState(agents: status.sessions, rows: status.rows, holders: status.holders, queues: status.queues)
        } call: { arguments in
            guard let server = await server() else { throw BrowserUnavailable() }
            return try await server.browserCall(arguments)
        } home: {
            guard let server = await server() else { throw BrowserUnavailable() }
            return try server.browserHome()
        }
        return BrowserWindows(panel: BrowserPanelModel(source: source)) { options, display in
            guard let server = listener else { throw BrowserUnavailable() }
            let home = try await Task.detached { try server.browserHome().path }.value
            return try PortalSession.hosted(options: options, home: home, dial: { try server.dialBrowser() }, display: display)
        }
    }

    private static func server() -> HubListener? { listener }

    private struct BrowserUnavailable: LocalizedError {
        var errorDescription: String? { String(localized: "브라우저 서버가 아직 뜨지 않았습니다") }
    }

    /// 브라우저 창이 쥔 제어권을 먼저 돌려준다. 쥔 것이 없으면 바로 끝내기로 간다.
    static func shouldTerminate() -> NSApplication.TerminateReply {
        guard let listener else { return .terminateNow }
        let reply: @MainActor @Sendable () -> Void = { NSApp.reply(toApplicationShouldTerminate: true) }
        return quit.request(returning: WorkspaceCoordinator.shared.browser.returnControl, finish: {
            termination.request(listener, reply: reply)
        }, reply: reply)
    }

    static func start() {
        guard listener == nil, let executable = Bundle.main.executableURL,
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        let client = executable.deletingLastPathComponent().appendingPathComponent("gesturectl")
        let environment = EngineEnvironment.shared
        let development = Bundle.main.bundleIdentifier == "dev.gesturehub.GestureHub.dev"
        guard !development || ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"]?.isEmpty == false else {
            return
        }
        let helpers = ProcessInfo.processInfo.arguments.contains("--device-helpers")
        do {
            try FileManager.default.createDirectory(at: environment.stateDirectory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let custom = development || environment.stateDirectoryOverride != nil ||
                ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"]?.isEmpty == false
            let support = custom ? environment.stateDirectory.appendingPathComponent("mac-cu") : nil
            let server = try HubListener(path: environment.hubSocketPath, client: client, version: version,
                                         helper: helpers ? client : nil,
                                         mac: .init(application: Bundle.main.bundleURL,
                                                    resources: Bundle.main.resourceURL ?? Bundle.main.bundleURL,
                                                    executable: executable, helper: client,
                                                    identifier: Bundle.main.bundleIdentifier ?? "", support: support))
            listener = server
            server.openPortals { request, answer in
                request.open(answer: answer) { options, isFromPerson, ended in
                    WorkspaceCoordinator.shared.browser.handOver(options, isFromPerson: isFromPerson, ended: ended)
                }
            }
            signals = [SIGTERM, SIGINT, SIGHUP].map { number in
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
                source.setEventHandler {
                    // terminateLater pumps a modal loop. Let the dispatch job return first.
                    RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
                }
                source.resume()
                return source
            }
        } catch {
            NSLog("Cannot listen on hub.sock: %@", String(describing: error))
        }
    }
}
