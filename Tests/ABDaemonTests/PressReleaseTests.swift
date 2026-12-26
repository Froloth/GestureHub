import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Synchronization
import Testing

/// Every press has one owner. The release follows it once, to the same page, whatever happens in between.
struct PressReleaseTests {
    private typealias Point = TargetResolver.Point

    private static let method = "Input.dispatchMouseEvent"

    private static func button(_ type: String) -> JSONValue {
        ["type": .string(type), "x": 4, "y": 7, "button": "left", "clickCount": 1]
    }

    private static func buttons(_ transport: ScriptedTransport) -> [CDPCommand] {
        transport.sentCommands.filter { $0.method == method && $0.params?["type"] != "mouseMoved" }
    }

    private static func types(_ transport: ScriptedTransport) -> [String] {
        buttons(transport).compactMap { $0.params?["type"]?.stringValue }
    }

    private static func send(_ type: String, to daemon: HostedDaemon) async throws {
        _ = try await daemon.pageCommand(
            session: .default, checkingLease: true, expectedEpoch: nil, method: method, params: button(type))
    }

    private static func drag(_ daemon: HostedDaemon) async throws {
        try await daemon.router.withPage(of: .default, tab: nil) { page async throws(ABError) in
            let gesture = ActionExecutor.DragGesture(from: Point(x: 0, y: 0), to: Point(x: 40, y: 0), sessionID: "main")
            try await ActionExecutor.drag(gesture, handles: nil, deadline: .now + .seconds(5), on: page)
        }
    }

    /// The press moved the page to a denied address, or a person took over: the button still goes up there.
    @Test(arguments: ["denied", "human"])
    func theReleaseReachesThePressedPage(change: String) async throws {
        try await NavigationPolicyTests.withBrowser { fixture, daemon, _, transport in
            try await Self.send("mousePressed", to: daemon)
            if change == "denied" {
                fixture.destination.withLock { $0 = .denied }
            } else {
                try await NavigationPolicyTests.takeOver(daemon)
            }
            try await Self.send("mouseReleased", to: daemon)
            #expect(Self.types(transport) == ["mousePressed", "mouseReleased"])
            #expect(Self.buttons(transport).map(\.sessionId) == ["main", "main"])
            // The press is over. A second release has nothing to end.
            try await Self.send("mouseReleased", to: daemon)
            #expect(Self.types(transport).count == 2)
        }
    }

