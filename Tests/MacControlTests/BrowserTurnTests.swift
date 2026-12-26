import Foundation
import HubCore
@testable import MacControl
import Synchronization
import Testing

/// A flag that another thread sets.
final class Flag: Sendable {
    private let value = Mutex(false)
    var isSet: Bool { value.withLock { $0 } }
    func set(_ isSet: Bool = true) { value.withLock { $0 = isSet } }
}

func connection() -> ClientConnection {
    ClientConnection(pid: getpid(), identity: AgentIdentity(agentName: "test", provider: "test", sessionID: "probe"))
}

/// A call of its own without a number.
func enter(
    _ turn: BrowserTurn, _ client: ClientConnection = connection(), call: Int? = nil, mac: String? = nil,
    seconds: Double = 0, isCancelled: @escaping @Sendable () -> Bool = { false }
) throws -> BrowserGrant {
    let number = call ?? lastCall.withLock { $0 += 1; return $0 }
    return try HostedMac.enter(turn, client: client, call: number, macSessionID: mac, seconds: seconds,
                               isCancelled: isCancelled)
}

private let lastCall = Mutex(1000)

func reason(_ body: () throws -> Void) -> RecoveryReason? {
    #expect(throws: ToolError.self, performing: body)?.reason
}

/// A call that waits for its turn on a thread of its own: other tests can block those of the global queue for seconds.
final class Waiting: Sendable {
    private let done = DispatchSemaphore(value: 0)
    private let result = Mutex<Result<BrowserGrant, any Error>?>(nil)
    var isWaiting: Bool { result.withLock { $0 == nil } }

    /// Returns when the call is at this place of the queue for the desktop.
    init(_ turn: BrowserTurn, _ client: ClientConnection, call: Int? = nil, mac: String? = nil, place: Int) throws {
        let desktop = MacDesktop.current, queue = desktop.coordinator
        Thread.detachNewThread {
            let outcome = MacDesktop.$current.withValue(desktop) {
                Result { try enter(turn, client, call: call, mac: mac, seconds: 30) }
            }
            self.result.withLock { $0 = outcome }
            self.done.signal()
        }
        let end = Date(timeIntervalSinceNow: 15)
        while queue.snapshot().queues[.desktopFocus]?.count != place, Date() < end { usleep(5_000) }
        try #require(queue.snapshot().queues[.desktopFocus]?.count == place)
    }

    func grant() throws -> BrowserGrant {
        try #require(done.wait(timeout: .now() + 15) == .success)
        done.signal()
        return try #require(result.withLock { $0 }).get()
    }
}

struct BrowserTurnTests {
    /// The queues of these tests are their own, and nobody watches the person.
    func onDesktop(_ body: (CoordinationCoordinator) throws -> Void) throws {
        var desktop = MacDesktop()
        desktop.watchBrowserTurn = { _ in {} }
        try MacDesktop.$current.withValue(desktop) { try body(desktop.coordinator) }
    }

    @Test func aBrowserWithoutAMacSessionTakesPart() throws {
        let asked = PermissionGate.shared.count(.approval)
        try onDesktop { queue in
            let client = connection(), act = AgentSession().coordinationHolder(tool: "act")
            let foreground = try enter(.foreground, client, call: 7)
            #expect(queue.holder(for: .desktopFocus)?.sessionID == client.id.string + "/7")
            guard case .timedOut = queue.acquire(resource: .desktopFocus, holder: act, waitSeconds: 0) else {
                Issue.record("act interrupts the input of a browser")
                return
            }
            #expect(reason { _ = try enter(.app("test.app")) } == .resourceBusy)
            foreground.release()
            guard case .acquired = queue.acquire(resource: .desktopFocus, holder: act, waitSeconds: 0) else {
                Issue.record("The turn did not end")
                return
            }
            let error = try #require(#expect(throws: ToolError.self) { _ = try enter(.foreground) })
            #expect(error.localizedDescription.contains(act.label))
            #expect((error as NSError).userInfo["reason"] as? String == "resource_busy")
        }
        #expect(PermissionGate.shared.count(.approval) == asked)
    }

