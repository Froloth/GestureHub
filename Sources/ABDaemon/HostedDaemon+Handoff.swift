internal import ABCore
internal import ABProtocol

extension HostedDaemon {
    /// Approval is for a running browser and expires when that browser leaves.
    package func sessionPID(_ name: String) async -> Int32? {
        await sessions.list().first { $0.id.rawValue == name && $0.state == .running }?.browser.pid
    }
}
