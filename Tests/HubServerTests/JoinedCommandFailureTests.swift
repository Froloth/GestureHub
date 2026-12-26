import ABCore
@testable import ABDaemon
import ABFixtureServer
import AutomatedChromeCLI
import BrowserKit
import Foundation
@testable import HubDaemon
import HubIPC
import HubMCP
@testable import HubServer
import Testing

extension CommandSite {
    func call(_ name: String, _ options: [String: Any] = [:], on channel: FrameChannel? = nil) throws -> String {
        var args: [String: Any] = ["action": "command", "command": name, "engine": "chromium", "session": session]
        if !options.isEmpty { args["options"] = options }
        return try host.call(channel ?? peer, args)
    }

    func refusalsAndOptions() throws {
        let cases: [(String, [String: Any])] = [
            ("tab close", [:]), ("select", ["target": "css=#choice", "values": ["absent"]]),
            ("fill", ["target": "css=#choice", "option": "absent"]),
            ("fill", ["target": "css=#date", "value": "not a date"]),
            ("click", ["target": "css=#missing", "timeout_ms": 200])
        ]
        for (command, options) in cases { try refused(command, options) }
        try run([("click", ["target": "css=#alert"])])
        try refused("click", ["target": "css=#button"])
        try run([("dialog dismiss", [:])])
        let download = try call("wait", ["download": true, "timeout_ms": 200])
        #expect(download.contains(#""effect":"none""#) && !download.contains("Sent wait"), "\(download)")
        try run([("get", ["property": "attr", "attr": "id", "target": "css=#button"])])
        #expect(last("get")["value"] == "button")
        try run([("route add", ["pattern": "*/mock", "action": "mock", "body": "answer",
                                "header": ["X-Joined: yes"], "content_type": "text/plain", "status": 201])])
        let script = "fetch('/mock').then(async r=>[r.status,r.headers.get('X-Joined'),await r.text()])"
        #expect(try eval(script) == .array([201, "yes", "answer"]))
        try run([("route clear", [:])])
        let thrown = try call("eval", ["expression": "throw new Error('fixture')"])
        #expect(thrown.contains(#""effect":"sent""#) && thrown.contains("Check before retrying"), "\(thrown)")
    }

    private func refused(_ name: String, _ options: [String: Any]) throws {
        let reply = try call(name, options)
        #expect(reply.contains(#""effect":"refused""#) && reply.contains("Nothing was sent"), "\(name) \(reply)")
        #expect(!reply.contains("uncertain") && !reply.contains("browserctl"), "\(reply)")
    }
}

extension JoinedChromiumTests {
    @Test func releaseHeldWrites() async throws {
        let sent = DispatchSemaphore(value: 0)
        let server = try await FixtureServer.start { request in
            if request.path == "/sent" { sent.signal() }
            return Self.site(request)
        }
        do {
            try await FixtureThread.run {
                let site = try CommandSite(server)
                try site.run([("open", ["url": site.url])])
                try site.navigationDuringEval()
                try site.heldWrites(sent)
            }
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }
}

extension CommandSite {
    func navigationDuringEval() throws {
        let js = """
            new Promise(resolve => {
                const count = Number(sessionStorage.runs || 0) + 1
                sessionStorage.runs = String(count)
                if (count === 1) location.reload()
                else resolve(count)
            })
            """
        let reply = try call("eval", ["expression": js, "timeout_ms": 3000])
        #expect(reply.contains("Sent eval") && reply.contains("uncertain"), "\(reply)")
        try run([("wait", ["target": "css=#button"])])
        #expect(try eval("sessionStorage.runs") == "1")
    }

    // A terminal close waits behind eval. Model retirement by the service while a command is running.
    private func closeRunningSession() throws {
        let current = try host.listener.browser.open(starts: false, home: host.home.path, pid: getpid())
        let daemon = try #require(current?.host.service.current)
        let id = try SessionID(session)
        try blocking { () async throws(ABError) in try await daemon.sessions.close(id) }
    }

    func heldWrites(_ sent: DispatchSemaphore) throws {
        for mode in ["cancel", "disconnect", "request", "close"] {
            let writer = try host.peer()
            defer { writer.close() }
            let finish = mode == "request" ? "setTimeout(()=>resolve(7),1200)" : ""
            let js = "new Promise(resolve=>{fetch('/sent',{cache:'no-store'});\(finish)})"
            let args: [String: Any] = ["action": "command", "engine": "chromium", "command": "eval",
                                       "session": session, "options": ["expression": js, "timeout_ms": 60_000]]
            try writer.write(JSONSerialization.data(withJSONObject: [
                "id": 45, "method": "tools/call", "params": ["name": "browser", "arguments": args]
            ]))
            try #require(sent.wait(timeout: .now() + 4) == .success)
            if mode == "disconnect" {
                writer.close()
            } else {
                if mode == "cancel" {
                    try writer.write(JSONSerialization.data(withJSONObject: [
                        "method": "notifications/cancelled", "params": ["requestId": 45]
                    ]))
                } else if mode == "close" {
                    try closeRunningSession()
                } else {
                    try run([("request-human", [:])])
                }
                let reply = try #require(try writer.read(deadline: .now() + 4))
                let data = try JSONDecoder().decode(HubReply.self, from: reply).response
                let text = try #require(String(data: data, encoding: .utf8))
                if mode != "request" {
                    #expect(text.contains("Sent eval") && text.contains("Check before retrying"), "\(text)")
                } else {
                    #expect(text.contains(#""value":7"#) && !text.contains("isError"), "\(text)")
                }
            }
            #expect(try eval("3+4") == 7)
        }
        let timeout = try call("eval", ["expression": "new Promise(()=>{})", "timeout_ms": 200])
        #expect(timeout.contains("Sent eval") && timeout.contains("uncertain"), "\(timeout)")
        #expect(try eval("3+4") == 7)
    }
}

extension JoinedCommandTests {
    @Test func lostSessionAfterSend() throws {
        let command = try BrowserCommand(["command": "eval", "engine": "chromium", "options": ["expression": "1"]])
        var error = browserError(ABError(.sessionNotFound, "The session ended."))
        for dispatched in [false, true] {
            error.commandDispatched = dispatched
            let answer = command.failure(error)
            let content = try #require(answer["content"] as? [[String: String]])
            let info = try #require(answer["structuredContent"] as? [String: Any])
            #expect(info["effect"] as? String == (dispatched ? "sent" : "refused"))
            let wanted = dispatched ? "Check before retrying" : "Nothing was sent"
            #expect(content.first?["text"]?.contains(wanted) == true)
        }
    }
}