    @Test func theReleaseDoesNotFollowTheSelectedTab() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { fixture, daemon, _, transport in
            try await Self.send("mousePressed", to: daemon)
            fixture.destination.withLock { $0 = .beforeSwitch }
            _ = try await daemon.command(.tabSwitch, ["session": "default", "tab": "t2"])
            try await Self.send("mouseReleased", to: daemon)
            #expect(Self.buttons(transport).map(\.sessionId) == ["main", "main"])
        }
    }

    /// The press reached the page, and its answer never comes. The timeout says so, and the button goes up.
    @Test func aPressWhoseAnswerIsLostIsStillAPress() async throws {
        try await NavigationPolicyTests.withBrowser(intercept: { command in
            command.params?["type"] == "mousePressed" ? [] : nil
        }, { _, daemon, _, transport in
            let failure = await #expect(throws: ABError.self) {
                try await daemon.pageCommand(
                    session: .default, checkingLease: true, expectedEpoch: nil,
                    (Self.method, Self.button("mousePressed")), timeout: .zero)
            }
            #expect(failure?.code == .timeout)
            #expect(failure?.details?["sent"] == "click", "without it nobody sends the release")
            try await Self.send("mouseReleased", to: daemon)
            #expect(Self.types(transport) == ["mousePressed", "mouseReleased"])
        })
    }

    /// The script answered, but the policy check after it waits for the browser past the page deadline.
    @Test func anAnsweredScriptIsSentWhenThePageTimesOut() async throws {
        let evaluated = Mutex(false)
        try await NavigationPolicyTests.withBrowser(intercept: { command in
            if command.params?["expression"] == "changePage()" { evaluated.withLock { $0 = true } }
            if command.method == "Target.getTargets", evaluated.withLock({ $0 }) { return [] }
            return nil
        }, { _, daemon, _, transport in
            let failure = await #expect(throws: ABError.self) {
                try await daemon.pageCommand(
                    session: .default, checkingLease: true, expectedEpoch: nil,
                    ("Runtime.evaluate", ["contextId": 7, "expression": "changePage()"]), timeout: .zero)
            }
            #expect(transport.sentCommands.last?.method == "Target.getTargets")
            #expect(failure?.code == .timeout)
            #expect(failure?.details?["sent"] == "script")
        })
    }

    @Test func aRefusedPressHasNoRelease() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, transport in
            try await NavigationPolicyTests.takeOver(daemon)
            await #expect(throws: ABError.self) { try await Self.send("mousePressed", to: daemon) }
            try await Self.send("mouseReleased", to: daemon)
            #expect(Self.types(transport).isEmpty)
        }
    }

    /// The answer of the press is a dialog. The page has the button down and gets it up again.
    @Test func aDialogDuringThePressDoesNotKeepTheButtonDown() async throws {
        try await NavigationPolicyTests.withBrowser(intercept: { command in
            guard command.params?["type"] == "mousePressed" else { return nil }
            return [["method": "Page.javascriptDialogOpening", "sessionId": "main", "params": ["type": "alert"]]]
        }, { _, daemon, _, transport in
            await #expect(throws: ABError.self) {
                try await daemon.router.withPage(of: .default, tab: nil) { page async throws(ABError) in
                    try await ActionExecutor.dispatchMouseClick(
                        point: Point(x: 4, y: 7), button: .left, count: 1, sessionID: "main", on: page)
                }
            }
            #expect(Self.types(transport) == ["mousePressed", "mouseReleased"])
        })
    }

    @Test func aDragThatFailsOnItsWayIsReleasedOnceWhereItStopped() async throws {
        try await NavigationPolicyTests.withBrowser(intercept: { command in
            guard command.params?["type"] == "mouseMoved", command.params?["x"] == 20 else { return nil }
            return [["id": .number(Double(command.id)), "error": ["code": -32000, "message": "the page is gone"]]]
        }, { _, daemon, _, transport in
            await #expect(throws: ABError.self) { try await Self.drag(daemon) }
            #expect(Self.types(transport) == ["mousePressed", "mouseReleased"])
            #expect(Self.buttons(transport).last?.params?["x"] == 10, "it never arrived at the destination")
        })
    }

    /// The caller leaves while the answer of the release is on its way.
    @Test func aReleaseWithoutAnAnswerIsNotSentAgain() async throws {
        let released = AsyncStream<Void>.makeStream()
        try await NavigationPolicyTests.withBrowser(intercept: { command in
            guard command.params?["type"] == "mouseReleased" else { return nil }
            released.continuation.yield()
            return []
        }, { _, daemon, _, transport in
            let dragging = Task { try await Self.drag(daemon) }
            for await _ in released.stream { break }
            dragging.cancel()
            await #expect(throws: ABError.self) { try await dragging.value }
            #expect(Self.types(transport) == ["mousePressed", "mouseReleased"])
        })
    }

    /// The caller leaves after the last check and before the release is on the wire.
    @Test func theOwnerSendsTheReleaseThatTheCallerCouldNot() async throws {
        let ended = Mutex(false)
        try await NavigationPolicyTests.withBrowser { _, daemon, browser, transport in
            let page = try await browser.activePage()
            _ = try await page.dialogStatus()
            let failure = await #expect(throws: ABError.self) {
                try await CallerConnection.$ended.withValue({ ended.withLock { $0 } }, operation: {
                    try await page.holding(Self.method, down: Self.button("mousePressed"), up: {
                        ended.withLock { $0 = true }
                        return Self.button("mouseReleased")
                    }, sessionID: "main")
                })
            }
            #expect(failure?.code == .interrupted)
            #expect(Self.types(transport) == ["mousePressed", "mouseReleased"])
            _ = daemon
        }
    }
}
