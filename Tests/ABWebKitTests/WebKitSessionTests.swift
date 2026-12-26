import ABCore
@testable import ABWebKit
import AppKit
import BrowserKit
import Foundation
import Network
import Testing
import WebKit

@MainActor
@Suite(.serialized)
struct WebKitSessionTests {
    private let host = WebKitHost(home: "")
    private func eventually(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }

    private func withPage(
        _ html: String, body: (WebKitSession, String) async throws -> Void
    ) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 14, maximumLength: 4096) { data, _, _, _ in
                if data?.starts(with: "GET /hold ".utf8) == true {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 20) { connection.cancel() }
                    return
                }
                let redirect = data?.starts(with: "GET /redirect ".utf8) == true
                let headers = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                    + "Connection: close\r\nContent-Length: \(html.utf8.count)\r\n\r\n"
                let response = redirect
                    ? "HTTP/1.1 302 Found\r\nLocation: /second\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    : headers + html
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
            }
        }
        listener.start(queue: .global())
        defer { listener.cancel() }
        try await eventually { (listener.port?.rawValue ?? 0) > 0 }
        let port = try #require(listener.port?.rawValue)
        let name = UUID().uuidString
        let session = try host.open(name, presentation: .offscreen, profile: .privateContext)
        defer { try? host.close(name) }
        let base = "http://127.0.0.1:\(port)"
        try await navigate(name, "open", base + "/first")
        try await body(session, base)
    }

    private func navigate(_ name: String, _ action: String, _ argument: String = "") async throws {
        try await Task.detached { [host] in
            let transport = WebKitTransport(host: host, session: name, expectedGeneration: nil, worlds: WorldStore())
            try transport.nav(action, argument)
        }.value
    }

    private func click(_ name: String, x: Double = 20, y: Double = 20) async throws {
        try await Task.detached { [host] in
            let transport = WebKitTransport(host: host, session: name, expectedGeneration: nil, worlds: WorldStore())
            for type in ["mousePressed", "mouseReleased"] {
                _ = try transport.cdp("Input.dispatchMouseEvent", ["type": type, "x": x, "y": y])
            }
        }.value
    }

    private func read(_ expression: String, in view: WKWebView) async throws -> String? {
        try await view.evaluateJavaScript(expression, contentWorld: .defaultClient) as? String
    }

    @Test func navigationReturnsOnTheNewDocument() async throws {
        try await withPage("<title>Navigation</title>") { session, base in
            let view = try session.view()
            #expect(try await read("location.pathname", in: view) == "/first")
            do {
                try await navigate(session.name, "back")
                Issue.record("A missing entry was reported as a successful navigation")
            } catch {
                #expect(String(describing: error).contains("No earlier page"))
            }
            try await navigate(session.name, "navigate", base + "/redirect")
            #expect(try await read("location.pathname", in: view) == "/second")
            try await navigate(session.name, "back")
            #expect(try await read("location.pathname", in: view) == "/first")
            try await navigate(session.name, "forward")
            #expect(try await read("location.pathname", in: view) == "/second")
            try await navigate(session.name, "reload")
            #expect(try await read("location.pathname", in: view) == "/second")
            try await navigate(session.name, "navigate", base + "/second#section")
            #expect(try await read("location.hash", in: view) == "#section")
            try await navigate(session.name, "back")
            #expect(try await read("location.href", in: view) == base + "/second")
        }
        try await offscreenNavigationTimeoutKeepsItsTab()
    }

    @Test func detachedPopupLoadsAndRestoresOpener() async throws {
        let html = """
        <body style="margin:0">
        <a style="display:block;height:60px" href="/link" target="_blank">Link</a>
        <button style="height:60px;width:100px" onclick="window.open('/popup')">Open</button>
        <script>
        document.title = location.pathname + (window.opener ? ' related' : '');
        if (location.pathname == '/popup') document.querySelector('button').onclick = () => window.close();
        </script>
        """
        try await withPage(html) { session, _ in
            let opener = try session.tab()
            try await eventually { opener.view.title == "/first" }
            try await click(session.name)
            try await eventually { session.tabs.last?.view.title == "/link" }
            let link = try #require(session.tabs.last)
            #expect(link.view.window == nil)
            #expect(link.view.frame.size == NSSize(width: 1280, height: 800))
            #expect(session.selected == opener.id)
            try await click(session.name, y: 80)
            try await eventually { session.tabs.last?.view.title == "/popup related" }
            let popup = try #require(session.tabs.last)
            #expect(session.tabs.count == 3)
            #expect(popup.view.window == nil)
            #expect(popup.view.configuration.websiteDataStore === opener.view.configuration.websiteDataStore)
            try await navigate(session.name, "select_tab", popup.id)
            #expect(popup.view.window === session.window)
            try await click(session.name, y: 80)
            try await eventually { session.tabs.count == 2 }
            #expect(session.selected == opener.id)
            #expect(popup.view.window == nil)
        }
    }

    @Test func humanControlSelectsPopupAndFallsBackWhenOpenerCloses() async throws {
        try await withPage("<title>Opener</title>") { session, _ in
            let opener = try session.tab()
            let other = session.addTab(opener: opener.id)
            try session.control.take(owner: "test")
            let popup = session.addTab(opener: opener.id)
            #expect(session.selected == popup.id)
            #expect(popup.view.window === session.window)
            session.webViewDidClose(opener.view)
            #expect(session.selected == popup.id)
            session.webViewDidClose(popup.view)
            #expect(session.selected == other.id)
            try session.control.release(owner: "test")
        }
    }

    private func offscreenNamespacedPasswords() async throws {
        let html = """
        <body><script>
        const ns = 'http://www.w3.org/1999/xhtml';
        const parsed = new DOMParser().parseFromString(
            '<h:input xmlns:h="' + ns + '" type="password"/>', 'application/xhtml+xml');
        const imported = document.importNode(parsed.documentElement, true);
        for (const field of [imported, document.createElementNS(ns, 'h:input')]) {
          field.type = 'password';
          field.value = 'never-print';
          document.body.appendChild(field);
        }
        </script></body>
        """
        try await withPage(html) { session, _ in
            let name = session.name
            try await Task.detached { [host] in
                let transport = WebKitTransport(
                    host: host, session: name, expectedGeneration: nil, worlds: WorldStore())
                let page = try CDPEngine(transport).pageData(textLimit: 100)
                let output = String(describing: page)
                #expect(!output.contains("never-print"), "page-E2: exposed a password")
                #expect(output.components(separatedBy: "value=(hidden)").count == 3, "page-E11: both controls")
            }.value
        }
    }

    private func offscreenNavigationTimeoutKeepsItsTab() async throws {
        try await withPage("<body>ready</body>") { session, base in
            let name = session.name
            let count = session.tabs.count
            await Task.detached { [host] in
                let transport = WebKitTransport(
                    host: host, session: name, expectedGeneration: nil, worlds: WorldStore())
                let failure = #expect(throws: BrowserError.self) { try transport.nav("open", base + "/hold") }
                #expect(failure?.kind == .timeout && failure?.sent == ["open"], "page-E3: sent before timeout")
                #expect(failure?.message.contains("WebKit kept the tab") == true, "page-E3: tab status")
            }.value
            #expect(session.tabs.count == count + 1, "page-E3: tab remains open")
        }
    }

    private func offscreenDispatchBoundaries() async throws {
        let expired = ActionDispatch()
        #expect(!expired.expire(), "calls-F4: expired before dispatch")
        #expect(throws: ABError.self) { try expired.begin() }
        try await withPage("<body>ready</body>") { session, _ in
            let name = session.name
            await Task.detached { [host] in
                let transport = WebKitTransport(
                    host: host, session: name, expectedGeneration: nil, worlds: WorldStore())
                let engine = CDPEngine(transport)
                for expression in ["Promise.resolve(1)", "document.body", "throw new Error('test')"] {
                    let failure = #expect(throws: BrowserError.self) { try engine.runJS(expression) }
                    #expect(failure?.sent == ["js"], "page-E5: script ran")
                }
                let stale = WebKitTransport(host: host, session: name, expectedGeneration: -1, worlds: WorldStore())
                let refusal = #expect(throws: BrowserError.self) { try CDPEngine(stale).press("Enter") }
                #expect(refusal?.sent.isEmpty == true && refusal?.code == "stale_ref", "calls-F4: no input")
            }.value
        }
    }

    @Test func offscreenDialogsComplete() async throws {
        let html = """
        <script>
        alert('notice');
        document.title = [confirm('continue?') === false, prompt('name?', 'default') === null].join(',');
        </script>
        """
        try await withPage(html) { session, _ in
            try await eventually { session.selectedView?.title == "true,true" }
            #expect(session.dialogs.drain() == [
                "WebKit alert: notice (answered OK)", "WebKit confirm: continue? (answered false)",
                "WebKit prompt: name? (answered null)"
            ])
            #expect(session.dialogs.drain().isEmpty)
            let name = session.name
            try await Task.detached { [host] in
                let transport = WebKitTransport(
                    host: host, session: name, expectedGeneration: nil, worlds: WorldStore())
                // Nothing an agent can call shows this window, so the text names another session.
                #expect(try transport.hidden()?.contains("presentation visible") == true)
                let world = try transport.cdp("Page.createIsolatedWorld", [:])
                let context = try #require(world["executionContextId"] as? Int)
                let reply = try transport.cdp("Runtime.evaluate", [
                    "expression": "Promise.resolve(42)", "contextId": context
                ])
                let error = try #require(reply["exceptionDetails"] as? [String: String])
                #expect(error["text"]?.contains("cannot be returned") == true)
            }.value
        }
        try await offscreenNamespacedPasswords()
        try await offscreenDispatchBoundaries()
    }

    @Test func signalsStayClearAfterClick() async throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/signals.html")
        try await withPage(String(contentsOf: fixture, encoding: .utf8)) { session, _ in
            let view = try session.view()
            try await eventually { view.title == "BrowserHub signals" && !view.isLoading }
            let rect = "document.getElementById('go').getBoundingClientRect()"
            let left = try await read("String(\(rect).left)", in: view)
            let top = try await read("String(\(rect).top)", in: view)
            let x = try #require(left.flatMap(Double.init))
            let y = try #require(top.flatMap(Double.init))
            try await click(session.name, x: x + 10, y: y + 10)
            let deadline = ContinuousClock.now + .seconds(6)
            var report = ""
            repeat {
                try await Task.sleep(for: .milliseconds(100))
                report = try await read("document.getElementById('signals').textContent", in: view) ?? ""
            } while !report.contains("click@go:true") && ContinuousClock.now < deadline
            #expect(report.contains("click@go:true"))
            #expect(report.hasPrefix("SIGNALS 0\n"))
        }
    }
}
