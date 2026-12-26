internal import ABCore
internal import ABDaemon
internal import ABSystem
public import BrowserKit
internal import Darwin
internal import Foundation
internal import Synchronization

/// `browserctl daemon`: BrowserKit's daemon with the automated Chrome engine, on the home both share.
/// Exits with status 2 when a setting is invalid, before it takes the lock.
public func runHubDaemon(
    executable: String,
    menu: DaemonActivity? = nil
) -> Never {
    let environment = CurrentProcess.environment
    let configuration: DaemonConfiguration
    do {
        let paths = try AppPaths.resolve(environment: environment, userHome: CurrentProcess.userHomeDirectory)
        configuration = try DaemonConfiguration(
            paths: paths, buildID: BuildIdentity.ofExecutable(atPath: executable), environment: environment,
            retiredHome: AppPaths.retiredHomeToCopy(
                environment: environment, userHome: CurrentProcess.userHomeDirectory))
    } catch {
        FileHandle.standardError.write(Data("browserctl daemon: \(error.message)\n".utf8))
        exit(ExitCode.usage.rawValue)
    }
    let idle = configuration.idleExitAfter.components
    let shutdown = ShutdownRequest()
    let socket = configuration.paths.socketPath
    runBrowserDaemon(
        home: BrowserHome(folder: URL(fileURLWithPath: configuration.paths.home)),
        idleSeconds: Double(idle.seconds) + Double(idle.attoseconds) / 1e18,
        daemonExtension: AutomatedChromeExtension(configuration: configuration, shutdown: shutdown), menu: menu
    ) { area in
        AutomatedChromeExtension.log("listening pid=\(getpid()) build=\(configuration.buildID)")
        let signals = Mutex([SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { shutdown.trigger() }
            source.resume()
            return source
        })
        Thread.detachNewThread {
            signals.withLock { sources in
                withExtendedLifetime(sources) { waitFor { await shutdown.requested() } }
            }
            area.stop()
            unlink(socket)
            exit(0)
        }
    }
}
