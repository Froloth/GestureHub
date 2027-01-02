import ABCore
import ABProtocol
import AutomatedChromeCLI
import BrowserKit
import Foundation
import GestureAutomationServer
import HubCatalog
import HubCore
import HubDaemon
import HubIPC
import HubMCP
import MacControl
import Synchronization

/// The joined reader survives a daemon.stop. Only this thread owns its non-Sendable
/// BrowserSession. Its synchronous engine calls must not block Swift's cooperative pool.
final class JoinedBrowser: HubArea {
    typealias Desktop = @Sendable (Bool, ClientConnection, String?) -> BrowserDesktop
    private let desktop: Desktop
    private let client: ClientConnection
    private let hello: Hello
    private let service: BrowserService
    private let mac: JoinedMac
    private let answers: JoinedCalls
    private let channel: FrameChannel
    // The socket reader and the service must be able to cancel while the engine is blocked.
    private struct State {
        var pending: [(frame: Data, id: Data)] = []
        var active: Data?
        var generation: BrowserService.Generation?
        var focus: JoinedMac.Lease?
        var number = 0
        var running = false
        var cancelled = false
        var retiring = false
        var closed = false
    }
    private let state = Mutex(State())
    private let ready = DispatchSemaphore(value: 0)
    private let finished = DispatchGroup()

    init(peer: (ClientConnection, Hello), service: BrowserService, channel: FrameChannel,
         mac: JoinedMac, answers: JoinedCalls,
         desktop: @escaping Desktop = { BrowserDesktop(isolated: $0, client: $1, macSessionID: $2) }) {
        self.desktop = desktop
        (client, hello) = peer
        self.channel = channel
        self.mac = mac
        self.answers = answers
        self.service = service
    }

    func accepts(tool: String, action _: String?) -> Bool { tool == "browser" }

    func prepare(_ frame: Data) throws -> (@Sendable () -> HubReply?)? {
        guard let message = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else {
            throw ChannelError.invalidFrame
        }
        if message["method"] as? String == "notifications/cancelled" {
            if let params = message["params"] as? [String: Any], let value = params["requestId"] {
                try cancel(value)
            }
            return nil
        }
        guard let value = message["id"] else { return nil }
        let id = try JSONSerialization.data(withJSONObject: [value])
        let start = state.withLock { box -> Bool? in
            let bytes = box.pending.reduce(frame.count) { $0 + $1.frame.count }
            guard !box.closed, box.pending.count < Hello.Browser.maxOutstanding,
                  bytes <= Framing().maxFrameLength else { return nil }
            box.pending.append((frame, id))
            guard !box.running else { return false }
            box.running = true
            finished.enter()
            return true
        }
        guard let start else {
            let text = "The browser queue is full. Wait for a reply. Nothing was sent."
            let result = ProgramContract.failure("busy", text)
            let data = GestureMCPServer.encode(["jsonrpc": "2.0", "id": value, "result": result])
            return { HubReply(data) }
        }
        if start { Thread.detachNewThread { [self] in work() } }
        ready.signal()
        return nil
    }

    private func cancel(_ value: Any) throws {
        let id = try JSONSerialization.data(withJSONObject: [value])
        let (removed, host) = state.withLock { box -> (Bool, HostedBrowser?) in
            if let index = box.pending.firstIndex(where: { $0.id == id }) {
                box.pending.remove(at: index)
                return (true, nil)
            }
            guard box.active == id else { return (false, nil) }
            box.cancelled = true
            return (false, box.generation?.host)
        }
        host?.area.wakeWaiters()
        if removed {
            let error: [String: Any] = ["code": -32800, "message": "Cancelled"]
            let data = GestureMCPServer.encode(["jsonrpc": "2.0", "id": value, "error": error])
            answers.receive(HubReply(data), from: .browser)
        }
    }

    private var cancelled: Bool {
        state.withLock { $0.cancelled || $0.closed || $0.retiring || $0.focus?.generation.stopped == true }
    }

    private func retire(_ generation: BrowserService.Generation) {
        let idle = state.withLock { box -> Bool? in
            guard box.generation === generation else { return nil }
            box.retiring = true
            // An idle thread may be writing an already computed answer to a slow
            // reader. It cannot enter this generation again once retiring is set.
            guard box.active == nil else { return false }
            box.generation = nil
            return true
        }
        guard let idle else { return }
        if idle { generation.detach(client.id) }
        generation.host.area.wakeWaiters()
        ready.signal()
    }

