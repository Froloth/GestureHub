import Synchronization

/// Per-call evidence survives a timeout, cancellation or replacement of the session.
/// Only the joined command installs it, after opening and checking the session.
package final class CommandDispatch: Sendable {
    @TaskLocal package static var current: CommandDispatch?
    private let sent = Atomic(false)
    package var started: Bool { sent.load(ordering: .acquiring) }

    package init() {}

    package func record() { sent.store(true, ordering: .releasing) }
}
