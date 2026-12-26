internal import ABCore
internal import ABProtocol
internal import ABSystem

extension Router {
    func hello(_ request: RPCRequest, connection: inout ConnectionState) async throws(ABError) -> Reply {
        let params = try decode(HelloParams.self, from: request)
        guard params.protocolVersion == ProtocolVersion.current else {
            throw ABError(
                .protocolMismatch,
                "client speaks protocol \(params.protocolVersion), daemon speaks \(ProtocolVersion.current)",
                hint: connection.owner == nil ? "run `browserctl daemon stop` and retry" : "quit and reopen GestureHub")
        }
        connection.greeted = true
        if let peer = connection.peer { connection.holder = Self.holder(of: params, peer: peer) }
        return try reply(
            request,
            HelloResult(
                protocolVersion: ProtocolVersion.current,
                daemonBuild: configuration.buildID,
                pid: CurrentProcess.pid,
                sessionCount: await sessions.list().count))
    }

    func routeDaemon(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .daemonStatus:
            return try reply(
                request,
                DaemonStatusResult(
                    pid: CurrentProcess.pid,
                    daemonBuild: configuration.buildID,
                    protocolVersion: ProtocolVersion.current,
                    sessions: await sessions.list()))
        case .daemonStop:
            var result = try reply(request, Acknowledgement())
            result.shutdownAfterwards = true
            return result
        case .sessionOpen:
            let params = try decode(SessionOpenParams.self, from: request)
            let requested = params.policy
            let policy = requested.isPermissive ? nil : try PolicyEngine(requested)
            let result = try await sessions.open(
                params.session, profile: params.profile, policy: policy, headless: params.headless)
            return try reply(request, result)
        case .sessionList:
            return try reply(request, SessionListResult(sessions: await sessions.list()))
        default:
            let params = try decode(SessionParams.self, from: request)
            try await sessions.close(params.session, expectedEpoch: expectedEpoch)
            return try reply(request, Acknowledgement())
        }
    }
}
