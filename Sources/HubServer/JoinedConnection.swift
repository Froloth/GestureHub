import BrowserKit
import Foundation
import GestureAutomationServer
import HubCatalog
import HubCore
import HubIPC
import HubList
import HubMCP

/// One reader admits IDs and delivers cancellation. Help can wait for a live
/// application probe, so its synchronous work has a separate serial worker.
final class JoinedConnection: HubArea {
    let web: JoinedBrowser
    private let mac: JoinedMac
    private let simulator: SimulatorArea
    private let calls: JoinedCalls
    private let router: JoinedRouter
    private let metadata = DispatchQueue(label: "hub.help", qos: .userInitiated)
    private let simulation = DispatchQueue(label: "hub.simulator", qos: .userInitiated)

    init(client: ClientConnection, hello: Hello, channel: FrameChannel, simulator: SimulatorArea,
         hosts: Hosts) throws {
        calls = JoinedCalls(channel)
        mac = JoinedMac(hosts.mac, client: client, calls: calls)
        self.simulator = simulator
        web = JoinedBrowser(peer: (client, hello), service: hosts.browser, channel: channel, mac: mac, answers: calls)
        let live = BrowserLive(service: hosts.browser, pin: hello.browser?.pin, home: hello.browserHome)
        let list = try HostedList.make(appVersion: hosts.versions.app, browserHelp: { [mac] needs in
            live.state { mac.live([$0]) }.live(needs)
        }, macHelp: { [mac] in mac.live($0) })
        router = JoinedRouter(list: list, server: hosts.versions, client: hello.versions)
    }

    struct Hosts {
        let mac: MacHost?
        let browser: BrowserService
        let versions: Versions
    }

    func accepts(tool _: String, action _: String?) -> Bool { true }

    func prepare(_ frame: Data) throws -> (@Sendable () -> HubReply?)? {
        guard let request = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else {
            throw ChannelError.invalidFrame
        }
        let params = request["params"] as? [String: Any] ?? [:]
        let method = request["method"] as? String
        if method == "notifications/cancelled" {
            if let id = params["requestId"] { try cancel(id) }
            return nil
        }
        guard let id = request["id"], !(id is NSNull) else { return nil }
        if method == "tools/call", params["name"] as? String == "help" {
            help(frame, id: id)
            return nil
        }
        try submit(router.route(request), id: id)
        return nil
    }

    private func submit(_ decision: JoinedRouter.Decision, id: Any) throws {
        switch decision {
        case .ignore: break
        case .reply(let reply):
            if let ticket = calls.begin(id, in: .metadata) { calls.finish(ticket, reply) }
        case .call(.mac, let data): mac.submit(data, id: id)
        case .call(.browser, let data):
            if let ticket = calls.begin(id, in: .browser), let work = try web.prepare(data), let reply = work() {
                calls.finish(ticket, reply)
            }
        case .call(.simulator, let data):
            if let ticket = calls.begin(id, in: .simulator), let work = try simulator.prepare(data) {
                simulation.async { [calls] in
                    if let reply = work() { calls.finish(ticket, reply) }
                }
            }
        }
    }

    private func help(_ frame: Data, id: Any) {
        guard let ticket = calls.begin(id, in: .metadata) else { return }
        metadata.async { [calls, router] in
            guard !calls.cancelled(ticket),
                  let request = try? JSONSerialization.jsonObject(with: frame) as? [String: Any],
                  case .reply(let reply) = router.route(request), !calls.cancelled(ticket) else {
                calls.fail(ticket, "Cancelled", code: -32800)
                return
            }
            calls.finish(ticket, reply)
        }
    }

    private func cancel(_ id: Any) throws {
        let note = GestureMCPServer.encode(["method": "notifications/cancelled", "params": ["requestId": id]])
        guard let ticket = calls.cancel(id) else { return }
        switch ticket.area {
        case .mac: mac.cancel(note, ticket: ticket)
        case .simulator: _ = try simulator.prepare(note)
        case .browser: _ = try web.prepare(note)
        case .metadata: break
        }
    }

    func close() { mac.close() }
    func shutdown(until _: DispatchTime) { close() }
}
