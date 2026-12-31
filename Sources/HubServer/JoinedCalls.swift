import Foundation
import GestureAutomationServer
import HubCatalog
import HubIPC
import HubMCP
import Synchronization

/// One table for the socket reader, its workers and asynchronous Mac replies.
/// Only admission and completion race here. Never call a worker or write while locked.
final class JoinedCalls: Sendable {
    enum Area: Equatable {
        case mac(UUID), browser, simulator, metadata
    }

    struct Ticket: Sendable {
        let key: Data
        let area: Area
        let nonce = UUID()
    }

    private struct Pending {
        let ticket: Ticket
        var cancelled = false
    }

    private let pending = Mutex<[Data: Pending]>([:])
    private let channel: FrameChannel

    init(_ channel: FrameChannel) { self.channel = channel }

    static func key(_ id: Any) -> Data { GestureMCPServer.encode([id]) }

    func begin(_ id: Any, in area: Area) -> Ticket? {
        let ticket = Ticket(key: Self.key(id), area: area)
        let admitted = pending.withLock { table in
            guard table[ticket.key] == nil else { return false }
            table[ticket.key] = Pending(ticket: ticket)
            return true
        }
        guard admitted else {
            let error: [String: Any] = ["code": -32600, "message": "A request with this ID is already running."]
            send(HubReply(GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "error": error])))
            return nil
        }
        return ticket
    }

    func outstanding(_ ticket: Ticket) -> Bool {
        pending.withLock { $0[ticket.key]?.ticket.nonce == ticket.nonce }
    }

    func cancel(_ id: Any) -> Ticket? {
        let key = Self.key(id)
        return pending.withLock { table in
            guard let item = table[key], !item.cancelled else { return nil }
            table[key]?.cancelled = true
            return item.ticket
        }
    }

    func cancelled(_ ticket: Ticket) -> Bool {
        pending.withLock { table in
            guard let item = table[ticket.key], item.ticket.nonce == ticket.nonce else { return true }
            return item.cancelled
        }
    }

    func finish(_ ticket: Ticket, _ reply: HubReply) {
        let accepted = pending.withLock { table in
            guard table[ticket.key]?.ticket.nonce == ticket.nonce else { return false }
            table[ticket.key] = nil
            return true
        }
        if accepted { send(reply) }
    }

    func receive(_ reply: HubReply, from area: Area) {
        guard let message = try? JSONSerialization.jsonObject(with: reply.response) as? [String: Any],
              let id = message["id"] else { return }
        let key = Self.key(id)
        guard let ticket = pending.withLock({ $0[key]?.ticket }), ticket.area == area else { return }
        finish(ticket, reply)
    }

    func fail(_ ticket: Ticket, _ text: String, code: Int? = nil, named name: String = "unavailable") {
        guard let id = (try? JSONSerialization.jsonObject(with: ticket.key) as? [Any])?.first else { return }
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id]
        if let code {
            message["error"] = ["code": code, "message": text] as [String: Any]
        } else {
            message["result"] = ["isError": true, "content": [["type": "text", "text": text]],
                                 "structuredContent": ProgramContract.error(name, text)] as [String: Any]
        }
        finish(ticket, HubReply(GestureMCPServer.encode(message)))
    }

    func endMac(_ generation: UUID) {
        let tickets = pending.withLock { table in
            table.values.map(\.ticket).filter { $0.area == .mac(generation) }
        }
        for ticket in tickets {
            fail(ticket, "Mac control stopped. Check the result before sending any input again.", named: "unconfirmed")
        }
    }

    private func send(_ reply: HubReply) {
        do {
            try channel.write(JSONEncoder().encode(reply), deadline: .now() + 30)
        } catch { channel.close() }
    }
}
