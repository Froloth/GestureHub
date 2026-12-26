import Foundation
import GestureAutomationServer
import HubCatalog
import HubCore
import HubList
import HubMCP
import PhysicalDeviceKit
import SimulatorCoordination
import Testing

private final class StandIn: HostServices {
    let fallback = RelayFallback()
    func observed(_ versions: Versions?) { fallback.observed(versions) }
    var now: TimeInterval = 0
    var path = "own.app"
    var mayLaunch = true
    var requiresHost = false
    var answersAt = Int.max
    var verifies = true
    var silent = false
    var probes = 0
    var hellos = 0
    var disconnects = 0
    var launches: [String] = []
    var locked = false
    var otherLaunching = false
    var unlockAt = Double.infinity
    var quits = 0
    var quitResult = true
    var delay = 0
    var died = false
    var stale = false
    var launchResult = true
    var age: Double = 60
    var window = false
    var runningPath: String?
    var hello = Hello(versions: Versions(app: "3"), owner: "test")
    var version = "3"
    var refusedTokens: [String]?
    var refusal: String?
    var offered: [Hello] = []
    var timeout: TimeInterval = 0

    func dial() -> Int? {
        probes += 1
        return probes >= answersAt ? probes : nil
    }

    func verify(_: Int) throws {
        if !verifies { throw CocoaError(.fileReadNoPermission) }
    }

    func greet(_: Int, hello: Hello, timeout: TimeInterval) throws -> Welcome {
        offered.append(hello)
        self.timeout = timeout
        hellos += 1
        if silent { throw CocoaError(.fileReadUnknown) }
        return Welcome(versions: Versions(app: version), connection: ConnectionID(), refusal: refusal,
                       refusedTokens: refusedTokens)
    }

    func disconnect(_: Int) { disconnects += 1 }

    func copies() -> [HostCopy] {
        guard let runningPath else { return [] }
        return [HostCopy(path: runningPath, pid: 42, start: 10, age: age + now)]
    }

    func alive(_: HostCopy) -> Bool { !died }
    func hasWindow(_: HostCopy) -> Bool { window }

    func terminate(_: HostCopy) -> Bool {
        #expect(locked)
        quits += 1
        died = delay == 0
        stale = true
        return quitResult
    }

    func launch(_ path: String) -> Bool {
        #expect(locked)
        launches.append(path)
        if launchResult {
            answersAt = probes + 1
            verifies = true
            version = "3"
        }
        return launchResult
    }

    func acquireLock() -> Int32? {
        locked = !otherLaunching || now >= unlockAt
        return locked ? 1 : nil
    }

    func releaseLock(_: Int32) { locked = false }

    func pause() {
        now += 1
        if quits > 0 && delay > 0 {
            delay -= 1
            if delay == 0 { died = true }
        }
        if died && !stale { runningPath = nil }
        stale = false
    }
}

@Test func unverifiedSocketNeverGetsTokens() throws {
    let app = StandIn()
    app.answersAt = 1
    app.verifies = false
    app.hello.tokens = ["secret"]
    app.runningPath = app.path
    #expect(try app.connect(app.hello, wait: false) == nil)
    #expect(app.hellos == 0)
    #expect(app.disconnects == 1)
    #expect(try app.connect(app.hello, wait: true) != nil)
    #expect(app.hellos == 1)
    #expect(app.launches == [app.path])
    #expect(!app.locked)
}

@Test func replaceOnlyDeadAndWindowlessCopies() throws {
    for result in [true, false] {
        let app = StandIn()
        app.runningPath = app.path
        app.quitResult = result
        #expect(try app.connect(app.hello, wait: true) != nil)
        #expect(app.quits == 1)
        #expect(app.launches == [app.path])
        #expect(app.now >= 2)
    }
    let app = StandIn()
    app.runningPath = app.path
    app.window = true
    #expect(try app.connect(app.hello, wait: true) == nil)
    #expect(app.quits == 0)
    #expect(HostCopy.hasWindow(regular: true, windows: []))
    #expect(HostCopy.hasWindow(regular: false, windows: nil))
    #expect(HostCopy.hasWindow(regular: false, windows: [CGSize(width: 460, height: 520)]))
    #expect(!HostCopy.hasWindow(regular: false, windows: [CGSize(width: 10, height: 8)]))
}

