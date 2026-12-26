import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Foundation
import Synchronization
import Testing

extension NavigationPolicyTests {
    private static func answered(_ command: CDPCommand, _ result: JSONValue = [:]) -> JSONValue {
        ["id": .number(Double(command.id)), "result": result]
    }

    private static func opening(_ kind: String) -> JSONValue {
        ["method": "Page.javascriptDialogOpening", "sessionId": "main", "params": ["type": .string(kind)]]
    }

    private static func loaded(_ command: CDPCommand) -> [JSONValue] {
        [
            ["method": "Page.frameNavigated", "sessionId": "main", "params": [
                "frame": ["id": "frame", "loaderId": "two", "url": "https://allowed.test/"]
            ]],
            ["method": "Page.loadEventFired", "sessionId": "main", "params": [:]],
            answered(command)
        ]
    }

    @Test(arguments: [false, true])
    func beforeUnloadDuringOpen(pending: Bool) async throws {
        let moved = Mutex(false)
        let intercept: @Sendable (CDPCommand) -> [JSONValue]? = { command in
            let pendingTarget = !pending && !moved.withLock { $0 }
            switch command.method {
            case "Page.navigate":
                return [Self.opening("beforeunload")]
            case "Page.handleJavaScriptDialog":
                moved.withLock { $0 = true }
                return Self.loaded(command)
            case "Target.getTargets" where pendingTarget:
                return [Self.answered(command, ["targetInfos": [
                    ["type": "page", "targetId": "main", "url": "https://denied.test/"]
                ]])]
            default: return nil
            }
        }
        try await Self.withBrowser(intercept: intercept) { fixture, daemon, _, transport in
            fixture.renderer.withLock { $0 = "https://denied.test/" }
            let result = try await daemon.command(.pageOpen, [
                "session": "default", "url": "https://allowed.test/", "timeoutMs": 5000
            ])
            #expect(result["url"] == "https://allowed.test/")
            #expect(result["navigated"] == true)
            let sent = transport.sentCommands
            #expect(sent.filter { $0.method == "Page.navigate" }.count == 1)
            #expect(sent.first { $0.method == "Page.handleJavaScriptDialog" }?.params?["accept"] == true)
        }
    }

    @Test func clearsConsecutiveAlerts() async throws {
        let first = Mutex(true)
        let intercept: @Sendable (CDPCommand) -> [JSONValue]? = { command in
            guard command.method == "Page.handleJavaScriptDialog" else { return nil }
            let again = first.withLock { value in
                defer { value = false }
                return value
            }
            return again ? [Self.opening("alert"), Self.answered(command)] : [Self.answered(command)]
        }
        try await Self.withBrowser(intercept: intercept) { fixture, daemon, browser, transport in
            fixture.destination.withLock { $0 = .denied }
            try await Self.dialog("alert", on: browser)
            _ = try await daemon.command(.pageOpen, ["session": "default", "url": "https://allowed.test/"])
            let dialogs = transport.sentCommands.filter { $0.method == "Page.handleJavaScriptDialog" }
            #expect(dialogs.map { $0.params?["accept"] } == [false, false])
        }
    }