    /// The Mac tools use the same key for the app and the same section.
    @Test func appsAndSectionsAreThoseOfTheMacTools() throws {
        try onDesktop { queue in
            let args: [String: Any] = ["app": "com.apple.finder", "wait": 0, "actions": [["type": "wait"]]]
            func refusal(_ tool: String, beside turn: BrowserTurn) throws -> RecoveryReason? {
                let grant = try enter(turn), client = AgentSession()
                let call = MacTurn(client, tool: tool, args: args)
                call.environment = quietRead()
                call.environment.allowed = { ["com.apple.finder"] }
                defer {
                    call.finish()
                    grant.release()
                }
                // A Mac call waits for a section until it is cancelled.
                let sections = MacDesktop.current.sections
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                    client.disconnect()
                    // The end of a connection wakes only the sections of the process.
                    sections.wakeWaiters()
                }
                return reason {
                    try call.acquire(args, resolve: { canonicalCoordinationAppKey($0) }, inputMode: { "auto" })
                }
            }
            #expect(try refusal("get_app_state", beside: .appSection("Finder")) == .cancelled)
            #expect(try refusal("act", beside: .app("Finder")) == .resourceBusy)
            #expect(queue.snapshot().holders.isEmpty)
            let front = try enter(.frontSection)
            #expect(reason { _ = try enter(.frontSection) } == .resourceBusy)
            front.release()
            try enter(.frontSection).release()
        }
    }

    @Test func theEndIsInReverseOrderAndOnce() throws {
        try onDesktop { queue in
            let client = connection(), id = client.id.string + "/1", key = CoordinationResource.app("test.app")
            let grant = try enter(.app("test.app"), client, call: 1)
            #expect(queue.hasBackgroundGrant(id))
            var states: [Bool] = []
            queue.onChange = { [weak queue] in
                guard let queue, queue.snapshot().holders[key] == nil else { return }
                states.append(queue.hasBackgroundGrant(id))
            }
            grant.release()
            #expect(states.first == true && !queue.hasBackgroundGrant(id))
            queue.onChange = nil

            let next = try enter(.app("test.app"), client, call: 1)
            grant.release()
            #expect(queue.holder(for: key)?.sessionID == id, "A second release ends the next turn")
            #expect(throws: ToolError.self) { try grant.check() }
            try next.check()
            next.release()
            #expect(queue.holder(for: key) == nil)
        }
    }

    /// An abandoned call keeps its turn, also from the next call of its connection.
    @Test func callsOfAConnectionShareNoTurn() throws {
        try onDesktop { queue in
            for turn in [BrowserTurn.foreground, .app("test.app"), .appSection("test.app"), .frontSection] {
                let client = connection(), first = try enter(turn, client)
                #expect(reason { _ = try enter(turn, client) } == .resourceBusy, "\(turn)")
                #expect(reason { _ = try enter(turn) } == .resourceBusy, "\(turn)")
                first.release()
                try enter(turn, client).release()
            }
            #expect(queue.snapshot().holders.isEmpty)
        }
    }

    /// A second call of a connection waits behind another one that waits for the first, and not each for the other.
    @Test(arguments: [BrowserTurn.app("test.app"), .foreground])
    func aSecondCallDoesNotPassTheOther(_ turn: BrowserTurn) throws {
        try onDesktop { queue in
            let client = connection(), first = try enter(.foreground, client, call: 1)
            let other = try Waiting(.foreground, connection(), place: 1)
            #expect(reason { _ = try enter(turn, client, call: 2) } == .resourceBusy)
            let second = try Waiting(turn, client, call: 3, place: 2)
            // The later part of a call passes the others, or its call would wait for itself.
            let part = try enter(.app("test.app"), client, call: 1)
            part.release()
            first.release()
            try other.grant().release()
            try second.grant().release()
            #expect(queue.snapshot().holders.isEmpty)
        }
    }

    /// Both parts touch the desktop. Each keeps what it needs when the other one ends first.
    @Test(arguments: [true, false])
    func thePartsOfACallEndInAnyOrder(_ foregroundFirst: Bool) throws {
        try onDesktop { queue in
            let client = connection(), id = client.id.string + "/1"
            let foreground = try enter(.foreground, client, call: 1), app = try enter(.app("test.app"), client, call: 1)
            (foregroundFirst ? foreground : app).release()
            #expect(queue.hasBackgroundGrant(id) == foregroundFirst)
            #expect((queue.holder(for: .app("test.app"))?.sessionID == id) == foregroundFirst)
            #expect((queue.holder(for: .desktopFocus)?.sessionID == id) == !foregroundFirst)
            #expect(reason { _ = try enter(.foreground) } == .resourceBusy)
            #expect(reason { _ = try enter(.app("test.app")) } == .resourceBusy)
            (foregroundFirst ? app : foreground).release()
            try enter(.foreground).release()
            try enter(.app("test.app")).release()
        }
    }

    @Test func aCallTakesAPartOnce() throws {
        try onDesktop { queue in
            let twice: [(BrowserTurn, BrowserTurn)] = [
                (.foreground, .foreground), (.app("test.app"), .app("test.app")), (.app("test.app"), .app("other.app")),
                (.appSection("test.app"), .appSection("test.app")), (.frontSection, .frontSection)
            ]
            for (turn, again) in twice {
                let client = connection(), first = try enter(turn, client, call: 1)
                let error = #expect(throws: ToolError.self) { _ = try enter(again, client, call: 1, seconds: 20) }
                #expect(error?.message.hasPrefix("This browser call already has a turn for") == true)
                #expect(reason { _ = try enter(turn) } == .resourceBusy, "The refusal gave \(turn) back")
                first.release()
                try enter(again, client, call: 1).release()
            }
            #expect(queue.snapshot().holders.isEmpty)
        }
    }

    /// Nobody gets a turn that is just ending: what a call has, no other call gets.
    @Test func overlappingCallsKeepTheTurn() throws {
        try onDesktop { queue in
            let client = connection(), other = connection(), desktop = MacDesktop.current
            let inside = Mutex(0), broken = Mutex(0)
            DispatchQueue.concurrentPerform(iterations: 4) { _ in
                MacDesktop.$current.withValue(desktop) {
                    for round in 0..<50 {
                        #expect(throws: Never.self) {
                            let grant = try enter(.app("test.app"), client, seconds: 30)
                            if inside.withLock({ $0 += 1; return $0 }) != 1 { broken.withLock { $0 += 1 } }
                            let rival = round.isMultiple(of: 2) ? client : other
                            if (try? enter(.app("test.app"), rival))?.release() != nil { broken.withLock { $0 += 1 } }
                            inside.withLock { $0 -= 1 }
                            grant.release()
                        }
                    }
                }
            }
            #expect(broken.withLock { $0 } == 0)
            #expect(queue.snapshot().holders.isEmpty)
            try enter(.foreground).release()
        }
    }
}

