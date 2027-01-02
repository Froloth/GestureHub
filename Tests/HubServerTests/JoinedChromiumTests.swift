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
        try site.run([
            ("open", ["url": site.url]), ("navigate", ["url": server.url("/second")]),
            ("back", [:]), ("forward", [:]), ("back", [:]),
            ("console", ["op": "capture", "state": "on"]), ("reload", [:]),
            ("wait", ["target": "css=.absent", "state": "hidden"]),
            ("read", ["view": "both", "focus": false]), ("tabs", [:])
        ])
        #expect(site.last("read")["title"] == "Joined")
        #expect(site.last("wait")["matched"] == true)
        let readText = site.text("read")
        #expect(readText.contains("Light") && readText.contains("Inside shadow"))
        #expect(try site.eval("typeof window.privateVariable") == "undefined")
        #expect(try site.eval("window.privateVariable", main: true) == "only-main")
        try site.refusalsAndOptions()
        try actions(site)
        try telemetry(site)
        try desktopAndState(site)
        for artifact in ["trace", "capture.png", "page.pdf", "web.har"] {
            let data = try Data(contentsOf: URL(fileURLWithPath: site.file(artifact)))
            #expect(!data.isEmpty, "\(artifact)")
        }
    }

    private func actions(_ site: CommandSite) throws {
        try Data("file".utf8).write(to: URL(fileURLWithPath: site.file("input")))
        try site.run([("read", ["view": "semantic"])])
        let rows = try #require(site.last("read")["semantic"]?["rows"]?.arrayValue)
        let light = try #require(rows.first { $0["role"] == "button" && $0["name"] == "Light" })
        let ref = try #require(light["ref"]?.stringValue)
        let gen = try #require(site.last("read")["generation"]?.intValue)
        try site.run([
            ("hover", ["target": ref, "expected_generation": gen]),
            ("select", ["target": "css=#choice", "values": ["Blue"]]),
            ("fill", ["target": "css=#text", "value": "abc"]),
            ("type", ["target": "css=#text", "text": "d"]),
            ("fill", ["target": "css=#password", "value": "concealed-value"]),
            ("read", ["view": "both", "focus": false]),
            ("press", ["target": "css=#password", "key": "x"]),
            ("upload", ["target": "css=#file", "files": [site.file("input")]]),
            ("drag", ["source": "css=#button", "destination": "css=#text"]),
            ("scroll", ["dy": 20]),
            ("screenshot", ["output": site.file("capture.png")]),
            ("pdf", ["output": site.file("page.pdf")]),
            ("click", ["target": "css=#alert"]), ("dialog", ["op": "status"]),
            ("dialog", ["op": "dismiss"]), ("click", ["target": "css=#alert"]), ("dialog", ["op": "accept"])
        ])
        #expect(try site.eval("document.querySelector('#button').dataset.over") == "yes")
        #expect(site.text("dialog").isEmpty || !site.text("dialog").contains("error"))
        #expect(try site.eval("document.querySelector('#choice').value") == "b")
        #expect(try site.eval("document.querySelector('#file').files.length") == 1)
    }

    private func telemetry(_ site: CommandSite) throws {
        try site.run([("console", ["op": "list"]), ("cookies", ["op": "list"]), ("network", ["op": "list"])])
        #expect(site.text("console").contains("joined-marker"))
        #expect(site.text("cookies").contains("cmd") && !site.text("cookies").contains("synthetic-cookie"))
        let traffic = site.text("network")
        #expect(traffic.contains("/api?token=") && !traffic.contains("synthetic-") && traffic.contains("REDACTED"))
        try site.run([
            ("har", ["path": site.file("web.har")]), ("network", ["op": "clear"]), ("console", ["op": "clear"]),
            ("emulate", ["op": "viewport", "width": 390, "height": 844]),
            ("emulate", ["op": "ua", "user_agent": "JoinedFixture"]), ("reload", [:]),
            ("wait", ["fn": "!!document.body.dataset.message"])
        ])
        #expect(try site.eval("innerWidth") == 390)
        #expect(try site.eval("navigator.userAgent") == "JoinedFixture")
        try site.run([("events", ["kinds": "networkRecorded"])])
        #expect(site.text("events").contains("REDACTED"))
        try site.run([
            ("emulate", ["op": "reset"]),
            ("route", ["op": "add", "pattern": "*/frame", "behavior": "block"]),
            ("reload", [:]), ("route", ["op": "list"])
        ])
        let rule = try #require(site.last("route")["routes"]?.arrayValue?.first)
        #expect((rule["hits"]?.intValue ?? 0) > 0)
        try site.run([("route", ["op": "remove", "id": rule["id"]?.stringValue ?? ""]), ("route", ["op": "clear"])])
    }

    private func desktopAndState(_ site: CommandSite) throws {
        try site.run([
            ("cookies", ["op": "delete", "name": "cmd", "path": "/"]), ("cookies", ["op": "clear"]),
            ("storage", ["op": "set", "scope": "local", "key": "foo", "value": "bar"]),
            ("storage", ["op": "get", "scope": "local", "key": "foo"]),
            ("storage", ["op": "delete", "scope": "local", "key": "foo"]),
            ("storage", ["op": "clear", "scope": "local"]),
            ("download", ["op": "list"]),
            ("permissions", ["op": "grant", "permissions": ["geolocation"]]),
            ("permissions", ["op": "reset"]),
            ("history", ["scope": "tab"]),
            ("bookmarks", ["op": "add", "url": site.url, "title": "Home"]),
            ("bookmarks", ["op": "list"])
        ])
        let bookmarkID = try #require(site.last("bookmarks")["bookmarks"]?.arrayValue?.first?["id"]?.stringValue)
        try site.run([
            ("bookmarks", ["op": "remove", "id": bookmarkID]),
            ("trace", ["op": "start"]), ("read", ["view": "reader"]),
            ("trace", ["op": "stop", "path": site.file("trace")]),
            ("events", ["limit": 4]), ("control", [:]), ("wait_human_done", [:]),
            ("request_human", ["reason": "fixture"])
        ])
        #expect(site.last("request_human")["handoff"] != nil)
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
        try run([("js", ["expression": js, "main_world": main])])
        return try #require(last("js")["value"])
    }

    func call(_ action: String, _ fields: [String: Any] = [:], on channel: FrameChannel? = nil) throws -> String {
        var args = fields
        args["action"] = action
        args["session"] = session
        return try host.call(channel ?? peer, args)
    }

    func run(_ rows: [(String, [String: Any])]) throws {
        for (action, fields) in rows {
            let raw = try call(action, fields)
            try #require(!raw.contains("isError"), "\(action) \(raw.prefix(500))")
            if action == "read" { #expect(!raw.contains("concealed-value")) }
            let reply = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
            let info = try #require(reply["result"]?["structuredContent"], "\(action) \(raw.prefix(240))")
            #expect(info["session"]?.stringValue == session && info["engine"] == "chromium")
            if ["open", "click", "select_tab"].contains(action) {
                #expect(info["effect"] == "sent" && info["sent"] == .array([.string(action)]))
            }
            if ["wait", "read"].contains(action) { #expect(info["effect"] == "verified") }
            let op = fields["op"] as? String
            if ["tabs", "events"].contains(action)
                || (["console", "network", "cookies"].contains(action) && (op == nil || op == "list")) {
                #expect(info["effect"] == nil)
            }
            results[action] = info["result"]
            if ["network", "cookies", "events"].contains(action) && (op == nil || op == "list") {
                #expect(!raw.contains("synthetic-"))
            }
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
        let cli = try host.peer { hello in
            hello.startedAs = "browserctl"
            hello.browser?.starts = true
        }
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
            if first == "tabs" { try run([("tabs", [:])]) }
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
        let first = try call("tabs")
        #expect(first.contains(TemporaryProfile.note))
        #expect(try !call("tabs").contains(TemporaryProfile.note))
        _ = try eval("localStorage.setItem('stored','temporary'); true")
        try rpc("session.close")
        try rpc("page.open", ["url": url])
        #expect(try eval("localStorage.getItem('stored')") == .null)
    }

    func limits() throws {
        let limited = try host.peer { hello in
            hello.browser?.allow = ["127.0.0.1"]
            hello.browser?.noEval = true
        }
        defer { limited.close() }
        for name in ["events", "tabs"] {
            let refused = try call(name, on: limited)
            #expect(refused.contains("policy_blocked") && !refused.contains("effect"), "\(refused)")
        }
        session = "limited"
        #expect(try !call("tabs", on: limited).contains("isError"))
        #expect(try !call("open", ["url": url], on: limited).contains("isError"))
        #expect(try call("js", ["expression": "document.title"], on: limited).contains("policy_blocked"))
        #expect(try call("wait", ["fn": "true"], on: limited).contains("policy_blocked"))
        let denied = url.replacingOccurrences(of: "127.0.0.1", with: "localhost")
        let refused = try call("open", ["url": denied], on: limited)
        #expect(refused.contains("policy_blocked") && refused.contains(#""effect":"refused""#))
        try run([("read", ["view": "reader"])])
        #expect(last("read")["title"] == "Joined")
    }

    func gate(_ target: String) throws {
        let reply = try call("open", ["url": target])
        #expect(reply.contains("human_required") && reply.contains(#""effect":"sent""#), "\(reply)")
        #expect(reply.contains(#""sent":["open"]"#) && reply.contains("handoff"))
        try run([("open", ["url": url]), ("read", ["view": "reader"])])
        #expect(last("read")["title"] == "Joined")
    }

    func control() throws {
        session = "temporary"
        try rpc("control.takeover")
        let blocked = try call("read", ["view": "reader"])
        #expect(blocked.contains("human_required") && !blocked.contains("Joined") && !blocked.contains("effect"))
        try rpc("control.handback")
        try run([("wait_human_done", [:])])
        let args: [String: Any] = [
            "action": "wait", "session": session, "target": "css=.pending", "timeout_ms": 60_000
        ]
        let request: [String: Any] = [
            "id": 27, "method": "tools/call", "params": ["name": "browser", "arguments": args]
        ]
        try peer.write(JSONSerialization.data(withJSONObject: request))
        Thread.sleep(forTimeInterval: 0.2)
        try peer.write(JSONSerialization.data(withJSONObject: [
            "method": "notifications/cancelled", "params": ["requestId": 27]
        ]))
        let reply = try #require(try peer.read(deadline: .now() + 4))
        let response = try JSONDecoder().decode(HubReply.self, from: reply).response
        let text = try #require(String(bytes: response, encoding: .utf8))
        #expect(text.contains("interrupted") || text.contains("Cancelled"), "\(text)")
        try run([("read", ["view": "reader"])])
        #expect(last("read")["title"] == "Joined")
    }
}