    @Test(arguments: [RPCMethod.pageForward, .pageReload])
    func pendingTargetDoesNotAuthorizeRenderer(_ method: RPCMethod) async throws {
        try await Self.withBrowser { fixture, daemon, browser, transport in
            fixture.renderer.withLock { $0 = "https://denied.test/" }
            _ = try await browser.activePage().dialogStatus()
            let error = await #expect(throws: ABError.self) {
                try await daemon.command(method, ["session": "default"])
            }
            #expect(error?.code == .policyBlocked)
            #expect(!transport.sentCommands.contains { ["Page.navigate", "Page.reload"].contains($0.method) })
        }
    }

    @Test(arguments: [false, true])
    func refusedHistoryPreservesPrompt(missing: Bool) async throws {
        let intercept: @Sendable (CDPCommand) -> [JSONValue]? = { command in
            guard command.method == "Page.getNavigationHistory", !missing else { return nil }
            return [Self.answered(command, ["currentIndex": 1, "entries": [
                ["id": 1, "url": "https://denied.test/other"], ["id": 2, "url": "https://denied.test/"]
            ]])]
        }
        try await Self.withBrowser(intercept: intercept) { fixture, daemon, browser, transport in
            fixture.destination.withLock { $0 = .denied }
            try await Self.dialog("beforeunload", on: browser)
            let error = await #expect(throws: ABError.self) {
                try await daemon.command(.pageBack, ["session": "default"])
            }
            #expect(error?.code == .policyBlocked)
            #expect(transport.sentCommands.contains { $0.method == "Page.getNavigationHistory" })
            #expect(!transport.sentCommands.contains { $0.method == "Page.handleJavaScriptDialog" })
        }
    }

    @Test func acceptedHistoryDoesNotStepTwice() async throws {
        let moved = Mutex(false)
        let intercept: @Sendable (CDPCommand) -> [JSONValue]? = { command in
            switch command.method {
            case "Page.getNavigationHistory":
                let index: JSONValue = moved.withLock { $0 } ? 1 : 2
                return [Self.answered(command, ["currentIndex": index, "entries": [
                    ["id": 1, "url": "https://allowed.test/old"], ["id": 2, "url": "https://allowed.test/"],
                    ["id": 3, "url": "https://denied.test/"]
                ]])]
            case "Page.handleJavaScriptDialog":
                moved.withLock { $0 = true }
                return Self.loaded(command)
            case "Page.navigateToHistoryEntry": return Self.loaded(command)
            default: return nil
            }
        }
        try await Self.withBrowser(intercept: intercept) { fixture, daemon, browser, transport in
            fixture.renderer.withLock { $0 = "https://denied.test/" }
            try await Self.dialog("beforeunload", on: browser)
            let result = try await daemon.command(.pageBack, ["session": "default", "timeoutMs": 5000])
            #expect(result["navigated"] == true)
            #expect(moved.withLock { $0 })
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigateToHistoryEntry" })
        }
    }

    private static func dismiss(on daemon: HostedDaemon, human: Bool) async throws -> JSONValue {
        if human {
            try await takeOver(daemon)
            return try await daemon.command(.controlHumanInput, [
                "session": "default", "owner": "cli", "action": "dialogDismiss"
            ])
        }
        return try await daemon.command(.dialogDismiss, ["session": "default"])
    }

    @Test(arguments: [false, true])
    func dismissalChecksDestination(human: Bool) async throws {
        try await Self.withBrowser { _, daemon, browser, transport in
            try await Self.dialog("confirm", on: browser)
            let error = await #expect(throws: ABError.self) {
                try await Self.dismiss(on: daemon, human: human)
            }
            #expect(error?.code == .policyBlocked)
            let navigations = transport.sentCommands.filter { $0.method == "Page.navigate" }
            #expect(navigations.map { $0.params?["url"] } == ["about:blank"])
        }
    }

    @Test func navigationCanCloseTab() async throws {
        let closed = Mutex(false)
        let intercept: @Sendable (CDPCommand) -> [JSONValue]? = { command in
            if command.method == "Page.navigate" { closed.withLock { $0 = true } }
            if command.method == "Target.getTargets", closed.withLock({ $0 }) {
                return [Self.answered(command, ["targetInfos": [
                    ["type": "page", "targetId": "other", "url": "https://allowed.test/"]
                ]])]
            }
            return nil
        }
        try await Self.withBrowser(intercept: intercept) { _, daemon, _, _ in
            _ = try await daemon.command(.pageOpen, ["session": "default", "url": "https://allowed.test/"])
            #expect(closed.withLock { $0 })
        }
    }

    @Test(arguments: [false, true])
    func dismissalCanCloseTab(human: Bool) async throws {
        let closed = Mutex(false)
        let intercept: @Sendable (CDPCommand) -> [JSONValue]? = { command in
            if command.method == "Page.handleJavaScriptDialog" { closed.withLock { $0 = true } }
            if command.method == "Target.getTargets", closed.withLock({ $0 }) {
                return [Self.answered(command, ["targetInfos": [
                    ["type": "page", "targetId": "other", "url": "https://allowed.test/"]
                ]])]
            }
            return nil
        }
        try await Self.withBrowser(intercept: intercept) { _, daemon, browser, transport in
            try await Self.dialog("confirm", on: browser)
            let result = try await Self.dismiss(on: daemon, human: human)
            #expect(closed.withLock { $0 })
            if !human { #expect(result["handled"]?["message"]?.stringValue?.isEmpty == true) }
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }
}
