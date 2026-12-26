internal import ABClient
internal import ABCore
internal import ABProtocol
internal import ABTUI
internal import TerminalUI

extension TUISessionController {
    static func history<Row: Sendable>(
        _ read: () async throws(ABError) -> [Row]
    ) async throws(ABError) -> [Row] {
        do {
            return try await read()
        } catch {
            guard error.code == .policyBlocked else { throw error }
            return []
        }
    }

    /// The first load, and the load after a retry: the history of the logs, then everything else.
    func load(on link: WorkLink?) async {
        let target = session
        let console = ConsoleListParams(session: target, limit: TUIRequests.historyLimit)
        let network = NetworkListParams(session: target, filter: NetworkFilter(limit: TUIRequests.historyLimit))
        store.commit { $0.isBusy = true }
        do {
            let history = try await call(on: link) { connection throws(ABError) in
                let sessions = try await connection.call(.sessionList, as: SessionListResult.self)
                let entries = try await Self.history { () async throws(ABError) in
                    try await connection.call(.consoleList, params: console, as: ConsoleListResult.self).entries
                }
                let records = try await Self.history { () async throws(ABError) in
                    try await connection.call(.networkList, params: network, as: NetworkListResult.self).records
                }
                let headless = sessions.sessions.first { $0.id == target }?.browser.headless
                return History(headless: headless, console: entries, network: records)
            }
            store.commit { state in
                state.connection = .connected
                state.headless = history.headless ?? state.headless
                state.seed(console: history.console, network: history.network)
            }
            if store.state.mode == .pixel { pixelSignal.yield() }
        } catch {
            fail(error)
            return
        }
        await refresh(.everything, on: link)
    }

    private struct History: Sendable {
        var headless: Bool?
        var console: [ConsoleEntry]
        var network: [NetworkRecord]
    }
}
