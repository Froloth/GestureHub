public import ABCore

/// The limits of the client whose `browser` tool call runs, or nil when it has none. The call opens a missing session
/// with them and is refused on a session that allows more. A `browserctl` command names its policy in `session.open`
/// instead, so it never sets this value.
///
/// Every step of a tool call can open the session again, for example after its idle time. A task value reaches all of
/// them, so no step can forget it.
public enum SessionLimits {
    @TaskLocal public static var current: PolicyEngine?
}
