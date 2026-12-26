import ABChromium
package import ABCore
import ABDaemon
import ABSystem
package import BrowserKit
package import Foundation
package import HubCore
package import HubIPC
import Synchronization

/// Only BrowserService publishes a generation. A completed stop releases both locks even if
/// the client that asked for it still retains the generation while sending its acknowledgement.
package final class HostedBrowser: Sendable {
    package let area: BrowserArea
    package let settings: BrowserSettings
    let service: AutomatedChromeExtension
    private let configuration: DaemonConfiguration
    private let locks: Mutex<DaemonLocks?>

    @available(*, noasync)
    package init(settings: BrowserSettings, build: String) throws {
        self.settings = settings
        let environment = HostEnvironment.browser.merging(settings.environment) { _, value in value }
        let paths = try AppPaths.resolve(environment: environment, userHome: CurrentProcess.userHomeDirectory)
        let retired = settings.importsRetiredProfiles
            ? AppPaths.retiredHome(userHome: CurrentProcess.userHomeDirectory) : nil
        configuration = try DaemonConfiguration(paths: paths, buildID: build, environment: environment,
                                                retiredHome: retired)
        let reservation = try DaemonLocks(home: settings.home, defaultHome: settings.defaultHome)
        locks = Mutex(reservation)
        service = AutomatedChromeExtension(configuration: configuration)
        area = try BrowserArea(home: settings.home, service: service, queue: AreaCoordination())
    }

    package func serve(
        _ channel: FrameChannel, frames: AsyncStream<Data>, client: ClientConnection, pin: String?,
        hooks: (cancelled: @Sendable () -> Bool, stop: @Sendable () -> Bool)
    ) async {
        guard let daemon = service.current else { channel.close(); return }
        let peer = PeerProcess(pid: client.pid, startTime: processStartTime(client.pid))
        await daemon.serveHosted(channel, frames: frames, client: (peer, client.id.string),
                                 hooks: hooks) { self.pinError(pin) }
    }

    package func sessionPID(_ name: String) async -> Int32? {
        await service.current?.sessionPID(name)
    }

    package func pinError(_ pin: String?) -> ABError? {
        do {
            try check(pin: pin)
            return nil
        } catch {
            return error
        }
    }

    private func check(pin: String?) throws(ABError) {
        guard let pin, !pin.isEmpty else { return }
        let selected: BrowserExecutable
        do {
            selected = try BrowserLocator.locate(
                explicitPath: nil, environment: configuration.environment, home: configuration.paths.home
            ) { FileManager.default.isExecutableFile(atPath: $0) }
        } catch {
            throw ABError(.invalidArguments, "Cannot match browser pin \(pin) in GestureHub. \(error.message)")
        }
        let expected = BrowserSettings.real(URL(fileURLWithPath: pin))
        guard expected == BrowserSettings.real(URL(fileURLWithPath: selected.path))
        else {
            throw ABError(.invalidArguments, "Browser pin \(pin) differs from GestureHub's \(selected.path)")
        }
    }

    @available(*, noasync)
    package func stop(until deadline: DispatchTime) {
        // Neither synchronous drain can run on the cooperative pool. Keep both locks until both have ended.
        let engines = DispatchGroup()
        engines.enter()
        Thread.detachNewThread { [area] in
            area.closeSessions(until: deadline)
            engines.leave()
        }
        service.stop(until: deadline)
        engines.wait()
    }

    package func releaseLocks() { locks.withLock { $0 = nil } }
}
