#if canImport(HubApproval)
import AppKit
import HubApproval
import HubCore

/// Only the signed helper constructs these requests. MCP input cannot invoke this method.
public struct MacCommand {
    public static let method = "mac-cu/control"
    public enum Word: String {
        case mode = "--mode", approve = "--approve", status = "--status"
        case accessibility = "--request-accessibility", recording = "--request-screen-recording"
        case accessibilityGuide = "--accessibility-guide", recordingGuide = "--screen-recording-guide"
        case permissions = "--permissions", daemon = "--daemon", quit = "--quit-daemon", update = "--update"
    }
    public let word: Word
    public let arguments: [String]

    public init?(_ words: [String]) {
        for option: Word in [.mode, .accessibility, .recording, .approve, .accessibilityGuide, .recordingGuide,
                             .daemon, .status, .quit, .update, .permissions] {
            guard let i = words.firstIndex(of: option.rawValue) else { continue }
            let rest = words.dropFirst(i + 1)
            switch option {
            case .mode: arguments = Array(rest)
            case .approve:
                guard !rest.isEmpty else { continue }
                arguments = Array(rest.prefix(2))
            case .status: arguments = words.contains("--json") ? ["--json"] : []
            case .accessibilityGuide, .recordingGuide:
                // A hosted guide can only point at the host, never an app or icon supplied by a peer.
                arguments = rest.isEmpty ? [] : ["host"]
            default: arguments = []
            }
            word = option
            return
        }
        return nil
    }

    package var absentOutput: String? {
        switch word {
        case .status: statusText(nil, json: !arguments.isEmpty)
        case .quit: ""
        default: nil
        }
    }

    public var request: [String: Any] {
        ["jsonrpc": "2.0", "id": 1, "method": Self.method, "params": ["word": word.rawValue, "arguments": arguments]]
    }

    init?(request: [String: Any]) {
        guard request.count == 4, request.str("jsonrpc") == "2.0", request.str("method") == Self.method,
              let id = request["id"] as? NSNumber, CFGetTypeID(id) != CFBooleanGetTypeID(), id == 1,
              let params = request.dict("params"), params.count == 2, let raw = params.str("word"),
              let word = Word(rawValue: raw), let arguments = params["arguments"] as? [String] else { return nil }
        switch word {
        case .mode: break // modeResult validates all settings before writing.
        case .approve:
            guard (1...2).contains(arguments.count), arguments.allSatisfy({ !$0.isEmpty }) else { return nil }
        case .status: guard arguments.isEmpty || arguments == ["--json"] else { return nil }
        case .accessibilityGuide, .recordingGuide: guard arguments.isEmpty || arguments == ["host"] else { return nil }
        default: guard arguments.isEmpty else { return nil }
        }
        self.word = word
        self.arguments = arguments
    }

    static func response(_ code: Int32, _ text: String = "", error: String = "") -> [String: Any] {
        ["jsonrpc": "2.0", "id": 1, "result": ["exit": Int(code), "stdout": text, "stderr": error]]
    }

    func run(_ area: MacArea, client: AgentSession) -> [String: Any] {
        switch word {
        case .mode:
            let (text, code) = modeResult(arguments)
            return Self.response(code, text)
        case .status: return Self.response(0, statusText(area.snapshot(excluding: client.activityID).status, json: !arguments.isEmpty))
        case .permissions: return Self.response(0, PermissionRequests().reply(client).str("text") ?? "")
        case .daemon, .quit: return Self.response(0)
        case .update: return Self.response(1, error: "Update GestureHub, then quit and reopen GestureHub to update mac-cu.")
        default: return prompt(client)
        }
    }

    func permissionResponse(_ call: MacCall, request: PermissionRequests, guide: (Permission) -> Void) -> [String: Any] {
        let ax = word == .accessibility
        if ax ? request.accessibility() : request.screen(call) {
            return Self.response(0, ax ? "The accessibility API is allowed." : "Screen Recording is allowed.")
        }
        if !call.isCancelled() { guide(ax ? .accessibility : .screenRecording) }
        return Self.response(0, ax ? accessibilityHelp : screenRecordingHelp)
    }

    private func prompt(_ client: AgentSession) -> [String: Any] {
        let call = MacCall(client)
        defer { call.closeInput() }
        let holder = client.coordinationHolder(tool: word.rawValue)
        guard !call.isCancelled(), case .acquired = coordination.beginBackground(holder, waitSeconds: 15, isCancelled: call.isCancelled) else {
            return Self.response(1, error: "Desktop focus is busy or this request was cancelled.")
        }
        defer { coordination.endBackground(holder.sessionID) }
        guard !call.isCancelled() else { return Self.response(1) }
        switch word {
        case .accessibility, .recording:
            return permissionResponse(call, request: PermissionRequests(), guide: showPermissionGuide)
        case .accessibilityGuide, .recordingGuide:
            let permission: Permission = word == .accessibilityGuide ? .accessibility : .screenRecording
            if arguments.isEmpty { onMain { _ = NSWorkspace.shared.open(permission.settings) } }
            else { showPermissionGuide(permission) }
            SettingsActivation().wait(call)
            return Self.response(0)
        case .approve: return approve(call)
        default: return Self.response(1)
        }
    }

    typealias Ask = (_ app: String, _ bundleID: String?, _ client: String, _ cancellation: ApprovalCancellation) -> AppApprovalDecision?

    /// The dialog names the program that asks, as for a call of a tool.
    func approve(_ call: MacCall, gate: PermissionGate = .shared,
                 ask: Ask = { askUser(app: $0, bundleID: $1, client: $2, cancellation: $3) }) -> [String: Any] {
        let name = arguments[0], bundleID = arguments.dropFirst().first
        do {
            try checkProtectedTarget(name: name, bundleID: bundleID)
            let leave = try approvalTurn(call, name: name)
            defer { leave() }
            let decision = gate.perform(.approval) { ask(name, bundleID, call.label, call.approvalCancellation) }
            if decision == .notShown { throw unseenApproval(name) }
            return Self.response(decision == .accept ? 0 : decision == .always ? 2 : 1)
        } catch let e as ToolError { return Self.response(1, error: e.message) }
        catch { return Self.response(1) }
    }
}

extension MacConfiguration {
    package static func agentLabel(_ detected: String, parents: (() -> [URL])? = nil) -> String {
        guard detected == "terminal" else { return detected }
        let apps = parents?() ?? parentApps()
        return (apps.first(where: hasIcon) ?? apps.first)?.deletingPathExtension().lastPathComponent ?? detected
    }

    public func configureClient() throws { try MacConfigurationSlot.process.install(self) }
    public func nativeHost() throws -> Never { try configureClient(); runNativeHost() }
    public static func probe(printReply: Bool) -> Int32 {
        guard PermissionGate.shared.screenRecordingGranted else { return 1 }
        if printReply { FileHandle.standardOutput.write(ScreenRecordingProbe.granted) }
        return 0
    }
    public static func metadata(_ request: [String: Any]) -> [String: Any]? {
        guard let method = request.str("method"), ["initialize", "tools/list"].contains(method) else { return nil }
        return handle(request)
    }
}
#endif