@Test func launchRacesAreRechecked() throws {
    for age in [1.0, 12.0] {
        let app = StandIn()
        app.runningPath = app.path
        app.age = age
        app.answersAt = age < 10 ? 6 : 3
        #expect(try app.connect(app.hello, wait: true) != nil)
        #expect(app.launches.isEmpty && app.quits == 0)
    }
    let app = StandIn()
    app.otherLaunching = true
    app.answersAt = 5
    #expect(try app.connect(app.hello, wait: true) != nil)
    #expect(app.launches.isEmpty)
}

/// The reason of an app that runs is no missing app, and its reader must see the difference.
@Test func aRefusalKeepsTheReasonOfTheApp() {
    func isRefused(_ work: () throws -> Void) -> Bool {
        do { try work() } catch HostFailure.refused("Busy.") { return true } catch {}
        return false
    }
    let app = StandIn()
    app.answersAt = 1
    app.refusal = "Busy."
    #expect(isRefused { _ = try app.connect(app.hello, wait: true) })
    #expect(isRefused { _ = try app.existingHost(app.hello) })
    #expect(app.launches.isEmpty && app.quits == 0)
}

@Test func launchFailureAndHeadlessFallback() throws {
    let app = StandIn()
    app.mayLaunch = false
    #expect(try app.connect(app.hello, wait: true) == nil)
    app.requiresHost = true
    #expect(try app.connect(app.hello, wait: false) == nil)
    #expect(throws: HostFailure.self) { try app.connect(app.hello, wait: true) }
    app.requiresHost = false
    app.mayLaunch = true
    app.runningPath = "other.app"
    #expect(try app.connect(app.hello, wait: true) == nil)
    #expect(app.launches.isEmpty)
    app.runningPath = nil
    app.launchResult = false
    #expect(try app.connect(app.hello, wait: true) == nil)
    #expect(app.launches == [app.path])
}

@Test func silentVerifiedHostOnlyPolls() throws {
    for firstAnswer in 1...3 {
        let app = StandIn()
        app.runningPath = app.path
        app.answersAt = firstAnswer
        app.silent = true
        #expect(try app.connect(app.hello, wait: true) == nil)
        #expect(app.now >= 15)
        #expect(app.disconnects == app.hellos && app.hellos > 1)
        #expect(app.quits == 0 && app.launches.isEmpty)
    }
}

@Test func answeringOlderHostRespectsWindow() throws {
    for window in [true, false] {
        let app = StandIn()
        app.runningPath = app.path
        app.answersAt = 1
        app.version = "2.3.0"
        app.window = window
        let connection = try app.connect(app.hello, wait: true)
        #expect((connection == nil) == window)
        #expect(app.quits == (window ? 0 : 1))
        #expect(app.launches == (window ? [] : [app.path]))
    }
}

@Test func lateReplacementAllowsMacDrain() throws {
    let app = StandIn()
    app.runningPath = app.path
    app.age = 0
    app.delay = 6
    #expect(try app.connect(app.hello, wait: true) != nil)
    #expect(app.now >= 16 && app.quits == 1 && app.launches == [app.path])
}

@Test func passiveHostSelection() throws {
    let host = StandIn()
    #expect(try host.existingHost(host.hello) == nil)
    host.runningPath = host.path
    #expect(throws: (any Error).self) { try host.existingHost(host.hello) }
    host.answersAt = 1
    host.silent = true
    #expect(throws: (any Error).self) { try host.existingHost(host.hello) }
    host.silent = false
    host.version = "2"
    #expect(throws: (any Error).self) { try host.existingHost(host.hello) }
    #expect(host.launches.isEmpty && host.quits == 0 && host.disconnects == 2)
}