    func interrupt() {
        let host = state.withLock { box in
            box.closed = true
            box.pending.removeAll()
            return box.generation?.host
        }
        host?.area.wakeWaiters()
        ready.signal()
    }

    func shutdown(until deadline: DispatchTime) {
        interrupt()
        _ = finished.wait(timeout: deadline)
    }

    func close() { shutdown(until: .now() + 5) }

    private struct Slot {
        let generation: BrowserService.Generation
        let approval: BrowserApproval
        let session: BrowserSession
    }

    private func attach() throws -> Slot {
        guard let generation = try service.open(starts: true, home: hello.browserHome, pid: client.pid) else {
            throw HostFailure.unavailable("Could not start the browser service.")
        }
        state.withLock { $0.generation = generation }
        do {
            try generation.attach(client.id) { [weak self, weak generation] in
                if let generation { self?.retire(generation) }
            }
        } catch {
            state.withLock { $0.generation = nil }
            throw error
        }
        let identity = SessionIdentity(agent: hello.identity.agentName, session: hello.identity.sessionID,
                                       project: hello.identity.project, pid: client.pid,
                                       processStart: processStartTime(client.pid))
        let policy = PolicyConfig(allowDomains: hello.browser?.allow ?? [], denyDomains: hello.browser?.deny ?? [],
                                  allowEval: hello.browser?.noEval != true)
        let context = BrowserContext(owner: client.id.string, list: .new, policy: policy, enter: { turn, limit in
            let (call, session) = self.state.withLock { ($0.number, $0.focus?.reader.sessionID) }
            let bridge = self.desktop(generation.host.settings.isolated, self.client, session)
            return try bridge.enter(turn, call: call, seconds: limit) { self.cancelled }
        }, cancelled: { self.cancelled })
        let approval = BrowserApproval(ask: { name, bundle, cancelled in
            let lease = try self.mac.acquire()
            self.state.withLock { $0.focus = lease }
            guard !cancelled() else { throw BrowserError.connectionEnded }
            do {
                try lease.reader.approve(name, bundle, cancelled)
            } catch {
                if lease.generation.stopped {
                    throw BrowserError(.busy, "not now: Mac control is quitting. Call again.")
                }
                throw error
            }
        }, cancelled: {
            self.state.withLock { $0.cancelled || $0.closed || $0.retiring }
        })
        let session = generation.host.area.makeSession(identity: identity, host: approval, context: context)
        return Slot(generation: generation, approval: approval, session: session)
    }

    private func detach(_ slot: inout Slot?) {
        guard let generation = slot?.generation else { return }
        slot = nil
        let attached = state.withLock { box in
            defer { box.generation = nil; box.retiring = false }
            return box.generation === generation
        }
        if attached { generation.detach(client.id) }
    }

    private func work() {
        var slot: Slot?
        defer { detach(&slot); finished.leave() }
        while true {
            ready.wait()
            if state.withLock({ $0.retiring }) { detach(&slot) }
            let frame = state.withLock { box -> Data? in
                guard !box.pending.isEmpty, !box.retiring else { return nil }
                let item = box.pending.removeFirst()
                box.active = item.id
                box.number += 1
                box.cancelled = false
                return item.frame
            }
            if state.withLock({ $0.closed }) { return }
            guard let frame else { continue }
            do {
                try autoreleasepool {
                    let reply = try respond(frame, slot: &slot)
                    state.withLock { $0.active = nil; $0.focus = nil }
                    if state.withLock({ $0.retiring }) { detach(&slot) }
                    answers.receive(reply, from: .browser)
                }
            } catch { channel.close(); return }
        }
    }

    private func respond(_ frame: Data, slot: inout Slot?) throws -> HubReply {
        guard let request = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let id = request["id"], let params = request["params"] as? [String: Any],
              let arguments = params["arguments"] as? [String: Any] else { throw ChannelError.invalidFrame }
        let result: [String: Any]
        var command: BrowserV4Command?
        do {
            let parsed = try BrowserV4Command(arguments)
            command = parsed
            if slot == nil { slot = try attach() }
            guard let slot, !cancelled else { throw BrowserError.connectionEnded }
            if let error = slot.generation.host.pinError(hello.browser?.pin) { throw error }
            result = try executeV4(parsed, arguments: arguments, slot: slot)
        } catch {
            result = formatFailure(error, command: command, arguments: arguments)
        }
        return HubReply(GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "result": result]))
    }
}

