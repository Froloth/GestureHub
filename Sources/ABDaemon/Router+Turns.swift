internal import ABCore
internal import ABProtocol

/// What the router keeps about one connection between its requests.
struct ConnectionState: Sendable {
    var greeted = false
    /// The connection, where the host names one. It holds the turns of this connection.
    var owner: String?
    /// Whether the client is gone. The host also cancels the task of the command that runs.
    var cancelled: @Sendable () -> Bool = { false }
    /// Read from the socket. Nil where the write queue does not apply, such as in-process tests.
    var peer: PeerProcess?
    /// Set by `hello` on a connection with a peer.
    var holder: TurnHolder?

    func checkConnected() throws(ABError) {
        if Task.isCancelled || cancelled() { throw .connectionEnded }
    }
}

/// The write queue between agent sessions. It sits after the control lease: a command the lease refuses
/// never waits in the queue.
extension Router {
    /// Writes that do not wait: the lease between a person and the agent (the person's input never waits
    /// behind an agent), stopping the daemon, and a download wait that can take minutes.
    static let unqueuedWrites: Set<RPCMethod> = [
        .daemonStop, .controlRequestHuman, .controlTakeover, .controlHandback, .controlHumanInput, .downloadWait
    ]
    /// How long a write waits for another agent session's command, as BrowserHub's `browser` tool does.
    static let turnWaitSeconds = 15.0

    struct Turn: Sendable {
        var resource: String
        var key: String
    }

    static func holder(of params: HelloParams, peer: PeerProcess) -> TurnHolder {
        TurnHolder(
            agent: params.agent ?? "browserctl", session: params.agentSession ?? "pid \(peer.pid)",
            project: params.project ?? "", pid: peer.pid, processStart: peer.startTime)
    }

    func takeTurn(
        _ method: RPCMethod, _ request: RPCRequest, connection: ConnectionState
    ) async throws(ABError) -> Turn? {
        guard let turns, var holder = connection.holder, CommandCatalog.descriptor(for: method).isMutating,
            !Self.unqueuedWrites.contains(method)
        else { return nil }
        let session = request.params?["session"]?.stringValue ?? SessionID.default.rawValue
        let resource = AutomatedChrome.resource(session: session)
        holder.owner = connection.owner
        try await turns.take(
            resource, by: holder, purpose: method.rawValue, seconds: Self.turnWaitSeconds,
            cancelled: connection.cancelled)
        return Turn(resource: resource, key: holder.key)
    }

    func giveTurn(_ turn: Turn?) async {
        guard let turn, let turns else { return }
        await turns.give(turn.resource, by: turn.key)
    }
}