// MARK: - The person

extension BrowserTurnTests {
    /// As for act: the call goes on, and its answer says what is missing.
    @Test func aTurnWithoutTheEventTapHasANotice() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        try onDesktop { _ in
            let grant = try enter(.foreground)
            #expect(grant.notice == nil)
            grant.release()
        }
        var desktop = MacDesktop()
        desktop.watchBrowserTurn = { _ in nil }
        try MacDesktop.$current.withValue(desktop) {
            let grant = try enter(.foreground)
            #expect(grant.notice == macConfiguration.inputMonitoringHelp)
            try grant.check()
            grant.release()
            let app = try enter(.app("test.app"))
            #expect(app.notice == nil)
            app.release()
        }
    }

    @Test func thePersonStopsAForegroundTurn() throws {
        var desktop = MacDesktop()
        var stop: (String) -> Void = { _ in }
        var isHeldAtTheEnd: [Bool] = []
        let queue = desktop.coordinator
        desktop.watchBrowserTurn = { told in
            stop = told
            return { isHeldAtTheEnd.append(queue.holder(for: .desktopFocus) != nil) }
        }
        try MacDesktop.$current.withValue(desktop) {
            let grant = try enter(.foreground)
            try grant.check()
            stop("Stopped: user clicked.")
            stop("Stopped: user scrolled.")
            let error = #expect(throws: ToolError.self) { try grant.check() }
            #expect(error?.message == "Foreground input stopped: Stopped: user clicked." && error?.reason == .cancelled)
            #expect(queue.holder(for: .desktopFocus) != nil, "The caller still lifts what it pressed")
            grant.release()
            grant.release()
            #expect(isHeldAtTheEnd == [true])
        }
    }

    /// The menu gives the ID that the queue shows, and it ends exactly this turn. That of the Mac session is of an act.
    @Test("mac-R34 error") func thePersonTakesTheFocusBack() throws {
        try onDesktop { queue in
            let client = connection(), mac = UUID().uuidString
            let grant = try enter(.foreground, client, mac: mac), other = try enter(.appSection("Finder"), client)
            let next = try Waiting(.foreground, client, mac: mac, place: 1)
            HostedMac.stopBrowser(connection().id.string + "/1")
            try grant.check()
            let shown = try #require(queue.snapshot().holders[.desktopFocus]?.sessionID)
            HostedMac.stopBrowser(mac)
            try grant.check()
            HostedMac.stopBrowser(shown)
            let error = #expect(throws: ToolError.self) { try grant.check() }
            #expect(error?.message == "Desktop input cancelled." && error?.reason == .cancelled)
            try other.check()
            #expect(next.isWaiting, "The caller still lifts what it pressed")
            grant.release()
            other.release()
            let turn = try next.grant()
            try turn.check()
            HostedMac.stopBrowser(shown)
            try turn.check()
            turn.release()
            #expect(queue.snapshot().holders.isEmpty)
        }
    }

    /// One turn has one owner and one interruption.
    @Test func aStopEndsOneTurn() throws {
        var desktop = MacDesktop()
        // The second turn begins after the end of the first, and `grant` waits for it. So nobody reads during a write.
        var stops: [(String) -> Void] = []
        desktop.watchBrowserTurn = { told in
            stops.append(told)
            return {}
        }
        try MacDesktop.$current.withValue(desktop) {
            let client = connection(), first = try enter(.foreground, client)
            let second = try Waiting(.foreground, client, place: 1)
            stops[0]("Stopped: user clicked.")
            #expect(reason { try first.check() } == .cancelled)
            #expect(second.isWaiting, "The stopped call still lifts what it pressed")
            first.release()
            let grant = try second.grant()
            try grant.check()
            // A late report belongs to the old turn.
            stops[0]("Stopped: user scrolled.")
            try grant.check()
            stops[1]("Stopped: user clicked.")
            #expect(reason { try grant.check() } == .cancelled)
            grant.release()
        }
    }

    @Test func aCancelEndsTheWait() throws {
        try onDesktop { _ in
            for turn in [BrowserTurn.foreground, .appSection("test.app")] {
                let held = try enter(turn), flag = Flag()
                defer { held.release() }
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { flag.set() }
                let start = ContinuousClock.now
                #expect(reason { _ = try enter(turn, seconds: 20) { flag.isSet } } == .cancelled)
                #expect(ContinuousClock.now - start < .seconds(10))
            }
            let flag = Flag(), grant = try enter(.foreground) { flag.isSet }
            defer { grant.release() }
            flag.set()
            #expect(reason { try grant.check() } == .cancelled)
        }
    }
}
