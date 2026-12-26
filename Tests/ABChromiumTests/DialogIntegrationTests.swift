import ABChromium
import ABCore
import ABFixtureServer
import Foundation
import Testing

/// A command that opens a JavaScript dialog returns with the dialog instead of hanging until its deadline.
@Suite(.enabled(if: TestBrowser.executable != nil, "no Chromium-family browser is installed"), .serialized)
struct DialogIntegrationTests {
    /// Every command below has a 20 second timeout; a liveness failure would take at least that long.
    private static let commandTimeout: Duration = .seconds(20)
    private static let promptly: Duration = .seconds(5)

    @Test func clickOnAlertReturnsPromptlyAndBlocksUntilAccepted() async throws {
        try await withDialogPage { page in
            let position = try await page.eval(expression: """
                (() => { const r = document.querySelector('#alert').getBoundingClientRect();
                    return [Math.floor(r.x + r.width / 2), Math.floor(r.y + r.height / 2)] })()
                """)
            let coords = try #require(position.value.arrayValue)
            try #require(coords.count == 2)
            var tagged = false
            for kind in ["mousePressed", "mouseReleased"] {
                do throws(ABError) {
                    _ = try await page.hostedEngineCommand("Input.dispatchMouseEvent", params: [
                        "type": .string(kind), "button": "left", "clickCount": 1, "x": coords[0], "y": coords[1]
                    ])
                } catch {
                    tagged = error.details?["sent"] == .string("click")
                    #expect(error.message.contains("alert"))
                }
            }
            #expect(tagged)
            let pending = try await page.dialogStatus()
            #expect(pending?.kind == .alert)
            _ = try await page.handleDialog(.dismiss)
        }
        try await withDialogPage { page in
            let clock = ContinuousClock()
            let started = clock.now
            let outcome = try await page.click(target: .css("#alert"), timeout: Self.commandTimeout)
            #expect(clock.now - started < Self.promptly)
            let dialog = try #require(outcome.dialog)
            #expect(dialog.kind == .alert)
            #expect(dialog.message == "Hello from alert")
            #expect(dialog.defaultPrompt == nil)
            #expect(try await page.dialogStatus() == dialog)

            // While the dialog is open, renderer commands fail at once with a hint instead of hanging.
            let blockedStart = clock.now
            let blocked = await #expect(throws: ABError.self) { try await page.snapshot(mode: .interactive) }
            #expect(clock.now - blockedStart < Self.promptly)
            #expect(blocked?.code == .actionFailed)
            #expect(blocked?.hint?.contains("dialog accept") == true)

            let handled = try await page.handleDialog(.accept(promptText: nil))
            #expect(handled.handled == dialog)
            #expect(handled.accepted)
            #expect(handled.dialog == nil)
            #expect(try await page.dialogStatus() == nil)
            #expect(try await outText(page) == "alert:done")
        }
        try await hostedInputInterruptedByDialogs()
    }

    private static let inputHandlers = """
        (() => {
          const field = document.createElement('input');
          document.body.append(field);
          field.onkeydown = () => alert('key');
          field.oninput = () => alert('fill');
          field.focus();
          const menu = document.createElement('select');
          menu.id = 'colors';
          menu.innerHTML = '<option>Red</option><option>Blue</option>';
          menu.onchange = () => confirm('menu');
          document.body.append(menu);
          return true;
        })()
        """

