import ABCore
import ABFixtureServer
import AutomatedChromeCLI
import BrowserKit
import Foundation
import HubCatalog
import HubIPC
import HubMCP
import Testing

let commandPin = ProcessInfo.processInfo.environment["GH_COMMAND_PIN"]

/// Run blocking fixture calls on a dedicated thread while keeping Swift Testing's task context.
final class FixtureThread: TaskExecutor {
    func enqueue(_ job: consuming ExecutorJob) {
        let work = UnownedJob(job)
        Thread.detachNewThread { work.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }

    static func run(_ body: @escaping @Sendable () throws -> Void) async throws {
        try await Task(executorPreference: FixtureThread()) { try body() }.value
    }
}

/// One loopback site and the same site on localhost for a cross-site frame. Opt in with the pinned executable.
@Suite(.serialized, .enabled(if: commandPin != nil))
struct JoinedChromiumTests {
    @Test("browser-hidden-chrome-commands live")
    func chromiumCommandTable() async throws {
        let server = try await FixtureServer.start(handler: Self.site)
        do {
            try await FixtureThread.run { try onSite(server) }
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    static func site(_ request: FixtureRequest) -> FixtureResponse {
        if request.path == "/gate.html", let gate = FixtureGatePages.handle(request) { return gate }
        if request.path == "/frame" {
            return FixtureResponse(body: """
                <script>parent.postMessage('frame:' + navigator.userAgent, '*')</script>
                <img src='/frame-pixel'>
                """)
        }
        if request.path != "/main" { return FixtureResponse(body: "fixture") }
        return FixtureResponse(body: """
            <!doctype html><title>Joined</title>
            <button id="button" onmouseover="this.dataset.over='yes'"
                    onclick="this.textContent='Clicked'">Light</button>
            <input id="text"><input type="password" id="password"><input type="file" id="file">
            <select id="choice"><option>Red</option><option value="b">Blue</option></select>
            <button id="alert" onclick="alert('example dialog')">Alert</button>
            <input type="date" id="date"><div id="host"></div>
            <script>
            window.privateVariable='only-main';
            document.cookie='cmd=synthetic-cookie; path=/';
            console.log('joined-marker');
            document.getElementById('host').attachShadow({mode:'open'}).innerHTML='<button>Inside shadow</button>';
            addEventListener('message', e => document.body.dataset.message=e.data);
            fetch('/api?token=synthetic-query',{headers:{'X-Api-Key':'synthetic-header'}});
            </script>
            <iframe src="http://localhost:\(request.port)/frame"></iframe>
            """)
    }

    private func onSite(_ server: FixtureServer) throws {
        let site = try CommandSite(server)
        let url = site.url
        try site.run([
            ("open", ["url": url]), ("open", ["url": server.url("/second")]), ("back", [:]), ("forward", [:]),
            ("back", [:]), ("console capture", ["state": "on"]), ("reload", [:]),
            ("wait", ["target": "css=.absent", "state": "hidden"]),
            ("get", ["property": "title"]), ("snapshot", [:]), ("tab list", [:])
        ])
        #expect(site.last("get")["value"] == "Joined")
        #expect(site.last("wait")["matched"] == true)
        let page = try site.numbered("page")
        #expect(page.contains("Light") && !page.contains("Inside shadow"))
        #expect(site.text("snapshot").contains("Inside shadow"))
        let variable = "typeof window.privateVariable"
        #expect(try site.eval(variable) == "undefined")
        #expect(try site.eval("window.privateVariable", main: true) == "only-main")
        try site.refusalsAndOptions()
        try actions(site)
        try telemetry(site)
        try recording(site)
        try site.run([
            ("cookie delete", ["name": "cmd", "path": "/"]), ("cookie clear", [:]),
            ("storage delete", ["key": "foo"]), ("storage clear", [:]), ("download list", [:]),
            ("trace start", [:]), ("get", ["property": "title"]), ("trace stop", ["path": site.file("trace")]),
            ("events", ["limit": 4]), ("wait", ["for": "human-done"]), ("request-human", ["reason": "fixture"])
        ])
        for artifact in ["trace", "record", "capture.png", "page.pdf", "web.har"] {
            let data = try Data(contentsOf: URL(fileURLWithPath: site.file(artifact)))
            #expect(!data.isEmpty, "\(artifact)")
        }
        let entry = try #require(BrowserCatalog.entries.first { $0.name == "browser command" })
        #expect(Set(site.results.keys) == Set(entry.shape.variants.map(\.value.name)))
        print("Successful hosted variants \(site.results.count)")
    }

    private func actions(_ site: CommandSite) throws {
        try Data("file".utf8).write(to: URL(fileURLWithPath: site.file("input")))
        try site.run([("snapshot", [:])])
        let snapshot = try site.last("snapshot").decode(Snapshot.self)
        func button(_ node: SnapshotNode) -> Ref? {
            if node.role == "button", node.name == "Light" { return node.ref }
            return node.children.compactMap(button).first
        }
        let target = try #require(snapshot.nodes.compactMap(button).first)
        try site.run([("hover", ["target": target.description, "gen": snapshot.generation])])
        #expect(try site.eval("document.querySelector('#button').dataset.over") == "yes")
        try site.run([
            ("select", ["target": "css=#choice", "values": ["Blue"]]),
            ("fill", ["target": "css=#text", "value": "abc"]), ("type", ["target": "css=#text", "text": "d"]),
            ("upload", ["target": "css=#file", "files": [site.file("input")]]),
            ("drag", ["source": "css=#button", "destination": "css=#text"]), ("scroll", ["dy": 20]),
            ("screenshot", ["output": site.file("capture.png")]), ("pdf", ["output": site.file("page.pdf")]),
            ("click", ["target": "css=#alert"]), ("dialog status", [:]), ("dialog dismiss", [:]),
            ("click", ["target": "css=#alert"]), ("dialog accept", [:])
        ])
        #expect(site.text("dialog status").contains("example dialog"))
        #expect(try site.eval("document.querySelector('#choice').value") == "b")
        #expect(try site.eval("document.querySelector('#file').files.length") == 1)
        try site.run([("fill", ["target": "css=#choice", "option": "Red"])])
        #expect(try site.eval("document.querySelector('#choice').value") == "Red")
    }

    private func telemetry(_ site: CommandSite) throws {
        try site.run([
            ("console", [:]), ("cookie list", [:]), ("network list", [:]),
            ("network har", ["path": site.file("web.har")]), ("network clear", [:]), ("console clear", [:]),
            ("emulate viewport", ["width": 390, "height": 844]),
            ("emulate ua", ["user_agent": "JoinedFixture"]), ("reload", [:]),
            ("wait", ["fn": "!!document.body.dataset.message"])
        ])
        #expect(site.text("console").contains("joined-marker"))
        #expect(site.text("cookie list").contains("cmd") && !site.text("cookie list").contains("synthetic-cookie"))
        let traffic = site.text("network list")
        #expect(traffic.contains("/api?token=") && traffic.contains("/frame"))
        #expect(!traffic.contains("synthetic-") && traffic.contains("REDACTED"))
        #expect(try site.eval("innerWidth") == 390)
        #expect(try site.eval("navigator.userAgent") == "JoinedFixture")
        let frame = try site.eval("document.body.dataset.message")
        #expect(frame.stringValue?.hasPrefix("frame:Mozilla/") == true)
        #expect(!traffic.contains("frame-pixel"))
        try site.run([("events", ["kinds": "networkRecorded"])])
        #expect(site.text("events").contains("REDACTED"))
        print("Cross-site UA \(frame), frame subresource recorded \(traffic.contains("frame-pixel"))")
        try site.run([
            ("emulate reset", [:]), ("route add", ["pattern": "*/frame", "action": "block"]),
            ("reload", [:]), ("route list", [:])
        ])
        let rule = try #require(site.last("route list")["routes"]?.arrayValue?.first)
        #expect((rule["hits"]?.intValue ?? 0) > 0)
        #expect(try site.eval("typeof document.body.dataset.message") == "undefined")
        let id = try #require(rule["id"]?.stringValue)
        try site.run([("route remove", ["id": id]), ("route clear", [:])])
    }

    private func recording(_ site: CommandSite) throws {
        try site.run([
            ("record start", [:]), ("record status", [:]), ("click", ["target": "css=#button"]),
            ("fill", ["target": "css=#text", "value": "clear-value"]),
            ("fill", ["target": "css=#password", "value": "concealed-value"]),
            ("snapshot", [:]), ("snapshot", ["mode": "text"]),
            ("press", ["target": "css=#password", "key": "x"])
        ])
        #expect(site.last("record status")["recording"] == true)
        _ = try site.numbered("page")
        _ = try site.numbered("click", ["element": 0])
        _ = try site.numbered("fill", ["element": 1, "text": "numbered"])
        _ = try site.numbered("key", ["key": "A"])
        _ = try site.numbered("open", ["url": site.url])
        _ = try site.numbered("navigate", ["url": site.url + "?next"])
        _ = try site.numbered("back")
        _ = try site.numbered("forward")
        _ = try site.numbered("reload")
        _ = try site.numbered("select_tab", ["tab": "t1"])
        _ = try site.numbered("close_tab", ["tab": "t2"])
        try site.run([
            ("record stop", ["path": site.file("record")]), ("tab new", ["url": site.url]),
            ("tab switch", ["tab": "t1"]), ("tab close", ["tab": "t3"])
        ])
        let data = try Data(contentsOf: URL(fileURLWithPath: site.file("record")))
        let record = try JSONDecoder().decode(JSONValue.self, from: data)
        let steps = try #require(record["steps"]?.arrayValue)
        #expect(steps.compactMap { $0["method"]?.stringValue } == [
            "page.click", "page.fill", "page.fill", "page.press", "tab.new", "page.open",
            "page.back", "page.forward", "page.reload", "tab.switch", "tab.close"
        ])
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("clear-value") && !text.contains("concealed-value") && !text.contains("numbered"))
        #expect(steps.contains { $0["key"] == "x" })
    }
}

