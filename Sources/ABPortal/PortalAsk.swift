internal import ABCore
internal import ABSystem
internal import Darwin
internal import Dispatch
internal import Foundation
internal import HubCore
package import HubIPC
package import HubMCP
internal import Synchronization

/// `browserctl portal` in the window of the running app. The command waits for the one answer.
package struct PortalAsk: Sendable {
    /// How long a command that must leave waits until the app gave the control back.
    static let leaveLimit: DispatchTimeInterval = .seconds(2)

    private let dial: @Sendable () throws -> FrameChannel?

    /// `dial` gives a connection that said `portal` in its hello, or nil when no app or no browser service runs.
    package init(dial: @escaping @Sendable () throws -> FrameChannel?) { self.dial = dial }

    /// Nil when no window of an app can come: no app, an older one, or one that refuses. Nothing has happened then,
    /// and the command opens its own window.
    func answer(_ options: PortalOptions, isFromPerson: Bool, leaving: PortalLeaving) -> PortalAnswer? {
        let request = PortalRequest(words: options.line, isFromPerson: isFromPerson)
        guard let link = try? dial() else { return nil }
        defer { link.close() }
        guard (try? link.write(request.frame(), deadline: .now() + 10)) != nil else { return nil }
        let left = Mutex<PortalEnding?>(nil)
        let sources = leaving.sources(on: .global()) { ending in
            let isFirst = left.withLock { value in
                defer { value = value ?? ending }
                return value == nil
            }
            guard isFirst else { return }
            try? link.write(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled"}"#.utf8), deadline: .now() + 1)
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.leaveLimit) { link.close() }
        }
        defer { sources.forEach { $0.cancel() } }
        let reply = try? link.read()
        if let ending = left.withLock({ $0 }) { return PortalAnswer(ending) }
        // The app took the request, so the command does not know if the window came. It opens no second one.
        guard let reply, let answer = try? PortalAnswer(reply) as PortalAnswer?? else { return PortalAnswer(.appEnded) }
        return answer
    }
}

/// Who started the command. Only a person may bring the window to the front.
enum PortalCaller {
    /// A person sits at the terminal that is the input of this command, on this Mac, and no agent marked the
    /// environment. Everything else counts as an agent.
    static func isPerson(environment: [String: String], isAtTerminal: Bool) -> Bool {
        isAtTerminal && AgentIdentity.detectedFromEnvironment(env: environment).agentName == "terminal"
            && ["SSH_CONNECTION", "SSH_TTY"].allSatisfy { environment[$0]?.isEmpty != false }
    }

    /// The input is a terminal whose foreground job is this command, or the program that started it, such as the TUI.
    static var isAtTerminal: Bool {
        let job = tcgetpgrp(STDIN_FILENO)
        return job > 0 && [getpgrp(), getpgid(getppid())].contains(job)
    }
}

extension PortalAnswer {
    init(_ ending: PortalEnding) { self.init(status: ending.exitCode, message: ending.message) }
}

extension PortalRequest {
    /// The window of the app: it gets the options, whether a person asked, and where its one ending goes. It gives
    /// back what ends it early.
    package typealias HandOver = @MainActor (
        PortalOptions, Bool, @escaping @MainActor (PortalEnding) -> Void
    ) -> @MainActor () -> Void

    /// Opens the window for a command. The value that comes back ends it, in any order and any number of times.
    package func open(
        answer: @escaping @Sendable (PortalAnswer) -> Void, in handOver: @escaping HandOver
    ) -> @Sendable () -> Void {
        let left = AsyncStream.makeStream(of: Void.self)
        Task { @MainActor in
            do {
                guard case .open(let options) = try PortalOptions.parse(words, environment: [:], pid: 0) else {
                    throw PortalUsageError(message: "no session")
                }
                let end = handOver(options, isFromPerson) { answer(PortalAnswer($0)) }
                for await _ in left.stream {}
                end()
            } catch {
                let reason = (error as? PortalUsageError)?.message ?? String(describing: error)
                answer(PortalAnswer(.failed(ABError(.invalidArguments, reason))))
            }
        }
        return { left.continuation.finish() }
    }
}
