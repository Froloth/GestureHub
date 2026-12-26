import AppKit
import BrowserKit
import HubApproval
import HubCore
import HubDaemon
import HubRemote
import Synchronization

/// One browserctl control worker owns this value. Even a failed spend consumes
/// its only opportunity. There is no store of bearer tokens shared between sockets.
struct BrowserHandoff {
    typealias Authorize = @Sendable (HandoffControl.Authorization) async throws -> HandoffBroker.Lease
    typealias Session = @Sendable (String) async -> Int32?
    private let authorize: Authorize
    private let session: Session
    private let cancelled: @Sendable () -> Bool
    private struct Pending {
        let name: String
        let pid: Int32
        let lease: HandoffBroker.Lease
    }
    private var pending: Pending?
    private var used = false

    init(host: HostedBrowser, cancelled: @escaping @Sendable () -> Bool) {
        let broker = HandoffBroker(home: host.settings.home.folder,
                                   development: Bundle.main.bundleIdentifier == "dev.gesturehub.GestureHub.dev")
        let running: Session = { await host.sessionPID($0) }
        self.init(session: running, cancelled: cancelled) { input in
            try await broker.authorize(input) { summary in try await Self.dialog(summary) }
        }
    }

    init(session: @escaping Session, cancelled: @escaping @Sendable () -> Bool, authorize: @escaping Authorize) {
        self.session = session
        self.cancelled = cancelled
        self.authorize = authorize
    }

    enum Refusal: Error {
        case denied, notShown

        static func text(_ error: any Error) -> String {
            guard case Self.notShown? = error as? Self else { return "The phone handoff was not approved." }
            return "GestureHub could not keep its question on the screen, so nobody answered it."
        }
    }

    mutating func answer(_ request: HandoffControl) throws -> HandoffControl.Answer {
        switch request {
        case .authorize(let input):
            guard !used, input.expiresAt.timeIntervalSinceNow <= 60 else { throw Refusal.denied }
            used = true
            let (pid, lease) = try wait(until: input.expiresAt) { [session, authorize] in
                guard let pid = await session(input.session) else { throw Refusal.denied }
                try Task.checkCancellation()
                let lease = try await authorize(input)
                guard !lease.id.isEmpty, lease.expiry > Date(), lease.expiry <= input.expiresAt,
                      await session(input.session) == pid else { throw Refusal.denied }
                return (pid, lease)
            }
            pending = Pending(name: input.session, pid: pid, lease: lease)
            return .authorized(leaseID: lease.id, expiresAt: lease.expiry)
        case .consume(let id):
            let approval = pending
            pending = nil
            guard let approval, approval.lease.id == id else { throw Refusal.denied }
            try wait(until: approval.lease.expiry) { [session] in
                guard await session(approval.name) == approval.pid else { throw Refusal.denied }
                try Task.checkCancellation()
                try await approval.lease.spend()
            }
            return .consumed(leaseID: id)
        }
    }

    /// The synchronous socket worker can leave even if a remote broker never answers.
    @available(*, noasync)
    private func wait<T: Sendable>(until expiry: Date, _ work: @escaping @Sendable () async throws -> T) throws -> T {
        guard !cancelled(), Date() < expiry else { throw Refusal.denied }
        let value = Mutex<Result<T, any Error>?>(nil)
        let done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            do {
                let result = try await work()
                value.withLock { $0 = .success(result) }
            } catch { value.withLock { $0 = .failure(error) } }
            done.signal()
        }
        defer { task.cancel() }
        while !cancelled(), Date() < expiry {
            if done.wait(timeout: .now() + 0.05) == .success {
                guard !cancelled(), Date() < expiry, let result = value.withLock({ $0 }) else { break }
                return try result.get()
            }
        }
        throw Refusal.denied
    }

    @MainActor private static func dialog(_ summary: String) async throws {
        let token = UUID()
        let stopped = Mutex(false)
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let question = ApprovalQuestion(title: summary,
                                                text: "Allow this phone to control the browser session once?",
                                                buttons: ["Don’t Allow", "Allow Once"], refusal: 0)
                PermissionGate.shared.perform(.approval) {
                    ApprovalPanels.shared.enqueue(id: token, question: question,
                                                  isCancelled: { stopped.withLock { $0 } },
                                                  reply: { continuation.resume(returning: $0) })
                }
            }
        } onCancel: {
            stopped.withLock { $0 = true }
            Task { @MainActor in ApprovalPanels.shared.cancel(token) }
        }
        if answer == .notShown { throw Refusal.notShown }
        guard answer == .button(1), !Task.isCancelled else { throw Refusal.denied }
    }
}
