import Darwin
import Foundation

// Settings of the launcher, CLI and menu. A hosted BrowserArea supplies its own home and connection identity.
extension BrowserHome {
    public static var standard: BrowserHome {
        if let path = ProcessInfo.processInfo.environment["BROWSERHUB_HOME"], !path.isEmpty { return BrowserHome(folder: URL(fileURLWithPath: path)) }
        return BrowserHome(folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BrowserHub"))
    }
}

extension DevToolsEngines {
    public convenience init() { self.init(home: .standard) }
}

extension ExtensionEngines {
    public convenience init() { self.init(home: .standard) }
}

extension SessionIdentity {
    /// Identifies the agent from its environment, as mac-cu does. `parent` is the process that started the MCP server.
    public static func detect(environment env: [String: String] = ProcessInfo.processInfo.environment,
                              directory: String = FileManager.default.currentDirectoryPath,
                              parent: Int32 = getppid()) -> SessionIdentity {
        func has(_ prefixes: String...) -> Bool { env.keys.contains { key in prefixes.contains { key.hasPrefix($0) } } }
        func first(_ keys: String...) -> String? { keys.lazy.compactMap { env[$0] }.first { !$0.isEmpty } }
        var agent: String?, session: String?
        if env["CLAUDECODE"] != nil || has("CLAUDE_CODE_") {
            agent = "Claude Code"; session = first("CLAUDE_CODE_HOST_SESSION_ID", "CLAUDE_CODE_SESSION_ID")
        } else if has("CODEX_") {
            agent = "Codex"; session = first("CODEX_SESSION_ID", "CODEX_THREAD_ID")
        }
        if let paseo = first("PASEO_AGENT_ID") { agent = agent.map { "\($0) via Paseo" } ?? "Paseo"; session = paseo }
        let dir = first("CLAUDE_PROJECT_DIR", "PASEO_AGENT_CWD") ?? directory
        let project = dir == "/" || dir == NSHomeDirectory() ? "" : URL(fileURLWithPath: dir).lastPathComponent
        // Each MCP server process is its own session even when two share one agent session ID.
        return SessionIdentity(agent: agent ?? "terminal", session: "\(session ?? "pid \(parent)")#\(getpid())",
                               project: project, pid: getpid(), processStart: processStartTime(getpid()))
    }
}

/// MCP JSON-RPC over newline-delimited stdio. `call` runs tools/call of `browser`, one after the other. Everything else is
/// answered at once: `help` never waits for a call.
public func runMCPServer(version: String, help: @escaping ([String: Any]) -> [String: Any],
                         call: @escaping ([String: Any]) -> [String: Any]) {
    let environment = ProcessInfo.processInfo.environment
    let calls = DispatchQueue(label: "browserctl.calls"), output = NSLock()
    func send(_ reply: [String: Any]?) {
        guard let reply, let data = try? JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes]) else { return }
        output.withLock { FileHandle.standardOutput.write(data + Data([0x0a])) }
    }
    while let line = readLine(strippingNewline: true) {
        guard let request = parseJSONDict(Data(line.utf8)) else {
            send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
            continue
        }
        func answer() {
            autoreleasepool { send(mcpReply(request, version: version, environment: environment, help: help, call: call)) }
        }
        if mcpCalls("browser", request) { calls.async(execute: answer) } else { answer() }
    }
    calls.sync {}
}
