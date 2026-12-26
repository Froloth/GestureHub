import Foundation
import GestureAutomationServer
import SimulatorCoordination

struct Adapter {
    let server: GestureMCPServer
    func handle(_ message: [String: Any]) -> [String: Any]? {
        #if !NO_CONNECTION
        if let tokens = message["resume"] as? [String] {
            return ["resumed": (try? server.resume(tokens: tokens).map(\.token)) ?? []]
        }
        #endif
        return server.handleRequest(message)
    }

    #if NO_CONNECTION
    static let mode = "no connection"
    init(store: LeaseStore, pid: Int32, identity: AgentIdentity) {
        server = GestureMCPServer(hub: nil, owner: "same", store: store, identity: identity)
    }

    func end() {
        // The old stdio EOF path.
        server.store.releaseAll(pid: getpid())
    }
    #else
    static let mode = "connection"
    init(store: LeaseStore, pid: Int32, identity: AgentIdentity) {
        server = GestureMCPServer(hub: nil, owner: "same", store: store,
                                  connection: .init(pid: pid, identity: identity),
                                  controllerFactory: { _ in throw CancellationError() })
    }

    func end() {
        server.closeConnection()
    }
    #endif
}
