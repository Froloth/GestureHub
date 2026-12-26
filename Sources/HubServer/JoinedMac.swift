import Foundation
import HubCatalog
import HubCore
import HubMCP
import MacControl
import Synchronization

/// Like a browser generation, a Mac reader may end while the joined socket lives.
/// The app never opens one for a simulator-only conversation.
final class JoinedMac: Sendable {
    final class Generation: Sendable {
        let id = UUID()
        let ended = Mutex(false)
        var stopped: Bool { ended.withLock { $0 } }
    }

    struct Lease: Sendable {
        let reader: MacReader
        let generation: Generation
    }

    private struct State {
        var generation = Generation()
        var reader: MacReader?
        var closed = false
    }

    typealias Open = @Sendable (@escaping @Sendable () -> Void, @escaping @Sendable (Data) -> Void) throws -> MacReader
    private let open: Open
    private let calls: JoinedCalls
    // A browser worker and live help can also be the first caller. Serialize the
    // blocking, synchronous open, never the calls or cancellation on that reader.
    private let opening = DispatchQueue(label: "hub.mac.open", qos: .userInitiated)
    private let submitting = DispatchQueue(label: "hub.mac.submit", qos: .userInitiated)
    private let state = Mutex(State())

    convenience init(_ host: MacHost?, client: ClientConnection, calls: JoinedCalls) {
        self.init(calls: calls) { closed, write in
            guard let host else { throw HostFailure.unavailable("No Mac host is configured.") }
            return try host.open(client, list: .new, closed: closed, write: write)
        }
    }

    init(calls: JoinedCalls, open: @escaping Open) {
        self.calls = calls
        self.open = open
    }

    func acquire() throws -> Lease {
        if let current = current() { return current }
        return try opening.sync {
            if let current = current() { return current }
            let token = state.withLock { $0.generation }
            guard !token.stopped else { throw Self.off("The connection ended.") }
            let reader: MacReader
            do {
                reader = try open({ [weak self] in
                    self?.retire(token)
                }, { [calls] data in
                    calls.receive(HubReply(data), from: .mac(token.id))
                })
            } catch let error as LegacyDaemonGuard.Failure {
                throw Self.off(error.reason, cure: error.cure)
            } catch {
                throw Self.off(error.localizedDescription)
            }
            let installed = state.withLock { value in
                guard !value.closed, value.generation === token else { return false }
                value.reader = reader
                return true
            }
            guard installed else { reader.end(); throw Self.off("The session ended.") }
            return Lease(reader: reader, generation: token)
        }
    }

    private func current() -> Lease? {
        state.withLock { value in value.reader.map { Lease(reader: $0, generation: value.generation) } }
    }

    private struct Off: LocalizedError {
        let state: LiveState
        var errorDescription: String? { state.text }
    }

    private static func off(_ reason: String, cure: String = "Call again.") -> Off {
        let detail = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
        return Off(state: .unavailable(reason: "Mac control is not running: " + detail,
                                       cure: cure))
    }

    func live(_ needs: [Requirement]) -> LiveState {
        do {
            let lease = try acquire()
            return lease.reader.live(needs)
        } catch let failure as Off {
            return failure.state
        } catch {
            return .unavailable(reason: error.localizedDescription, cure: "Try again after reopening.")
        }
    }

    func submit(_ frame: Data, id: Any) {
        let token = state.withLock { $0.generation }
        guard let ticket = calls.begin(id, in: .mac(token.id)) else { return }
        submitting.async { [self] in
            do {
                guard !token.stopped else { throw Self.off("The session ended.") }
                let lease = try acquire()
                guard lease.generation === token else { throw Self.off("The session ended.") }
                guard !calls.cancelled(ticket) else { calls.fail(ticket, "Cancelled", code: -32800); return }
                try lease.reader.receive(frame)
            } catch { calls.fail(ticket, error.localizedDescription) }
        }
    }

    func cancel(_ note: Data, ticket: JoinedCalls.Ticket) {
        // Submit in reader order even if cancellation raced the first open.
        submitting.async { [self] in
            // An earlier submit either delivered the frame or completed it locally.
            guard let lease = current(), ticket.area == .mac(lease.generation.id),
                  calls.outstanding(ticket) else { return }
            try? lease.reader.receive(note)
        }
    }

    private func retire(_ token: Generation) {
        token.ended.withLock { $0 = true }
        let reader = state.withLock { value -> MacReader? in
            guard value.generation === token else { return nil }
            defer {
                value.reader = nil
                if !value.closed { value.generation = Generation() }
            }
            return value.reader
        }
        reader?.end()
        // A slow socket must not delay the other Mac drain callbacks.
        submitting.async { [calls] in calls.endMac(token.id) }
    }

    func close() {
        let (token, reader) = state.withLock { value in
            value.closed = true
            defer { value.reader = nil }
            return (value.generation, value.reader)
        }
        token.ended.withLock { $0 = true }
        reader?.end()
    }
}
