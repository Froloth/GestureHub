package import ABCore
import ABDaemon
package import ABProtocol
package import BrowserKit

package struct V4CommandOptions: Sendable {
    package var profile: ProfileName?
    package var opens: Bool?

    package init(profile: ProfileName? = nil, opens: Bool? = nil) {
        self.profile = profile
        self.opens = opens
    }
}

extension HostedBrowser {
    package func command(
        _ method: RPCMethod, params: [String: JSONValue], session: SessionID,
        options: V4CommandOptions = V4CommandOptions(), caller: BrowserSession
    ) throws -> JSONValue {
        try commandResolvingSession(method, params: params, session: session, options: options, caller: caller).value
    }

    package func commandResolvingSession(
        _ method: RPCMethod, params: [String: JSONValue], session: SessionID,
        options: V4CommandOptions = V4CommandOptions(), caller: BrowserSession
    ) throws -> (value: JSONValue, session: SessionID) {
        let dispatch = CommandDispatch()
        do {
            let context = CommandInvocation(
                method: method, params: params, session: session, options: options, caller: caller)
            return try execute(context, dispatch: dispatch)
        } catch var error as BrowserError {
            error.commandDispatched = dispatch.started
            throw error
        }
    }

    private struct CommandInvocation {
        var method: RPCMethod
        var params: [String: JSONValue]
        var session: SessionID
        var options: V4CommandOptions
        var caller: BrowserSession
    }

    private func execute(
        _ call: CommandInvocation, dispatch: CommandDispatch
    ) throws -> (value: JSONValue, session: SessionID) {
        guard let daemon = service.current else { throw BrowserError.connectionEnded }
        let route = service.chromiumRoute
        let requestedSession = call.session
        let method = call.method
        let targetSession: SessionID
        if let profile = call.options.profile {
            targetSession = try blocking { () async in
                await daemon.resolveProfileSession(requested: requestedSession, profile: profile)
            }
        } else {
            targetSession = requestedSession
        }
        var wireParams = call.params
        if method != .sessionList { wireParams["session"] = .string(targetSession.rawValue) }
        let resource = AutomatedChrome.resource(session: targetSession.rawValue)
        let write = HostedDaemon.needsTurn(method)
        let shouldOpen = call.options.opens ?? (method != .controlWaitHumanDone)
        let adminNoLease: Set<RPCMethod> = [
            .sessionList, .sessionClose, .sessionResume, .controlStatus, .controlWaitHumanDone
        ]
        let choice = call.options.profile.map { ProfileChoice.named($0.rawValue) }
        let value = try call.caller.withCommandTurn(
            in: area, resource: resource, write: write, purpose: method.rawValue
        ) {
            let lease = try blocking { () async in await daemon.leaseEpoch(session: targetSession) }
            if lease.human, !adminNoLease.contains(method) {
                throw BrowserError(.refused, "A person controls this session. Wait for handback. "
                                   + "Use browser wait_human_done.", code: "human_required")
            }
            return lease.epoch
        } run: { epoch in
            if !adminNoLease.contains(method) {
                try blocking { () async throws(ABError) in
                    try await daemon.requireEpoch(epoch, session: targetSession)
                }
            }
            let pinned = try route.pinnedExecutable()
            let skipVerify: Set<RPCMethod> = [.sessionOpen, .sessionList, .sessionClose, .sessionResume]
            if !skipVerify.contains(method) {
                try route.verifyOrOpen(targetSession, profile: choice, presentation: nil,
                                       pinned: pinned, opens: shouldOpen)
            }
            return try blocking(dispatch: dispatch) { [wireParams] () async throws(ABError) in
                try await daemon.browserCommand(method, params: wireParams, session: targetSession, epoch: epoch)
            }
        }
        return (value, targetSession)
    }
}