@Test func retryLaunchLock() throws {
    for launched in [false, true] {
        let app = StandIn()
        app.otherLaunching = true
        app.unlockAt = 2
        if launched { app.answersAt = 4 }
        #expect(try app.connect(app.hello, wait: true) != nil)
        #expect(app.launches == (launched ? [] : [app.path]))
        #expect(app.now < 5 && !app.locked)
    }
}

@Test func passiveReturnNeedsSupport() throws {
    let host = StandIn()
    host.hello.tokens = ["one"]
    #expect(!host.supportsHandoff(host.hello))
    host.answersAt = 1
    #expect(!host.supportsHandoff(host.hello))
    #expect(host.timeout == 1 && host.offered.last?.tokens.isEmpty == true)
    host.refusedTokens = []
    #expect(host.supportsHandoff(host.hello))
    #expect(host.transfer(host.hello) != nil)
    #expect(host.offered.last?.handoff == true && host.offered.last?.tokens == ["one"])
    host.refusedTokens = ["one"]
    #expect(host.transfer(host.hello) == nil)
    #expect(host.disconnects == 3 && host.launches.isEmpty && host.quits == 0)
    var mac = host.hello
    mac.startedAs = "mac-cu"
    let encoder = JSONEncoder()
    let greeting = try encoder.encode(mac)
    #expect(String(data: greeting, encoding: .utf8)?.contains("handoff") == false)
    let reply = Welcome(versions: mac.versions, connection: ConnectionID())
    let answer = try encoder.encode(reply)
    #expect(String(data: answer, encoding: .utf8)?.contains("refusedTokens") == false)
}

@Test func fallbackUsesTheVerifiedVersionAndPath() throws {
    let app = StandIn()
    app.runningPath = app.path
    app.answersAt = 1
    app.version = "2.3.0"
    app.window = true
    #expect(try app.connect(app.hello, wait: true) == nil)
    let reason = app.fallback.state(app, client: app.hello.versions)
    #expect(reason.text == "not now: GestureHub 2.3.0 is running, older than this program (3). "
        + "Ask the person to quit it and open it again.")
    app.answersAt = Int.max
    app.runningPath = "other.app"
    #expect(try app.connect(app.hello, wait: true) == nil)
    #expect(app.fallback.state(app, client: app.hello.versions).text.contains("Another GestureHub is open"))
    app.version = "4"
    app.answersAt = 1
    #expect(try app.connect(app.hello, wait: true)?.1.versions.app == "4")
}

@Test func fallbackChecksAgainAsSoonAsTheAllowanceEnds() throws {
    let app = StandIn()
    app.mayLaunch = false
    try #require(try app.connect(app.hello, wait: true) == nil)
    app.fallback.began(at: app.now)
    let store = LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let allowance = PhysicalDeviceAllowanceStore()
    let local = GestureMCPServer(hub: nil, owner: "test", store: store, physicalAllowance: allowance, heartbeat: false)
    defer { local.closeConnection() }
    let fake = PhysicalDeviceInfo(identifier: UUID(), name: "Fake", platform: .iPhone, connectionState: "connected")
    _ = try allowance.allow(deviceID: fake.identifier.uuidString, in: [fake])
    app.answersAt = 1
    app.refusedTokens = []
    func ready() -> Bool {
        app.fallback.canReturn(app, hello: app.hello, simulator: false, blocked: local.handoffBlock)
    }
    #expect(!ready())
    #expect(app.hellos == 1)
    let reason = app.fallback.state(app, client: app.hello.versions)
    #expect(reason.text.contains("physical release"))
    let args = ["name": "device", "arguments": ["action": "sessions"]] as [String: Any]
    let reply = local.handleRequest(["id": 1, "method": "tools/call", "params": args])
    #expect((reply?["result"] as? [String: Any])?["isError"] as? Bool == false)
    allowance.releaseAll()
    try #require(ready())
    app.hello.tokens = try local.yieldForHandoff()
    #expect(app.transfer(app.hello) != nil)
    #expect(app.offered.last?.handoff == true)
    #expect(app.now == 0)
}