extension JoinedBrowser {
    private func executeV4(
        _ parsed: BrowserV4Command, arguments: [String: Any], slot: Slot
    ) throws -> [String: Any] {
        if parsed.delegatesToResponseBody {
            var delegated: [String: Any] = [
                "engine": "chromium", "action": "response_body", "session": parsed.session.rawValue,
                "request_id": arguments["request_id"] ?? ""
            ]
            if let tab = arguments["tab"] { delegated["tab"] = tab }
            return slot.session.call(delegated)
        }
        guard let method = parsed.method else {
            throw BrowserError(.invalidRequest, "Missing RPC method for action \(parsed.action).")
        }
        let (value, resolved) = try slot.generation.host.commandResolvingSession(
            method, params: parsed.params, session: parsed.session,
            options: V4CommandOptions(profile: parsed.profile, opens: parsed.opensSession),
            caller: slot.session
        )
        do {
            let note = slot.session.temporaryCommandNote(session: resolved.rawValue)
            return try parsed.answer(value, note: note, resolvedSession: resolved)
        } catch {
            throw BrowserError(.browser, "Could not encode the command result.",
                               sent: parsed.writes ? [parsed.action] : [])
        }
    }

    private func formatFailure(
        _ error: any Error, command: BrowserV4Command?, arguments: [String: Any]
    ) -> [String: Any] {
        if let abError = error as? ABError, let command {
            return command.failure(abError)
        }
        if let browserError = error as? BrowserError, let command {
            return command.failure(browserError)
        }
        let text = (error as? ABError)?.message ?? (error as? BrowserError)?.message ?? error.localizedDescription
        let failure = error as? BrowserError ?? BrowserError(.refused, text)
        return command?.failure(failure) ?? BrowserSession.failure(failure, before: arguments)
    }
}

extension BrowserCommand {
    var writes: Bool { CommandCatalog.descriptor(for: method).isMutating }

    var metadata: [String: Any] {
        ["engine": "chromium", "session": session.rawValue, "command": name, "signed_in_profile": false]
    }

    func answer(_ result: JSONValue, note: String?) throws -> [String: Any] {
        var info = metadata
        let bytes = try JSONCoding.encode(result)
        info["result"] = try JSONSerialization.jsonObject(with: Data(bytes))
        if name == "wait" {
            info["effect"] = "verified"
        } else if [.pageBack, .pageForward].contains(method), result["navigated"] == false {
            info["effect"] = "none"
        } else if writes {
            info["effect"] = "sent"
            info["sent"] = [name]
        }
        let text = (note.map { $0 + "\n" } ?? "") + (String(bytes: bytes, encoding: .utf8) ?? "")
        return ["content": [["type": "text", "text": text]],
                "structuredContent": info]
    }

    private func fileAccessHint(_ message: String) -> String {
        guard method != .cookieDelete else { return "" }
        let files = params["files"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let paths = files + ["path", "saveAs", "outputPath"].compactMap { params[$0]?.stringValue }
        for path in paths {
            let components = path.split(separator: "/")
            guard let folder = components.first(where: { $0 == "Desktop" || $0 == "Documents" }),
                  message.contains("/" + folder) else { continue }
            let access = files.contains(path) ? "read" : "write"
            return " If access was denied, grant GestureHub \(access) access to \(folder) in "
                + "System Settings > Privacy & Security > Files and Folders."
        }
        return ""
    }

    func failure(_ error: BrowserError) -> [String: Any] {
        var info = BrowserSession.commandFailure(error, name: name, writes: writes)
        var text = error.message + fileAccessHint(error.message)
        if method == .downloadWait, error.kind == .timeout {
            info["effect"] = "none"
        } else if writes, error.commandDispatched || !error.sent.isEmpty {
            info["effect"] = "sent"
            info["sent"] = [name]
            if error.kind == .refused { info["kind"] = BrowserError.Kind.browser.rawValue }
            text = "Sent " + name + ". " + text + " The effect is uncertain. Check before retrying."
        } else if writes {
            text += " Nothing was sent."
        }
        return ["content": [["type": "text", "text": text + "\n" + helpCall]],
                "structuredContent": metadata.merging(info) { _, new in new }, "isError": true]
    }
}
