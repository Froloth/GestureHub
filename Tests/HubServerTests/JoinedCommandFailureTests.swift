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
    func refusalsAndOptions() throws {
        let cases: [(String, [String: Any])] = [
            ("select", ["target": "css=#choice", "values": ["absent"]]),
            ("fill", ["target": "css=#date", "value": "not a date"]),
            ("click", ["target": "css=#missing", "timeout_ms": 200])
        ]
        for (action, fields) in cases { try refused(action, fields) }
        try run([("click", ["target": "css=#alert"])])
        try refused("click", ["target": "css=#button"])
        try run([("dialog", ["op": "dismiss"])])
        let download = try call("wait", ["download": true, "timeout_ms": 200])
        #expect(download.contains("isError") && download.contains("timeout"), "\(download)")
        try run([("route", [
            "op": "add", "pattern": "*/mock", "behavior": "mock", "body": "answer",
            "headers": ["X-Joined: yes"], "content_type": "text/plain", "status": 201
        ])])
        let script = "fetch('/mock').then(async r=>[r.status,r.headers.get('X-Joined'),await r.text()])"
        #expect(try eval(script) == .array([201, "yes", "answer"]))
        try run([("route", ["op": "clear"])])
        let thrown = try call("js", ["expression": "throw new Error('fixture')"])
        #expect(thrown.contains(#""effect":"sent""#) && thrown.contains(#""sent":["js"]"#), "\(thrown)")
    }

    private func refused(_ action: String, _ fields: [String: Any]) throws {
        let reply = try call(action, fields)
        #expect(reply.contains(#""effect":"refused""#) && !reply.contains("browserctl"), "\(action) \(reply)")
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
        let reply = try call("js", ["expression": js, "timeout_ms": 3000])
        #expect(reply.contains(#""effect":"sent""#) && reply.contains(#""sent":["js"]"#), "\(reply)")
        try run([("wait", ["target": "css=#button"])])
        #expect(try eval("sessionStorage.runs") == "1")
    }

    // A terminal close waits behind js. Model retirement by the service while a command is running.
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
            let args: [String: Any] = [
                "action": "js", "session": session, "expression": js, "timeout_ms": 60_000
            ]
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
                    try run([("request_human", [:])])
                }
                let reply = try #require(try writer.read(deadline: .now() + 4))
                let data = try JSONDecoder().decode(HubReply.self, from: reply).response
                let text = try #require(String(data: data, encoding: .utf8))
                if mode != "request" {
                    #expect(text.contains(#""effect":"sent""#) && text.contains(#""sent":["js"]"#), "\(text)")
                } else {
                    #expect(text.contains(#""value":7"#) && !text.contains("isError"), "\(text)")
                }
            }
            #expect(try eval("3+4") == 7)
        }
        let timeout = try call("js", ["expression": "new Promise(()=>{})", "timeout_ms": 200])
        #expect(timeout.contains(#""effect":"sent""#) && timeout.contains(#""sent":["js"]"#), "\(timeout)")
        #expect(try eval("3+4") == 7)
    }
}

extension JoinedCommandTests {
    @Test func lostSessionAfterSend() throws {
        let command = try BrowserV4Command(["action": "js", "expression": "1"])
        var error = browserError(ABError(.sessionNotFound, "The session ended."))
        for dispatched in [false, true] {
            error.commandDispatched = dispatched
            let answer = command.failure(error)
            let info = try #require(answer["structuredContent"] as? [String: Any])
            #expect(answer["isError"] as? Bool == true)
            #expect((info["effect"] as? String) == (dispatched ? "sent" : "refused"))
        }
    }
}
