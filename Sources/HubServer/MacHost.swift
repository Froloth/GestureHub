import Foundation
import HubCatalog
import HubCore
import HubIPC
import HubMCP
package import MacControl
import Synchronization

/// Reserving daemon.sock includes a one-second ownership check. Only Mac readers
/// wait for this result. A failed reservation never starts the area.
package final class MacHost: Sendable {
    private final class Attempt: Sendable {
        let ready = DispatchGroup()
        let refusal = Mutex<(any Error)?>(nil)
    }

    private struct State {
        var area: HostedMac?
        var attempt: Attempt?
        var stopped = false
    }

    private let state = Mutex(State())
    private let start: @Sendable () throws -> HostedMac

    package init(start: @escaping @Sendable () throws -> HostedMac) {
        self.start = start
        _ = startIfNeeded()
    }

    private func startIfNeeded() -> Attempt? {
        let next = Attempt()
        let attempt = state.withLock { value -> Attempt? in
            guard !value.stopped, value.area == nil else { return nil }
            if let pending = value.attempt { return pending }
            next.ready.enter()
            value.attempt = next
            return next
        }
        guard attempt === next else { return attempt }
        Thread.detachNewThread { [self] in
            let area: HostedMac?
            do {
                area = try start()
            } catch {
                area = nil
                next.refusal.withLock { $0 = error }
            }
            let stopped = state.withLock { value in
                value.attempt = nil
                if !value.stopped { value.area = area }
                return value.stopped
            }
            next.ready.leave()
            if stopped { area?.stop {} }
        }
        return next
    }

    var currentArea: HostedMac? { state.withLock { $0.area } }

    func open(_ client: ClientConnection, channel: FrameChannel) throws -> MacReader {
        try open(client, list: .macCU, closed: { channel.close() }, write: { data in
            do {
                try channel.write(JSONEncoder().encode(HubReply(data)), deadline: .now() + 10)
            } catch { channel.close() }
        })
    }

    func open(_ client: ClientConnection, list: ToolList, closed: @escaping @Sendable () -> Void,
              write: @escaping @Sendable (Data) -> Void) throws -> MacReader {
        if let attempt = startIfNeeded() {
            guard attempt.ready.wait(timeout: .now() + 8) == .success else {
                throw HostFailure.unavailable("Mac control did not start within 8 seconds. Try again.")
            }
            if let reason = attempt.refusal.withLock({ $0 }) { throw reason }
        }
        let area = state.withLock { $0.stopped ? nil : $0.area }
        // open can wait for an earlier quit. Never hold the host mutex here.
        guard let session = area?.open(client, list, closed, write) else {
            throw HostFailure.unavailable("Mac control is stopping. Try again.")
        }
        return session
    }

    func stop(_ completion: @escaping @Sendable () -> Void) {
        let current = state.withLock { value in
            value.stopped = true
            return value.area
        }
        if let current { current.stop(completion) } else { completion() }
    }
}

/// The Mac reader submits work directly to AgentSession. LiveSessions only needs
/// to close the connection. In particular, its dispatch queue must not delay cancellation.
struct MacConnection: HubArea {
    let reader: MacReader

    func accepts(tool _: String, action _: String?) -> Bool { true }
    func prepare(_ frame: Data) throws -> (@Sendable () -> HubReply?)? {
        try reader.receive(frame)
        return nil
    }
    func close() { reader.end() }
    func shutdown(until _: DispatchTime) { close() }
}
