import ABCore
import BrowserKit
import Foundation
import HubCore
import HubDaemon
import HubMCP
import Synchronization

/// The listener and AppKit ask about shutdown synchronously, including from a modal loop.
/// Keep only phase transitions under the mutex. Never wait for an engine, connection or lock under it.
final class BrowserService: Sendable {
    private struct Client: Sendable {
        let cancel: @Sendable () -> Void
    }

    final class Generation: Sendable {
        let host: HostedBrowser
        let starter: Int32
        let drained = DispatchGroup()
        let ended = DispatchGroup()
        private let clients = Mutex<[ConnectionID: Client]?>([:])

        init(_ host: HostedBrowser, starter: Int32) {
            self.starter = starter
            self.host = host
            ended.enter()
        }

        func attach(_ id: ConnectionID, cancel: @escaping @Sendable () -> Void) throws {
            try clients.withLock { active in
                guard active != nil else { throw BrowserService.stopping }
                drained.enter()
                active?[id] = Client(cancel: cancel)
            }
        }

        func detach(_ id: ConnectionID) {
            clients.withLock { $0?[id] = nil }
            drained.leave()
        }

        func drain(until deadline: DispatchTime) {
            let stops = clients.withLock { active in
                defer { active = nil }
                return active ?? [:]
            }
            for client in stops.values { client.cancel() }
            host.stop(until: deadline)
            // A worker past its deadline keeps both locks. Never expose a second writer.
            drained.wait()
            host.releaseLocks()
        }
    }

    private final class Attempt: Sendable {
        let done = DispatchGroup()
        let result = Mutex<Result<Generation, any Error>?>(nil)
    }

    private enum Phase: Sendable {
        case idle, opening(Attempt), ready(Generation), closing(Generation)
    }
    private struct State: Sendable {
        var phase = Phase.idle
        var quitting: DispatchTime?
    }

    private let state = Mutex(State())
    private let settings: @Sendable () throws -> BrowserSettings
    private let build: String
    let portal = PortalDesk()
    /// For `help` of all connections, so a question that hangs holds one thread and not one for each of them.
    let patience = Patience()
    private static let stopping = HostFailure.unavailable("The browser service is stopping. Try again.")

    init(build: String, settings: @escaping @Sendable () throws -> BrowserSettings) {
        self.settings = settings
        self.build = build
    }

    /// The running service. Asking for it starts none.
    var current: Generation? {
        state.withLock { value in
            if case .ready(let generation) = value.phase { generation } else { nil }
        }
    }

    func readSettings() throws -> BrowserSettings { try current?.host.settings ?? settings() }

    var needsDrain: Bool {
        state.withLock { value in
            if case .idle = value.phase { return false }
            return true
        }
    }

    /// The first socket thread starts the service. Other readers join that exact result, including failure.
    @available(*, noasync)
    func open(starts: Bool, home: String?, pid: Int32) throws -> Generation? {
        if starts, let home { try readSettings().check(home: home) }
        let generation = try open(starts: starts, pid: pid, until: .now() + 10)
        if let home { try generation?.host.settings.check(home: home) }
        return generation
    }

    @available(*, noasync)
    private func open(starts: Bool, pid: Int32, until deadline: DispatchTime) throws -> Generation? {
        let mine = Attempt()
        let phase = try state.withLock { value -> Phase in
            guard value.quitting == nil else { throw Self.stopping }
            if case .idle = value.phase, starts {
                mine.done.enter()
                value.phase = .opening(mine)
            }
            return value.phase
        }
        switch phase {
        case .idle: return nil
        case .ready(let generation): return generation
        case .closing(let old):
            guard starts else { return nil }
            guard old.ended.wait(timeout: deadline) == .success, DispatchTime.now() < deadline else {
                throw Self.stopping
            }
            return try open(starts: true, pid: pid, until: deadline)
        case .opening(let attempt):
            return try join(attempt, starting: attempt === mine, pid: pid, until: deadline)
        }
    }

    @available(*, noasync)
    private func join(_ attempt: Attempt, starting: Bool, pid: Int32, until deadline: DispatchTime)
    throws -> Generation? {
        if starting {
            let result = Result { Generation(try HostedBrowser(settings: settings(), build: build), starter: pid) }
            state.withLock { value in
                switch result {
                case .success(let generation): value.phase = .ready(generation)
                case .failure: value.phase = .idle
                }
            }
            attempt.result.withLock { $0 = result }
            attempt.done.leave()
        } else if attempt.done.wait(timeout: deadline) != .success {
            throw HostFailure.unavailable("The browser service is still starting. Try again.")
        }
        guard state.withLock({ $0.quitting == nil }) else { throw Self.stopping }
        return try attempt.result.withLock { $0 }?.get()
    }

    /// A late stop on a retired generation never affects its successor.
    @available(*, noasync)
    func stop(_ generation: Generation, until deadline: DispatchTime) -> Bool {
        let owns = state.withLock { value -> Bool in
            guard case .ready(let current) = value.phase, current === generation else { return false }
            value.phase = .closing(current)
            return true
        }
        if owns {
            Thread.detachNewThread { [self] in
                generation.drain(until: deadline)
                state.withLock { $0.phase = .idle }
                generation.ended.leave()
            }
        }
        return generation.ended.wait(timeout: deadline) == .success
    }

    @available(*, noasync)
    func shutdown(until deadline: DispatchTime) {
        let phase = state.withLock { value in
            value.quitting = deadline
            return value.phase
        }
        switch phase {
        case .idle: break
        case .ready(let generation), .closing(let generation): _ = stop(generation, until: deadline)
        case .opening(let attempt):
            attempt.done.wait()
            shutdown(until: deadline)
        }
    }
}
