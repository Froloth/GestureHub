public import Foundation

public struct AgentIdentity: Codable, Hashable, Sendable {
    /// 도구 이름(예: "Claude Code", "Codex", "Antigravity", "Paseo", "terminal").
    public var agentName: String
    /// 모델 제공자(예: "Anthropic", "OpenAI", "Google"). 모르면 "local".
    public var provider: String
    /// git 저장소 폴더 이름(개인 경로는 담지 않는다). 모르면 빈 문자열.
    public var project: String
    public var sessionID: String

    public init(agentName: String, provider: String, project: String = "", sessionID: String) {
        self.agentName = agentName
        self.provider = provider
        self.project = project
        self.sessionID = sessionID
    }

    public var label: String { project.isEmpty ? agentName : "\(agentName) · \(project)" }

    /// 임대 owner 문자열이 이 신원을 가리키는지(세션, 도구 이름, 라벨 중 하나가 같으면).
    public func matches(owner: String) -> Bool {
        !owner.isEmpty && (owner == sessionID || owner == agentName || owner == label)
    }

    /// 환경변수와 작업 폴더로 신원을 알아낸다.
    /// Claude Code(CLAUDECODE, CLAUDE_CODE_*), Codex(CODEX_*), Antigravity(ANTIGRAVITY_*, AGY_*),
    /// Paseo(PASEO_AGENT_ID), Orca(ORCA_AGENT_ID)를 가린다.
    /// Paseo나 Orca 안에서 도는 에이전트는 "<도구> via Paseo|Orca"가 되고, 세션 ID는 각 오케스트레이터의 ID를 쓴다.
    public static func detectedFromEnvironment(
        env: [String: String] = ProcessInfo.processInfo.environment,
        cwd: String = FileManager.default.currentDirectoryPath
    ) -> Self {
        func has(_ prefixes: String...) -> Bool { env.keys.contains { key in prefixes.contains { key.hasPrefix($0) } } }
        func first(_ keys: String...) -> String? { keys.lazy.compactMap { env[$0] }.first { !$0.isEmpty } }

        var name: String?, detectedProvider = "local", session: String?
        if env["CLAUDECODE"] != nil || has("CLAUDE_CODE_") {
            (name, detectedProvider) = ("Claude Code", "Anthropic")
            session = first("CLAUDE_CODE_HOST_SESSION_ID", "CLAUDE_CODE_SESSION_ID")
        } else if has("CODEX_") {
            (name, detectedProvider) = ("Codex", "OpenAI")
            session = first("CODEX_SESSION_ID", "CODEX_THREAD_ID")
        } else if has("ANTIGRAVITY_", "AGY_") {
            (name, detectedProvider) = ("Antigravity", "Google")
            session = first("ANTIGRAVITY_SESSION_ID", "AGY_SESSION_ID")
        }
        if let paseo = first("PASEO_AGENT_ID") {
            name = name.map { "\($0) via Paseo" } ?? "Paseo"
            session = paseo
        } else if let orca = first("ORCA_AGENT_ID") {
            name = name.map { "\($0) via Orca" } ?? "Orca"
            session = session ?? orca
        }
        let directory = first("CLAUDE_PROJECT_DIR", "PASEO_AGENT_CWD", "ORCA_WORKTREE") ?? cwd
        return Self(
            agentName: name ?? "terminal", provider: detectedProvider, project: projectName(directory: directory),
            sessionID: session ?? "pid-\(ProcessInfo.processInfo.processIdentifier)"
        )
    }

    /// 위로 올라가며 .git(폴더나 워크트리 파일)이 있는 곳의 이름. 없으면 작업 폴더 이름(홈·루트면 빈 문자열).
    static func projectName(directory: String) -> String {
        let start = URL(fileURLWithPath: directory).standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var url = start
        for _ in 0..<32 where url.path != "/" && url.path != home {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) {
                return url.lastPathComponent
            }
            url = url.deletingLastPathComponent()
        }
        return start.path == "/" || start.path == home ? "" : start.lastPathComponent
    }
}