    private func hostedInputInterruptedByDialogs() async throws {
        try await withDialogPage { page in
            _ = try await page.eval(expression: Self.inputHandlers)
            let frame = try await page.hostedEngineCommand("Page.getFrameTree", params: [:])
            let id = try #require(frame["frameTree"]?["frame"]?["id"])
            let world = try await page.hostedEngineCommand("Page.createIsolatedWorld", params: ["frameId": id])
            let context = try #require(world["executionContextId"])
            let select = """
                (() => { const menu = document.querySelector('#colors'); menu.selectedIndex = 1;
                  menu.dispatchEvent(new Event('change', {bubbles:true})); })()
                """
            let commands: [(String, JSONValue)] = [
                ("Input.dispatchKeyEvent", ["type": "rawKeyDown", "key": "a", "code": "KeyA"]),
                ("Input.insertText", ["text": "hello"]),
                ("Runtime.evaluate", ["expression": .string(select), "contextId": context])
            ]
            for ((method, params), tag) in zip(commands, ["key", "fill", "script"]) {
                let failure = await #expect(throws: ABError.self) {
                    try await page.hostedEngineCommand(method, params: params)
                }
                #expect(failure?.details?["sent"] == .string(tag), "calls-F4, page-E4: dialog after dispatch")
                let blocked = await #expect(throws: ABError.self) {
                    try await page.hostedEngineCommand(method, params: params)
                }
                #expect(blocked?.details?["sent"] == nil, "calls-F4: dialog before dispatch")
                _ = try await page.handleDialog(.dismiss)
            }
        }
    }

    @Test func confirmReportsTheAnswerAndPromptTakesText() async throws {
        try await withDialogPage { page in
            let first = try await page.click(target: .css("#confirm"), timeout: Self.commandTimeout)
            #expect(first.dialog?.kind == .confirm)
            #expect(first.dialog?.message == "Proceed?")
            _ = try await page.handleDialog(.dismiss)
            #expect(try await outText(page) == "confirm:false")

            _ = try await page.click(target: .css("#confirm"), timeout: Self.commandTimeout)
            _ = try await page.handleDialog(.accept(promptText: nil))
            #expect(try await outText(page) == "confirm:true")

            let promptTarget = try ActionTarget(parsing: "text=Prompt")
            let prompt = try await page.click(target: promptTarget, timeout: Self.commandTimeout)
            #expect(prompt.dialog?.kind == .prompt)
            #expect(prompt.dialog?.defaultPrompt == "Grace")
            _ = try await page.handleDialog(.accept(promptText: nil))
            #expect(try await outText(page) == "prompt:Grace")

            _ = try await page.click(target: .css("#alert"), timeout: Self.commandTimeout)
            let wrongText = await #expect(throws: ABError.self) {
                try await page.handleDialog(.accept(promptText: "not for an alert"))
            }
            #expect(wrongText?.code == .invalidArguments)
            _ = try await page.handleDialog(.dismiss)

            _ = try await page.click(target: .css("#prompt"), timeout: Self.commandTimeout)
            _ = try await page.handleDialog(.accept(promptText: "Ada Lovelace"))
            #expect(try await outText(page) == "prompt:Ada Lovelace")

            let none = await #expect(throws: ABError.self) { try await page.handleDialog(.dismiss) }
            #expect(none?.code == .targetNotFound)
        }
    }

    @Test func acceptingAConfirmThatNavigatesWaitsForTheNewPage() async throws {
        try await withDialogPage { page in
            let outcome = try await page.click(target: .css("#confirm-leave"), timeout: Self.commandTimeout)
            #expect(outcome.dialog?.kind == .confirm)
            let handled = try await page.handleDialog(.accept(promptText: nil))
            _ = try await page.wait(spec: WaitSpec(urlSubstring: "/inner.html"), timeout: .seconds(10))
            #expect(handled.handled.message == "Leave this page?")
            #expect(try await page.dialogStatus() == nil)
        }
    }

    @Test func evalThatOpensAnAlertReturnsPromptlyWithANullValue() async throws {
        try await withDialogPage { page in
            let clock = ContinuousClock()
            let started = clock.now
            let outcome = try await page.eval(expression: "alert('from eval'); 42", timeout: Self.commandTimeout)
            #expect(clock.now - started < Self.promptly)
            #expect(outcome.value == .null)
            #expect(outcome.dialog?.message == "from eval")
            _ = try await page.handleDialog(.accept(promptText: nil))
            let after = try await page.eval(expression: "6 * 7")
            #expect(after.value == .number(42))
            #expect(after.dialog == nil)
        }
    }

    private func timeoutAfterNavigationDispatch() async throws {
        let release = DispatchSemaphore(value: 0)
        let server = try await FixtureServer.start { request in
            if request.path == "/hold" { _ = release.wait(timeout: .now() + 15) }
            return FixtureResponse(body: "<body><img src='/hold'></body>")
        }
        defer { release.signal(); Task { await server.stop() } }
        try await TestBrowser.with { browser in
            let page = try await browser.activePage()
            let url = try PageURL(parsing: server.url("/loading"))
            let failure = await #expect(throws: ABError.self) { try await page.open(url, timeout: .seconds(2)) }
            #expect(failure?.code == .timeout, "page-E3: loading timed out")
            #expect(failure?.details?["sent"] == .string("navigation"), "page-E3: navigation was sent")
        }
    }

    @Test func openOfAPageThatAlertsWhileLoadingReturnsPromptly() async throws {
        let server = try await FixtureServer.start()
        defer { Task { await server.stop() } }
        try await TestBrowser.with { browser in
            let page = try await browser.activePage()
            let clock = ContinuousClock()
            let started = clock.now
            let outcome = try await page.open(
                try PageURL(parsing: server.url("/dialog-onload.html")), timeout: Self.commandTimeout)
            #expect(clock.now - started < Self.promptly)
            let dialog = try #require(outcome.dialog)
            #expect(dialog.kind == .alert)
            // The bell character in the page text is replaced, so it cannot reach a terminal.
            #expect(dialog.message == "Loaded  with a bell")
            #expect(outcome.url == server.url("/dialog-onload.html"))

            _ = try await page.handleDialog(.dismiss)
            _ = try await page.wait(spec: WaitSpec(loadComplete: true), timeout: .seconds(10))
            let snapshot = try await page.snapshot(mode: .full)
            #expect(SnapshotRenderer.text(snapshot).contains("After the alert"))
        }
        try await timeoutAfterNavigationDispatch()
    }

    @Test func historyEntriesAndRedirectsReportTheURLsThePolicyChecks() async throws {
        let server = try await FixtureServer.start()
        defer { Task { await server.stop() } }
        try await TestBrowser.with { browser in
            let page = try await browser.activePage()
            _ = try await page.open(try PageURL(parsing: server.url("/inner.html")))
            let target = server.url("/inner.html", host: "localhost")
            let encoded = target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            let redirect = server.url("/redirect?to=" + encoded)
            let outcome = try await page.open(try PageURL(parsing: redirect))
            #expect(outcome.url == target)
            #expect(try await page.historyEntryURL(delta: -1) == server.url("/inner.html"))
            #expect(try await page.historyEntryURL(delta: 1) == nil)
            #expect(await page.lastKnownURL() == target)
        }
    }

    // MARK: - Helpers

    private func withDialogPage(_ body: @escaping @Sendable (BrowserPage) async throws -> Void) async throws {
        let server = try await FixtureServer.start()
        defer { Task { await server.stop() } }
        try await TestBrowser.with { browser in
            let page = try await browser.activePage()
            _ = try await page.open(try PageURL(parsing: server.url("/dialogs.html")))
            try await body(page)
        }
    }

    private func outText(_ page: BrowserPage) async throws -> String? {
        try await page.eval(expression: "document.getElementById('out').textContent").value.stringValue
    }
}
