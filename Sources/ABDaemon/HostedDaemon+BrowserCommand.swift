package import ABCore
package import ABProtocol

extension HostedDaemon {
    package static func needsTurn(_ method: RPCMethod) -> Bool {
        CommandCatalog.descriptor(for: method).isMutating && !Router.unqueuedWrites.contains(method)
    }

    /// Some methods, including events and record status, never call withPage. Check the opening
    /// client's limits for those methods as well. Only the handback wait can span control changes.
    package func browserCommand(
        _ method: RPCMethod, params: [String: JSONValue], session: SessionID, epoch: UInt64
    ) async throws(ABError) -> JSONValue {
        let sessionAdmin: Set<RPCMethod> = [.sessionOpen, .sessionList, .sessionClose, .sessionResume]
        let isAdmin = sessionAdmin.contains(method)
        if !isAdmin {
            _ = try await sessions.runningEntry(session, autoOpen: false)
        }
        let wait = method == .controlWaitHumanDone || isAdmin
        if !wait { try await sessions.control.requireAgent(session) }
        let result = try await command(method, params, expectedEpoch: wait ? nil : epoch)
        if !wait, await leaseEpoch(session: session).epoch != epoch {
            throw ABError(.humanRequired, "Control changed during this command. Read again after handback.",
                          details: ["sent": .string(method.rawValue)])
        }
        return try Self.maskBrowserCommandResult(result, for: method)
    }

    private static func maskBrowserCommandResult(
        _ result: JSONValue, for method: RPCMethod
    ) throws(ABError) -> JSONValue {
        do {
            switch method {
            case .eventsList:
                var list = try result.decode(EventsListResult.self)
                list.events = list.events.map { event in
                    var copy = event
                    copy.url = event.url.map(HARBuilder.redactQuery)
                    if let url = event.dialog?.url { copy.dialog?.url = HARBuilder.redactQuery(in: url) }
                    if let url = event.console?.url { copy.console?.url = HARBuilder.redactQuery(in: url) }
                    if let network = event.network {
                        copy.network = network.masked()
                        copy.network?.url = HARBuilder.redactQuery(in: network.url)
                    }
                    return copy
                }
                return try JSONValue(encoding: list)
            case .networkList:
                return try JSONValue(encoding: result.decode(NetworkListResult.self).forBrowserCommand())
            case .cookieList:
                let list = try result.decode(CookieListResult.self)
                let masked = CookieListResult(cookies: list.cookies.map { $0.masked() }, valuesShown: false)
                return try JSONValue(encoding: masked)
            default: return result
            }
        } catch {
            throw ABError(.internalError, "Could not mask command results. No content returned.")
        }
    }
}
