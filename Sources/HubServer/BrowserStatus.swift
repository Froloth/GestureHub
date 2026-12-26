import ABCore
package import BrowserKit
import Darwin
package import Foundation
import HubCore
import HubDaemon
package import HubIPC
import HubMCP

/// One read of the browser area for the window and the menu of the app. It holds no page content.
package struct BrowserStatus: Sendable {
    package let home: URL
    /// The connected agents. A connection of this process is the person at the window, never an agent.
    package let sessions: [SessionIdentity]
    package let rows: [BackendSessionRow]
    /// What each connection prints, by the resource it holds or waits for.
    package let holders: [String: String]
    package let queues: [String: [String]]

    /// The name of the person at the window. No agent has it.
    static let person = "GestureHub"

    /// A call of the person holds a resource for a moment, or waits behind an agent. The lists name agents only.
    var withoutPerson: Self {
        Self(
            home: home, sessions: sessions, rows: rows, holders: holders.filter { $0.value != Self.person },
            queues: queues.mapValues { $0.filter { $0 != Self.person } }.filter { !$0.value.isEmpty })
    }
}

/// The person at the window of the app. Nothing here starts the area, joins the live sessions or waits for a turn.
extension HubListener {
    /// Nil when no browser area runs.
    package func browserStatus() async throws -> BrowserStatus? {
        guard let area = try await onIOThread({ try self.running() })?.host else { return nil }
        let turns = area.area.status()
        return BrowserStatus(
            home: area.settings.home.folder,
            sessions: area.area.activity.sessions.filter { $0.pid != getpid() },
            rows: await area.area.activity.backendSessions(),
            holders: turns["holders"] as? [String: String] ?? [:],
            queues: turns["queues"] as? [String: [String]] ?? [:]
        ).withoutPerson
    }

    /// The folder of the browser area, also while it does not run.
    package func browserHome() throws -> URL { try browser.readSettings().home.folder }

    /// A connection of this process to the running area, or nil when none runs. It ends with the area.
    @available(*, noasync)
    package func dialBrowser() throws -> FrameChannel? {
        guard let generation = try running() else { return nil }
        var pair: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw ChannelError.system(errno) }
        for descriptor in pair { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
        let near = FramedChannels.adopt(input: pair[0], output: pair[0])
        let far = FramedChannels.adopt(input: pair[1], output: pair[1])
        let identity = AgentIdentity(agentName: BrowserStatus.person, provider: "local", sessionID: "")
        var hello = Hello(versions: Versions(app: ""), owner: identity.agentName)
        hello.identity = identity
        hello.startedAs = "browserctl"
        let client = ClientConnection(pid: getpid(), identity: identity)
        let area = BrowserConnection(
            channel: far, client: client, hello: hello, service: browser, generation: generation)
        Thread.detachNewThread {
            defer { far.close() }
            try? area.run {}
        }
        return near
    }

    /// One call of the person, such as `control take`, with the rights of a terminal. Returns the text of the answer.
    package func browserCall(_ arguments: [String: String]) async throws -> String {
        var typed: [String: Any] = arguments
        if let force = arguments["force"] { typed["force"] = force == "true" }
        let params: [String: Any] = ["word": "terminal", "arguments": typed]
        let request = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "browserctl/control", "params": params
        ])
        return try await onIOThread {
            guard let link = try self.dialBrowser() else { throw HostFailure.unavailable("No browser service runs.") }
            defer { link.close() }
            try link.write(request, deadline: .now() + 5)
            guard let frame = try link.read(deadline: .now() + 30) else { throw ChannelError.ended }
            let reply = try JSONDecoder().decode(HubReply.self, from: frame).response
            let object = try JSONSerialization.jsonObject(with: reply) as? [String: Any]
            guard let result = object?["result"] as? [String: Any],
                  let content = result["content"] as? [[String: Any]] else { throw ChannelError.invalidFrame }
            let text = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
            guard result["isError"] as? Bool != true else { throw HostFailure.unavailable(text) }
            return text
        }
    }

    @available(*, noasync)
    private func running() throws -> BrowserService.Generation? {
        try browser.open(starts: false, home: nil, pid: getpid())
    }
}
