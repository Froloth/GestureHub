import AppKit
import HubCore
@testable import MacControl
import Testing

/// One call of a Mac tool from the queue to its answer. The code is that of the app; `FakeMac` and `FakeBrowser` stand
/// in for this Mac and its browsers, and the recorder for the poster of events.
struct MacAnswer: Codable, CustomTestStringConvertible {
    struct Earlier: Codable {
        let tool: String
        let arguments: String
    }

    let id: String
    let tool: String
    /// JSON text. `$chain`, `$receipt` and `$capture_id` are those of the answers before.
    let arguments: String
    var before: [Earlier]?
    /// Another session holds what the call needs, and lets go once the call waits.
    var isBusy: Bool?
    /// What is different on the Mac: `steps`, `no tap`, `two profiles`.
    var setup: String?
    var effects: [String]?
    var answer: String?

    var testDescription: String { id }

    static let file = OldMacCall.file.deletingLastPathComponent().appendingPathComponent("4c-old-answers.jsonl")

    static let all: [Self] = {
        do {
            return try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                .map { try JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
        } catch {
            fatalError("\(file.lastPathComponent): \(error)")
        }
    }()

    static func call(_ id: String) throws -> Self { try #require(all.first { $0.id == id }, "No call \(id)") }
}

final class MacRun {
    /// What is different on the Mac and in its browsers for one test.
    typealias Change = (FakeMac, FakeBrowser, inout MacDesktop) -> Void

    private let call: MacAnswer
    private let list: CallerList
    private let isChecked: Bool
    private let mac: FakeMac
    private let browser: FakeBrowser
    private let desktop: MacDesktop
    private let effects: Effects
    private lazy var client = AgentSession()
    private var known: [String: String] = [:]

    private final class Effects {
        var lines: [String] = []
        var told: (String) -> Void = { _ in }

        func append(_ line: String) {
            lines.append(line)
            told(line)
        }
    }

    func cancel() { client.cancelRequest(1) }

    /// Cancels the call as soon as something with these words happens.
    func cancel(at words: String) {
        effects.told = { [client] in if $0.contains(words) { client.cancelRequest(1) } }
    }

    /// Does this as soon as something with these words happens.
    func once(_ words: String, _ work: @escaping (FakeMac) -> Void) {
        effects.told = { [mac, effects] line in
            guard line.contains(words) else { return }
            effects.told = { _ in }
            work(mac)
        }
    }

    /// `isChecked`: false for words that the code can say, in a call that this list does not have.
    init(_ call: MacAnswer, on list: CallerList = .old, isChecked: Bool = true,
         change: Change = { _, _, _ in }) throws {
        self.call = call
        self.list = list
        self.isChecked = isChecked
        let log = Effects()
        effects = log
        mac = FakeMac { log.append($0) }
        browser = FakeBrowser(mac) { log.append($0) }
        mac.hasTap = call.setup != "no tap"
        browser.hasTwoProfiles = call.setup == "two profiles"
        var fake = mac.desktop
        if call.setup == "steps" { fake.modes?["show"] = "steps" }
        change(mac, browser, &fake)
        desktop = fake
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
    }

    func recorded() throws -> MacAnswer {
        try MacDesktop.$current.withValue(desktop) {
            try BrowserHost.$current.withValue(browser.host) { try replayed() }
        }
    }

    private func replayed() throws -> MacAnswer {
        client.approvedApps = ["com.example.app", "com.example.notes", "notes", "com.google.chrome", "com.apple.safari",
                               "com.apple.systempreferences", "mac-cu.devtools"]
        defer {
            releaseDesktopFocus(owner: client)
            client.services.tutor.stopAll()
        }
        var earlier = call.before ?? []
        // An element needs a read, and so do coordinates.
        if call.tool != "browser", earlier.first?.tool != "get_app_state" {
            earlier.insert(.init(tool: "get_app_state", arguments: #"{"app":"Example"}"#), at: 0)
        }
        for item in earlier {
            let answer = try answer(item.tool, item.arguments, isBusy: false)
            for key in ["chain", "receipt", "capture_id"] {
                if let id = answer.dict("structuredContent")?.str(key) { known["$" + key] = id }
            }
        }
        effects.lines = []
        let answer = try answer(call.tool, call.arguments, isBusy: call.isBusy == true)
        if call.tool == "tutor", client.services.tutor.isOwned(by: client) {
            client.services.tutor.stopIfOwned(by: client)
            if client.services.tutor.isOwned(by: client) { effects.lines.append("goes on after the connection") }
        }
        var done = call
        let texts = Self.steady(effects.lines + [OldMacCall.json(answer)])
        done.effects = Array(texts.dropLast())
        done.answer = texts.last
        return done
    }

    private func answer(_ tool: String, _ text: String, isBusy: Bool) throws -> [String: Any] {
        let filled = known.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        return try answer(tool, OldMacCall.object(filled), isBusy: isBusy)
    }

    private func answer(_ tool: String, _ input: [String: Any], isBusy: Bool) throws -> [String: Any] {
        let record: MacCall.Recorder = { [effects] in effects.append(OldMacRun.text($0, $1)) }
        if tool == "tutor", input["action"] as? String == "wait" {
            return tutorWaitResult(input, call: MacCall(client, on: list, recorder: record))
        }
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                      "params": ["name": tool, "arguments": input]]
        // On the queue of the connection, as in the app: a timer of the focus waits for the end of the call.
        let reply = client.dispatchQueue.sync {
            client.performRequest(request, on: list, recorder: record,
                                  check: isChecked ? checkedArguments : unchecked,
                                  acquire: { turn, arguments in
                try acquire(turn, tool, arguments, isBusy: isBusy)
            }, run: { message, call in
                let params = message.dict("params") ?? [:], name = params.str("name") ?? ""
                return ["result": callTool(name, params.dict("arguments") ?? [:], call: call) { true }]
            })
        }
        return try #require(reply?.dict("result"))
    }

    // MARK: The queue

    /// What the call reserves, and how long it would wait for it.
    private func acquire(_ turn: MacTurn, _ tool: String, _ input: [String: Any], isBusy: Bool) throws {
        let queue = desktop.coordinator, rival = AgentSession().coordinationHolder(tool: tool)
        let resource = tool == "tutor" ? CoordinationResource.tutor : .desktopFocus
        if isBusy { _ = queue.acquire(resource: resource, holder: rival, waitSeconds: 0) }
        defer { queue.release(resource: resource, sessionID: rival.sessionID) }
        turn.environment = quietRead()
        turn.environment.screen = { true }
        var hasWaited = false
        turn.queued = { [effects] position in
            guard position > 0, !hasWaited else { return }
            hasWaited = true
            effects.lines.append("waits for \(resource.reportKey)")
            queue.release(resource: resource, sessionID: rival.sessionID)
        }
        effects.lines.append("may wait \(turn.seconds) s")
        try turn.acquire(input) { $0.lowercased() }
        let rows = queue.statusJSON(sessions: [])["holders"] as? [[String: Any]] ?? []
        effects.lines += rows.compactMap { $0["resource"] as? String }.map { "reserves \($0)" }
        if queue.hasBackgroundGrant(client.activityID.uuidString) { effects.lines.append("shares the desktop") }
    }

    // MARK: Words that differ from run to run

    private static func steady(_ texts: [String]) -> [String] {
        let id = #/[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}/#
        var ids: [String] = []
        return texts.map { text in
            for found in text.matches(of: id).map({ String($0.0) }) where !ids.contains(found) { ids.append(found) }
            let named = ids.enumerated().reduce(text) { text, id in
                text.replacingOccurrences(of: id.element, with: "<id \(id.offset + 1)>")
            }
            return named.replacing(#/PID \d+/#, with: "PID <n>")
                .replacing(#/"expiresInSeconds":[\d.e-]+/#, with: "\"expiresInSeconds\":0")
                .replacing(#/expires in \d+ seconds/#, with: "expires in <n> seconds")
        }
    }
}
