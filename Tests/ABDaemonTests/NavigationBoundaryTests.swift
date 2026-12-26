import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Foundation
import Synchronization
import Testing

extension NavigationPolicyTests {
    @Test(arguments: ["back", "forward", "reload"], [false, true])
    func historyLeavesDeniedDocumentIntact(_ action: String, human: Bool) async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            fixture.destination.withLock { $0 = .denied }
            if human { try await Self.takeOver(daemon) }
            let failure = await #expect(throws: ABError.self) {
                if human {
                    _ = try await daemon.command(.controlHumanInput, [
                        "session": "default", "owner": "cli", "action": .string(action)
                    ])
                } else {
                    let method = try #require(RPCMethod(rawValue: "page." + action))
                    _ = try await daemon.command(method, ["session": "default"])
                }
            }
            #expect(failure?.code == .policyBlocked)
            let sent = transport.sentCommands.map(\.method)
            #expect(!sent.contains("Page.navigate"))
            #expect(!sent.contains("Page.reload"))
            #expect(!sent.contains("Page.navigateToHistoryEntry"))
        }
    }

    @Test func reloadUsesTargetAfterFailedLoad() async throws {
        try await Self.withBrowser { fixture, daemon, browser, transport in
            fixture.renderer.withLock { $0 = "chrome-error://chromewebdata/" }
            _ = try await browser.activePage().dialogStatus()
            _ = try await daemon.command(.pageReload, ["session": "default", "timeoutMs": 3000])
            #expect(transport.sentCommands.contains { $0.method == "Page.reload" })
        }
    }

    static func dialog(_ kind: String, on browser: ChromiumBrowser) async throws {
        let page = try await browser.activePage()
        _ = try await page.dialogStatus()
        let event = CDPEvent(method: "Page.javascriptDialogOpening", params: [
            "type": .string(kind), "message": "secret", "defaultPrompt": "secret"
        ])
        await page.handleDialogEvent(event)
    }

    @Test(arguments: ["alert", "confirm", "prompt", "beforeunload"])
    func leavesDeniedDialog(_ kind: String) async throws {
        try await Self.withBrowser { fixture, daemon, browser, transport in
            fixture.destination.withLock { $0 = .denied }
            try await Self.dialog(kind, on: browser)
            _ = try await daemon.command(.pageOpen, ["session": "default", "url": "https://allowed.test/"])
            let commands = ["Page.handleJavaScriptDialog", "Page.navigate"]
            let sent = transport.sentCommands.filter { commands.contains($0.method) }
            #expect(sent.map(\.method) == ["Page.handleJavaScriptDialog", "Page.navigate"])
            #expect(sent.first?.params?["accept"] == .bool(kind == "beforeunload"))
            #expect(sent.last?.params?["url"] == "https://allowed.test/")
        }
    }

    @Test func dismissRedactsAndDoesNotClear() async throws {
        try await Self.withBrowser { fixture, daemon, browser, transport in
            fixture.destination.withLock { $0 = .denied }
            try await Self.dialog("prompt", on: browser)
            let result = try await daemon.command(.dialogDismiss, ["session": "default"])
            #expect(result["handled"]?["message"]?.stringValue?.isEmpty == true)
            #expect(result["handled"]?["defaultPrompt"] == nil)
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }

    @Test func blankingAcceptsBeforeUnload() async throws {
        try await Self.withBrowser { fixture, daemon, browser, transport in
            let mark = try await daemon.openIfNeeded(session: .default, action: "click")
            fixture.destination.withLock { $0 = .denied }
            try await Self.dialog("beforeunload", on: browser)
            let blocked = await #expect(throws: ABError.self) {
                try await daemon.checkAfterInteraction(session: .default, mark: mark)
            }
            #expect(blocked?.code == .policyBlocked)
            let answer = transport.sentCommands.first { $0.method == "Page.handleJavaScriptDialog" }
            #expect(answer?.params?["accept"] == true)
            #expect(transport.sentCommands.contains { $0.params?["url"] == "about:blank" })
        }
    }

    @Test(arguments: [false, true])
    func attachedDocumentIsChecked(popup: Bool) async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            if popup {
                fixture.destination.withLock { $0 = .beforeSwitch }
                fixture.redirectOn.withLock { $0 = "popup" }
            } else {
                fixture.renderer.withLock { $0 = "https://denied.test/" }
            }
            let failure = await #expect(throws: ABError.self) {
                try await daemon.command(.pageSnapshot, ["session": "default", "tab": .string(popup ? "t2" : "t1")])
            }
            #expect(failure?.code == .policyBlocked)
            let methods = transport.sentCommands.map(\.method)
            #expect(methods.contains("Target.attachToTarget"))
            #expect(!methods.contains("Page.navigate"))
            #expect(!methods.contains("Runtime.evaluate"))
        }
    }

    @Test(arguments: [RPCMethod.pageScreenshot, .pagePDF, .cookieList])
    func deniesContentBeforeDelivery(_ method: RPCMethod) async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: output) }
            let trigger = switch method {
            case .pageScreenshot: "Page.captureScreenshot"
            case .pagePDF: "Page.printToPDF"
            default: "Storage.getCookies"
            }
            fixture.redirectOn.withLock { $0 = trigger }
            var params: [String: JSONValue] = ["session": "default"]
            if method != .cookieList { params["outputPath"] = .string(output.path) }
            let failure = await #expect(throws: ABError.self) { try await daemon.command(method, params) }
            #expect(failure?.code == .policyBlocked)
            #expect(transport.sentCommands.contains { $0.method == trigger })
            #expect(!FileManager.default.fileExists(atPath: output.path))
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }

    @Test func connectedOpenerChainDeterminesOwnership() async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            fixture.extra.withLock { $0 = [["type": "page", "targetId": "old", "url": "https://allowed.test/"]] }
            let first = try await daemon.openIfNeeded(session: .default, action: "click")
            fixture.extra.withLock { extra in
                extra.append(["type": "page", "targetId": "other", "url": "https://denied.test/", "openerId": "old"])
            }
            try await daemon.checkAfterInteraction(session: .default, mark: first)
            let second = try await daemon.openIfNeeded(session: .default, action: "click")
            fixture.extra.withLock { extra in
                extra.append(["type": "page", "targetId": "child", "url": "https://denied.test/", "openerId": "parent"])
                extra.append(["type": "page", "targetId": "parent", "url": "https://allowed.test/", "openerId": "main"])
            }
            let failure = await #expect(throws: ABError.self) {
                try await daemon.checkAfterInteraction(session: .default, mark: second)
            }
            #expect(failure?.code == .policyBlocked)
            #expect(transport.sentCommands.filter { $0.method == "Page.navigate" }.map(\.sessionId) == ["child"])
        }
    }

    @Test func launchedBrowserOwnsOpenerlessPopup() async throws {
        try await Self.withBrowser(launched: true) { fixture, daemon, browser, transport in
            #expect(!browser.isExternal)
            let failure = await #expect(throws: ABError.self) {
                try await Self.act("withoutOpener", on: daemon.router, fixture: fixture)
            }
            #expect(failure?.code == .policyBlocked)
            #expect(transport.sentCommands.filter { $0.method == "Page.navigate" }.map(\.sessionId) == ["popup"])
        }
    }

    @Test func hostedMarkExpiresAtHandback() async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            let mark = try await daemon.openIfNeeded(session: .default, action: "click")
            try await Self.takeOver(daemon)
            fixture.destination.withLock { $0 = .popup }
            _ = try await daemon.sessions.control.release(.default, owner: .cli, force: false, currentURL: "")
            let failure = await #expect(throws: ABError.self) {
                try await daemon.checkAfterInteraction(session: .default, mark: mark)
            }
            #expect(failure?.code == .policyBlocked)
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }

    @Test func humanPopupIsCheckedUnderTheLease() async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            try await Self.takeOver(daemon)
            fixture.extra.withLock { $0 = [["type": "page", "targetId": "old", "url": "https://denied.test/"]] }
            fixture.opensOnClick.withLock { $0 = true }
            let failure = await #expect(throws: ABError.self) {
                try await daemon.command(.controlHumanInput, [
                    "session": "default", "owner": "cli", "action": "mouseClick", "x": 1, "y": 2
                ])
            }
            #expect(failure?.code == .policyBlocked)
            #expect(transport.sentCommands.filter { $0.method == "Page.navigate" }.map(\.sessionId) == ["popup"])
        }
    }

    @Test(arguments: ["mouseMove", "mouseClick", "mouseDragMove"])
    func deniedDocumentGetsNoPointerInput(_ action: String) async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            try await Self.takeOver(daemon)
            fixture.destination.withLock { $0 = .denied }
            let refusal = await #expect(throws: ABError.self) {
                try await daemon.command(.controlHumanInput, [
                    "session": "default", "owner": "cli", "action": .string(action), "x": 1, "y": 2
                ])
            }
            #expect(refusal?.code == .policyBlocked)
            #expect(!transport.sentCommands.contains { $0.method.hasPrefix("Input.") })
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }

    @Test func deniedDocumentStillReceivesMouseUp() async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            try await Self.takeOver(daemon)
            fixture.destination.withLock { $0 = .denied }
            _ = try await daemon.command(.controlHumanInput, [
                "session": "default", "owner": "cli", "action": "mouseUp", "x": 1, "y": 2
            ])
            #expect(transport.sentCommands.contains { $0.params?["type"] == "mouseReleased" })
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }
}
