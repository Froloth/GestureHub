/// Process exit codes of the automated Chrome commands of `browserctl`. The table is part of the public contract.
public enum ExitCode: Int32, Sendable, CaseIterable {
    case success = 0
    case actionFailed = 1
    case usage = 2
    case timeout = 3
    case targetNotFound = 4
    case navigation = 5
    case policyBlocked = 6
    case humanRequired = 7
    case session = 8
    case browser = 9
    case daemon = 10
    case interrupted = 130
}

/// Machine-readable error codes. The raw values are a closed, stable API:
/// add new cases, never rename or reuse existing ones.
public enum ErrorCode: String, Sendable, Codable, CaseIterable {
    case actionFailed = "action_failed"
    case internalError = "internal_error"
    case invalidArguments = "invalid_arguments"
    case timeout = "timeout"
    case staleRef = "stale_ref"
    case targetNotFound = "target_not_found"
    case navigationFailed = "navigation_failed"
    case policyBlocked = "policy_blocked"
    case humanRequired = "human_required"
    case sessionNotFound = "session_not_found"
    case profileInUse = "profile_in_use"
    case browserCrashed = "browser_crashed"
    case browserNotFound = "browser_not_found"
    case engineError = "engine_error"
    case daemonUnreachable = "daemon_unreachable"
    case protocolMismatch = "protocol_mismatch"
    case interrupted = "interrupted"
    /// Another agent session holds the browser session for a write action, and the wait for it ran out.
    case busy = "busy"

    public var exitCode: ExitCode {
        switch self {
        case .actionFailed, .internalError: .actionFailed
        case .invalidArguments: .usage
        case .timeout: .timeout
        case .staleRef, .targetNotFound: .targetNotFound
        case .navigationFailed: .navigation
        case .policyBlocked: .policyBlocked
        case .humanRequired: .humanRequired
        case .sessionNotFound, .profileInUse, .busy: .session
        case .browserCrashed, .browserNotFound, .engineError: .browser
        case .daemonUnreachable, .protocolMismatch: .daemon
        case .interrupted: .interrupted
        }
    }
}

/// The single error type that crosses module and process boundaries.
public struct ABError: Error, Sendable, Equatable, Codable {
    public var code: ErrorCode
    public var message: String
    /// A next step the caller can take, written for an agent to act on.
    public var hint: String?
    /// True when repeating the same command can succeed without other changes.
    public var retryable: Bool
    public var details: [String: JSONValue]?

    public init(
        _ code: ErrorCode,
        _ message: String,
        hint: String? = nil,
        retryable: Bool = false,
        details: [String: JSONValue]? = nil
    ) {
        self.code = code
        self.message = message
        self.hint = hint
        self.retryable = retryable
        self.details = details
    }
}

extension ABError {
    /// WebKit rejected an old world before evaluating, or CDP rejected the context ID.
    package static func missingContext(_ message: String) -> Self {
        Self(.engineError, message, details: ["contextMissing": true])
    }

    package var contextMissing: Bool {
        code == .engineError && details?["contextMissing"] == .bool(true) && details?["sent"] == nil
    }

    /// Chrome uses -32000 for unrelated rejections too. Only this exact protocol reply rules out execution.
    package static func rejectsContext(method: String, code: Int, reason: String) -> Bool {
        method == "Runtime.evaluate" && code == -32000 && reason == "Cannot find context with specified id"
    }

    /// The client is gone. Nothing more of its command may reach a browser.
    public static let connectionEnded = ABError(
        .interrupted, "the connection ended before this command finished", hint: "send it again if you still need it")
}
