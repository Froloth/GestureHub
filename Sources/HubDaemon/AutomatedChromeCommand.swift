package import ABCore
import ABDaemon
package import ABProtocol
package import BrowserKit

extension HostedBrowser {
    package func command(
        _ method: RPCMethod, params: [String: JSONValue], session: SessionID, caller: BrowserSession
    ) throws -> JSONValue {
        let dispatch = CommandDispatch()
        do {
            return try execute(method, params: params, session: session, caller: caller, dispatch: dispatch)
        } catch var error as BrowserError {
            error.commandDispatched = dispatch.started
            throw error
        }
    }

    private func execute(
        _ method: RPCMethod, params: [String: JSONValue], session: SessionID, caller: BrowserSession,
        dispatch: CommandDispatch
    ) throws -> JSONValue {
        guard let daemon = service.current else { throw BrowserError.connectionEnded }
        let route = service.chromiumRoute
        let resource = AutomatedChrome.resource(session: session.rawValue)
        let write = HostedDaemon.needsTurn(method)
        return try caller.withCommandTurn(in: area, resource: resource, write: write, purpose: method.rawValue) {
            let lease = try blocking { () async in await daemon.leaseEpoch(session: session) }
            if lease.human, method != .controlWaitHumanDone {
                throw BrowserError(.refused, "A person controls this session. Wait for handback. "
                                   + BrowserCatalog.chromiumHandback, code: "human_required")
            }
            return lease.epoch
        } run: { epoch in
            if method != .controlWaitHumanDone {
                try blocking { () async throws(ABError) in try await daemon.requireEpoch(epoch, session: session) }
            }
            try route.verifyOrOpen(session, profile: nil, presentation: nil,
                                   pinned: route.pinnedExecutable(), opens: method != .controlWaitHumanDone)
            return try blocking(dispatch: dispatch) { () async throws(ABError) in
                try await daemon.browserCommand(method, params: params, session: session, epoch: epoch)
            }
        }
    }
}