final class CommandSite {
    let host: JoinedFixture
    let peer: FrameChannel
    let url: String
    var results: [String: JSONValue] = [:]
    var session = "main"

    init(_ server: FixtureServer) throws {
        let pin = try #require(commandPin)
        try #require(pin.contains("/runtimes/") && pin.hasSuffix("/Chromium.app/Contents/MacOS/Chromium"))
        host = try JoinedFixture(pin: pin)
        peer = try host.peer()
        url = server.url("/main")
    }

    deinit { peer.close() }

    func file(_ name: String) -> String { host.folder.appendingPathComponent(name).path }
    func last(_ name: String) -> JSONValue { results[name] ?? .null }
    func text(_ name: String) -> String { String(describing: last(name)) }

    func eval(_ js: String, main: Bool = false) throws -> JSONValue {
        try run([("eval", ["expression": js, "main_world": main])])
        return try #require(last("eval")["value"])
    }

    func numbered(_ name: String, _ fields: [String: Any] = [:]) throws -> String {
        var args = fields
        args["action"] = name
        args["engine"] = "chromium"
        args["session"] = session
        let text = try host.call(peer, args)
        try #require(!text.contains("isError"), "\(name) \(text.prefix(500))")
        return text
    }

    func run(_ rows: [(String, [String: Any])]) throws {
        for (command, options) in rows {
            var fields: [String: Any] = ["command": command]
            if !options.isEmpty { fields["options"] = options }
            let raw = try numbered("command", fields)
            if command == "snapshot" { #expect(!raw.contains("concealed-value")) }
            let reply = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
            let info = try #require(reply["result"]?["structuredContent"], "\(command) \(raw.prefix(240))")
            #expect(info["session"]?.stringValue == session && info["engine"] == "chromium")
            #expect(info["signed_in_profile"] == false)
            if ["open", "click", "tab switch"].contains(command) {
                #expect(info["effect"] == "sent" && info["sent"] == .array([.string(command)]))
            }
            if command == "wait" { #expect(info["effect"] == "verified") }
            if ["console", "snapshot", "network list", "tab list"].contains(command) {
                #expect(info["effect"] == nil)
            }
            let result = try #require(info["result"])
            results[command] = result
            if ["network list", "cookie list", "events"].contains(command) { #expect(!raw.contains("synthetic-")) }
        }
    }
}

extension JoinedChromiumTests {
    @Test func firstUseAndLimits() async throws {
        let server = try await FixtureServer.start(handler: Self.site)
        do {
            try await FixtureThread.run {
                let site = try CommandSite(server)
                try site.profiles()
                try site.limits()
                try site.control()
                try site.gate(server.url("/gate.html"))
            }
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }
}

private extension CommandSite {
    func rpc(_ name: String, _ fields: [String: Any] = [:]) throws {
        let cli = try host.peer { $0.startedAs = "browserctl"; $0.browser?.starts = true }
        defer { cli.close() }
        var params = fields
        params["session"] = session
        for (method, args) in [("hello", ["protocolVersion": 1, "clientBuild": "fixture"] as [String: Any]),
                               (name, params)] {
            let message: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": args]
            try cli.write(JSONSerialization.data(withJSONObject: message))
            let reply = try #require(try cli.read(deadline: .now() + 10))
            let result = try JSONDecoder().decode(JSONValue.self, from: reply)
            try #require(result["result"] != nil, "\(result)")
        }
    }

    func profiles() throws {
        for first in ["open", "tabs"] {
            session = first
            if first == "tabs" { try run([("tab list", [:])]) }
            try run([("open", ["url": url])])
            #expect(try eval("localStorage.getItem('stored')") == .null)
            _ = try eval("localStorage.setItem('stored','\(session)'); true")
            try rpc("session.close")
            try run([("open", ["url": url])])
            #expect(try eval("localStorage.getItem('stored')") == .string(session))
            try rpc("session.close")
        }
        session = "temporary"
        try rpc("page.open", ["url": url])
        let first = try call("tab list")
        #expect(first.contains(TemporaryProfile.note))
        #expect(try !call("tab list").contains(TemporaryProfile.note))
        #expect(try !numbered("tabs").contains(TemporaryProfile.note))
        _ = try eval("localStorage.setItem('stored','temporary'); true")
        #expect(try eval("localStorage.getItem('stored')") == "temporary")
        try rpc("session.close")
        try rpc("page.open", ["url": url])
        #expect(try numbered("tabs").contains(TemporaryProfile.note))
        #expect(try !call("tab list").contains(TemporaryProfile.note))
        #expect(try eval("localStorage.getItem('stored')") == .null)
    }

    func limits() throws {
        let limited = try host.peer { $0.browser?.allow = ["127.0.0.1"]; $0.browser?.noEval = true }
        defer { limited.close() }
        func call(_ name: String, _ options: [String: Any] = [:]) throws -> String {
            var args: [String: Any] = ["action": "command", "command": name, "engine": "chromium", "session": session]
            if !options.isEmpty { args["options"] = options }
            return try host.call(limited, args)
        }
        for name in ["record status", "events", "tab list", "record start"] {
            let refused = try call(name)
            #expect(refused.contains("policy_blocked"), "\(refused)")
            if name == "record start" {
                #expect(refused.contains(#""effect":"refused""#))
            } else {
                #expect(!refused.contains("effect"))
            }
        }
        session = "limited"
        #expect(try !call("tab list").contains("isError"))
        #expect(try !call("open", ["url": url]).contains("isError"))
        #expect(try call("eval", ["expression": "document.title"]).contains("policy_blocked"))
        #expect(try call("wait", ["fn": "true"]).contains("policy_blocked"))
        let denied = url.replacingOccurrences(of: "127.0.0.1", with: "localhost")
        let refused = try call("open", ["url": denied])
        #expect(refused.contains("policy_blocked") && refused.contains(#""effect":"refused""#))
        try run([("get", ["property": "title"])])
        #expect(last("get")["value"] == "Joined")
    }

    func gate(_ target: String) throws {
        let reply = try host.call(peer, ["action": "command", "command": "open", "engine": "chromium",
                                         "session": session, "options": ["url": target]])
        #expect(reply.contains("human_required") && reply.contains(#""effect":"sent""#), "\(reply)")
        #expect(reply.contains(#""sent":["open"]"#))
        try run([("open", ["url": url]), ("get", ["property": "title"])])
        #expect(last("get")["value"] == "Joined")
    }

    func control() throws {
        session = "temporary"
        try rpc("control.takeover")
        let blocked = try host.call(peer, ["action": "command", "command": "get", "engine": "chromium",
                                           "session": session, "options": ["property": "title"]])
        #expect(blocked.contains("human_required") && !blocked.contains("Joined") && !blocked.contains("effect"))
        try rpc("control.handback")
        try run([("wait", ["for": "human-done"])])
        let call: [String: Any] = ["action": "command", "engine": "chromium", "command": "wait", "session": session,
                                   "options": ["target": "css=.pending", "timeout_ms": 60_000]]
        let request: [String: Any] = ["id": 27, "method": "tools/call",
                                      "params": ["name": "browser", "arguments": call]]
        try peer.write(JSONSerialization.data(withJSONObject: request))
        Thread.sleep(forTimeInterval: 0.2)
        try peer.write(JSONSerialization.data(withJSONObject: [
            "method": "notifications/cancelled", "params": ["requestId": 27]
        ]))
        let reply = try #require(try peer.read(deadline: .now() + 4))
        let response = try JSONDecoder().decode(HubReply.self, from: reply).response
        let text = try #require(String(bytes: response, encoding: .utf8))
        #expect(text.contains("interrupted") || text.contains("Cancelled"), "\(text)")
        try run([("get", ["property": "title"])])
        #expect(last("get")["value"] == "Joined")
    }
}
