/// The connection of the caller that the current work runs for. Everything that sends asks it at the last point before
/// the send, so a send that waited in a queue finds out that nobody waits for it any more.
///
/// It is a task value. Work that outlives one call must not inherit it: such work starts inside `withoutCaller`.
public enum CallerConnection {
    @TaskLocal public static var ended: @Sendable () -> Bool = { false }

    /// True when the caller left or its work was cancelled.
    public static var isGone: Bool { Task.isCancelled || ended() }

    public static func check() throws(ABError) {
        if isGone { throw .connectionEnded }
    }

    /// Runs `body` for the program and not for one caller, such as a listener or the end of an input that began.
    public static func withoutCaller<Value>(_ body: () throws -> Value) rethrows -> Value {
        try $ended.withValue({ false }, operation: body)
    }
}
