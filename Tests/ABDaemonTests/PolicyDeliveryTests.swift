import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Synchronization
import Testing

extension NavigationPolicyTests {
    @Test func uploadChecksTheDestination() async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            fixture.redirectOn.withLock { $0 = "DOM.setFileInputFiles" }
            let failure = await #expect(throws: ABError.self) {
                try await daemon.command(.pageUpload, [
                    "session": "default", "target": "css=#file", "files": ["/bin/sh"], "timeoutMs": 3000
                ])
            }
            #expect(failure?.code == .policyBlocked)
            #expect(transport.sentCommands.contains { $0.method == "DOM.setFileInputFiles" })
            #expect(transport.sentCommands.contains { $0.params?["url"] == "about:blank" })
        }
    }

    @Test(arguments: ["disabled-by-default-devtools.screenshot", "disabled-*-devtools.screen*", "*"])
    func traceCannotCapturePictures(_ category: String) async throws {
        try await Self.withBrowser { _, daemon, _, transport in
            let error = await #expect(throws: ABError.self) {
                try await daemon.command(.traceStart, ["session": "default", "categories": [.string(category)]])
            }
            #expect(error?.code == .policyBlocked)
            #expect(error?.message.contains("disabled-by-default-devtools.screenshot") == true)
            #expect(!transport.sentCommands.contains { $0.method == "Tracing.start" })
        }
    }

    @Test("browser-R4 error: events", arguments: [false, true])
    func eventsRedactDeniedDocumentsOnly(denied: Bool) async throws {
        try await Self.withBrowser { fixture, daemon, browser, _ in
            if denied { fixture.renderer.withLock { $0 = "https://denied.test/" } }
            let page = try await browser.activePage()
            _ = try await page.dialogStatus()
            let hub = await daemon.sessions.eventHub(for: .default)
            let filter = SessionEventFilter(kinds: [.dialogOpened, .consoleAdded])
            let watcher = await hub.subscribe(filter, replay: false)
            let dialog = CDPEvent(method: "Page.javascriptDialogOpening", params: [
                "type": "prompt", "message": "secret", "defaultPrompt": "secret"
            ])
            await page.handleDialogEvent(dialog)
            await page.emitDialogSignal(dialog)
            await page.handleTelemetryEvent(CDPEvent(method: "Runtime.consoleAPICalled", params: [
                "args": [["type": "string", "value": "secret"]]
            ]))
            let listed = await hub.events(filter, limit: nil).events
            await hub.unsubscribe(watcher.id)
            var watched: [SessionEvent] = []
            for await event in watcher.events { watched.append(event) }
            #expect(watched == listed)
            #expect(listed.count == 2)
            #expect(listed.first?.text == (denied ? "" : "secret"))
            #expect(listed.first?.dialog?.message == (denied ? "" : "secret"))
            #expect(listed.first?.dialog?.defaultPrompt == (denied ? nil : "secret"))
            #expect(listed.last?.console?.text == (denied ? "" : "secret"))
        }
    }

    @Test func hostedAdmissionPrecedesTabMark() async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            try await Self.takeOver(daemon)
            let write = Task {
                try await daemon.admitPageWrite(session: .default)
                let mark = try await daemon.openIfNeeded(session: .default, action: "click")
                try await daemon.checkAfterInteraction(session: .default, mark: mark)
            }
            defer { write.cancel() }
            let deadline = ContinuousClock.now + .seconds(5)
            while await daemon.sessions.control.waiterCount == 0 && ContinuousClock.now < deadline {
                await Task.yield()
            }
            #expect(await daemon.sessions.control.waiterCount == 1)
            fixture.destination.withLock { $0 = .popup }
            _ = try await daemon.sessions.control.release(.default, owner: .cli, force: false, currentURL: "")
            try await write.value
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }
}

#if DEBUG
private extension SessionManager {
    func replacePolicy(_ policy: PolicyEngine) {
        sessions[.default]?.policy = policy
    }
}

extension NavigationPolicyTests {
    @Test func queuedReadUsesEntryAtExecution() async throws {
        try await Self.withBrowser { fixture, daemon, _, _ in
            fixture.destination.withLock { $0 = .denied }
            let manager = daemon.sessions
            let entry = try await manager.runningEntry(.default, autoOpen: false)
            await manager.replacePolicy(.permissive)
            let enqueued = Mutex(false)
            let readTask = try await entry.queue.enqueue {
                entry.queue.observer.withLock { $0 = .init { enqueued.withLock { $0 = true } } }
                defer { entry.queue.observer.withLock { $0 = nil } }
                let read = Task {
                    try await daemon.command(.dialogStatus, ["session": "default"])
                }
                let deadline = ContinuousClock.now + .seconds(5)
                while !enqueued.withLock({ $0 }) && ContinuousClock.now < deadline { await Task.yield() }
                #expect(enqueued.withLock { $0 })
                await manager.replacePolicy(entry.policy)
                return read
            }
            let error = await #expect(throws: ABError.self) { try await readTask.value }
            #expect(error?.code == .policyBlocked)
        }
    }
}
#endif
