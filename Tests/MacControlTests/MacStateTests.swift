import ApplicationServices
import Foundation
@testable import HubCatalog
import HubCore
@testable import MacControl
import Synchronization
import Testing

/// What `help` says about now, for each action of the Mac tools. No test here reads this Mac.
@Suite(.serialized)
struct MacStateTests {
    /// A Mac with nothing allowed, where Chrome is installed and not open.
    static func bare() throws -> MacProbe {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        return with(MacProbe()) { probe in
            probe.hasAccessibility = { false }
            probe.hasScreen = { false }
            probe.wasAsked = { _ in false }
            probe.automation = { _ in Int32(procNotFound) }
            probe.allowed = { [] }
            probe.front = { nil }
            probe.hasSheet = { _ in
                Issue.record("A window is read without a permission")
                return true
            }
            probe.isRunning = { _ in false }
            probe.isInstalled = { _ in true }
            probe.hasExtension = { false }
        }
    }

    private static func granted() throws -> MacProbe {
        try with(bare()) { probe in
            probe.hasAccessibility = { true }
            probe.hasScreen = { true }
            probe.automation = { _ in 0 }
            probe.hasSheet = { _ in false }
            probe.hasExtension = { true }
        }
    }

    private static func with(_ probe: MacProbe, _ change: (inout MacProbe) -> Void) -> MacProbe {
        var copy = probe
        change(&copy)
        return copy
    }

    private static func page(
        _ entry: Entry, _ probe: MacProbe, _ client: AgentSession = AgentSession()
    ) throws -> String {
        let input = ["tool": entry.tool, "action": entry.action].filter { !$0.value.isEmpty }
        let result = macHelpResult(input, for: client, probe)
        #expect(result["isError"] as? Bool != true)
        return try #require((result["content"] as? [[String: Any]])?.first?["text"] as? String)
    }

    private static func now(_ text: String) -> [String] {
        text.split(separator: "\n").filter { $0.hasPrefix("Now") }.map(String.init)
    }

    private static func now(
        _ name: String, _ probe: MacProbe, _ client: AgentSession = AgentSession()
    ) throws -> String {
        let entry = try #require(MacCatalog.entries.first { $0.name == name }, "No entry \(name)")
        return try now(page(entry, probe, client)).joined(separator: "\n")
    }

    private static var actions: [Entry] {
        MacCatalog.entries.filter { $0.kind == .action && !$0.names(on: .macCU).isEmpty }
    }

    // MARK: Nothing is allowed

    /// Each action says that it does not work and what the person does, and nobody is asked.
    @Test func allPermissionsMissing() throws {
        let probe = try Self.bare(), before = PermissionGate.shared.promptCount
        #expect(Self.actions.count > 20)
        for entry in Self.actions {
            let lines = try Self.now(Self.page(entry, probe))
            #expect(!lines.isEmpty, "\(entry.name)")
            if entry.tool != "browser" {
                let says = "Now: not now: the permission Accessibility is missing. "
                #expect(lines.count == 1 && lines[0].hasPrefix(says), "\(entry.name): \(lines)")
                #expect(lines[0].contains("opens System Settings, Privacy & Security, Accessibility"), "\(lines)")
            }
            #expect(!lines.contains { $0.hasSuffix(": available") || $0.hasSuffix("unknown until first use") },
                    "\(entry.name): \(lines)")
        }
        #expect(PermissionGate.shared.promptCount == before)
    }

    /// The page of System Settings opens at the first question of the process only.
    @Test func theCureAfterTheQuestion() throws {
        let probe = try Self.with(Self.bare()) { $0.wasAsked = { $0 == .accessibility } }
        let text = try Self.now("act", probe)
        #expect(text.contains("then quits") && text.contains("opens it again") && !text.contains("The next call"))
    }

    // MARK: Permissions

    @Test func onlyThePictureNeedsScreenRecording() throws {
        let probe = try Self.with(Self.granted()) { $0.hasScreen = { false } }
        for name in ["act", "get_app_state"] {
            let text = try Self.now(name, probe)
            #expect(text.hasPrefix("Now: available in part: a picture is not possible"), "\(text)")
        }
        #expect(try !Self.now("tutor start", probe).contains("Screen Recording"))
        let picture = try Self.now("mac-cu browser screenshot", probe)
        #expect(picture.contains("not now: the permission Screen Recording is missing"), "\(picture)")
    }

    @Test(arguments: [
        (0, nil, "Now"), (errAEEventNotPermitted, "did not allow", "not now"),
        (errAEEventWouldRequireUserConsent, "macOS asks the person once", "unknown until first use"),
        (procNotFound, "is not open", "unknown until first use")
    ]) func automation(_ status: Int, _ says: String?, _ state: String) throws {
        let probe = try Self.with(Self.granted()) { probe in
            probe.automation = { _ in Int32(status) }
            probe.allowed = { ["google chrome"] }
        }
        let lines = try Self.now("mac-cu browser tabs", probe).split(separator: "\n")
        let line = try #require(lines.first { $0.contains("apple_events") } ?? lines.first)
        #expect(line.contains(state), "\(line)")
        if let says { #expect(line.contains(says), "\(line)") } else { #expect(line.hasSuffix("available"), "\(line)") }
    }

    /// The picture of the window sends no event to the browser.
    @Test func thePictureNeedsNoAutomation() throws {
        let probe = try Self.with(Self.granted()) { probe in
            probe.automation = { _ in Int32(errAEEventNotPermitted) }
            probe.allowed = { ["google chrome"] }
        }
        for (name, isMissing) in [("mac-cu browser screenshot", false), ("mac-cu browser page", true)] {
            let lines = try Self.now(name, probe).split(separator: "\n")
            let line = try #require(lines.first { $0.contains("apple_events") } ?? lines.first)
            #expect(line.contains("did not allow") == isMissing, "\(line)")
        }
    }

    // MARK: Approval

    @Test func approvedApps() throws {
        let probe = try Self.granted(), client = AgentSession()
        let first = try Self.now("act", probe, client)
        #expect(first.hasPrefix("Now: unknown until first use: the person is asked for each app"), "\(first)")
        client.approvedApps = ["notes"]
        let always = Self.with(probe) { $0.allowed = { ["com.example.app"] } }
        let text = try Self.now("act", always, client)
        #expect(text.hasPrefix("Now: available in part: allowed are com.example.app, notes. "), "\(text)")
        let many = Self.with(probe) { $0.allowed = { Set((10..<25).map { "app\($0)" }) } }
        #expect(try Self.now("act", many).contains("app19 and 5 more"))
    }

    // MARK: Protected apps and windows

    @Test func aProtectedAppInFront() throws {
        let probe = try Self.with(Self.granted()) { $0.front = { ("Passwords", "com.apple.Passwords", 1) } }
        let text = try Self.now("act", probe)
        #expect(text.contains("Passwords, the app in front, is protected: only tutor can point at it"), "\(text)")
    }

    /// The window is read only in an app that the person allowed.
    @Test func aSheetForAPassword() throws {
        let client = AgentSession()
        var probe = try Self.granted()
        probe.front = { ("Example", "com.example.app", 7) }
        probe.hasSheet = { _ in
            Issue.record("The window of another app is read")
            return true
        }
        #expect(try !Self.now("act", probe, client).contains("password"))
        client.approvedApps = ["com.example.app"]
        probe.hasSheet = { $0 == 7 }
        #expect(try Self.now("act", probe, client).contains("the window in front, of Example, asks for a password"))
    }

    /// One page has the states of several needs.
    @Test func theWindowIsReadOnce() throws {
        let client = AgentSession(), reads = Mutex(0)
        client.approvedApps = ["com.example.app"]
        var probe = try Self.granted()
        probe.front = { ("Example", "com.example.app", 7) }
        probe.hasSheet = { _ in
            reads.withLock { $0 += 1 }
            return true
        }
        #expect(try Self.now("act", probe, client).contains("asks for a password"))
        #expect(reads.withLock { $0 } == 1)
        let state = MacState(client, probe)
        for _ in 1...3 { #expect(state.live([MacTool.appApproval]) != .available) }
        #expect(reads.withLock { $0 } == 2)
    }

    /// Each question of this app takes as long as it may, and its window has no end.
    @Test("mac-R37 text") func anAppThatDoesNotAnswer() {
        var now = ContinuousClock.now, reads = 0
        let start = now, node = AXUIElementCreateApplication(1)
        let isSecret = frontSheetAsksForSecret(1, now: { now }, read: { _, name in
            now += .milliseconds(300)
            reads += 1
            switch name {
            case kAXFocusedWindowAttribute: return node
            case kAXRoleAttribute: return "AXSheet" as CFString
            case kAXChildrenAttribute: return [node, node] as CFArray
            default: return nil
            }
        })
        #expect(!isSecret && reads == 4 && now - start <= .milliseconds(1300), "\(reads) questions")
    }

    // MARK: Conditions

    @Test func theExtension() throws {
        for (isRunning, isConnected, says) in [
            (false, false, "the call opens Google Chrome"), (true, false, "no extension of the Mac tools is connected")
        ] {
            let probe = try Self.with(Self.granted()) { probe in
                probe.isRunning = { _ in isRunning }
                probe.hasExtension = { isConnected }
            }
            #expect(try Self.now("mac-cu browser tabs", probe).contains(says))
        }
        let missing = try Self.with(Self.granted()) { $0.isInstalled = { _ in false } }
        let text = try Self.now("mac-cu browser tabs", missing)
        #expect(text.contains("devtools: not now: Google Chrome is not installed"))
    }

    @Test func theWalkthrough() throws {
        let probe = try Self.granted(), owner = AgentSession(), tutor = owner.services.tutor
        let other = AgentSession(services: owner.services)
        let none = "Now: not now: no walkthrough is open. tutor start begins one"
        #expect(try Self.now("tutor next", probe, owner) == none)
        #expect(try Self.now("tutor status", probe, owner).contains("no walkthrough is open"))
        #expect(try Self.now("tutor stop", probe, owner) == none)
        #expect(try Self.now("tutor start", probe, owner) == "Now: available")
        defer { tutor.stopAll() }
        let engine = try TutorEngine.start(title: nil, app: "A", bundleID: nil, steps: [["title": "T"]])
        tutor.install(engine, session: owner, target: nil, args: [:], pins: [:])
        #expect(try Self.now("tutor next", probe, owner) == "Now: available")
        #expect(try Self.now("tutor status", probe, other) == "Now: available")
        #expect(try Self.now("tutor next", probe, other).contains("the walkthrough belongs to another session"))
        #expect(try Self.now("tutor stop", probe, other).contains("the walkthrough belongs to another session"))
        #expect(try Self.now("tutor start", probe, owner) == "Now: available")
        let start = try Self.now("tutor start", probe, other)
        #expect(start.hasPrefix("Now: not now: another session shows a walkthrough. "), "\(start)")
        let call: [String: Any] = ["action": "start", "app": "A", "steps": [["title": "T"]]]
        #expect(throws: ToolError.self) { try tutor.tool(call, session: other) { false } }
        // stop succeeds again after the end, and next does not.
        tutor.stopAll()
        #expect(try Self.now("tutor stop", probe, owner) == "Now: available")
        #expect(try tutor.tool(["action": "stop"], session: owner) { false }["isError"] as? Bool != true)
        #expect(try Self.now("tutor next", probe, owner) == none)
        #expect(try Self.now("tutor start", probe, other) == "Now: available")
    }
}

// MARK: The way to help

extension MacStateTests {
    /// null is a word that was left out, for an old client only.
    @Test func nullInHelp() throws {
        let client = AgentSession()
        #expect(try macHelpResult(["tool": NSNull()], for: client, Self.bare())["isError"] as? Bool != true)
    }
}

extension AreaTests {
    /// A call of the same session that runs, and another session with the desktop, do not hold it up.
    @Test func helpWaitsForNobody() throws {
        let config = hostedConfiguration(Self.areaURL)
        defer { try? FileManager.default.removeItem(at: Self.areaURL) }
        let release = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0)
        let engine = try MacEngine(run: { _, _ in
            started.signal()
            _ = release.wait(timeout: .now() + 20)
            return ["result": textResult("late")]
        }, probe: MacStateTests.bare())
        let area = MacArea(configuration: config, engine: engine) { _ in }
        try area.start(publish: false)
        let ended = DispatchSemaphore(value: 0), written = DispatchSemaphore(value: 0)
        let replies = Mutex<[Int: String]>([:])
        let client = try #require(area.open(identity: nil, version: "1") { reply in
            replies.withLock { $0[reply["id"] as? Int ?? -1] = OldMacCall.json(reply) }
            written.signal()
        })
        func send(_ id: Int, _ name: String, _ arguments: [String: Any]) {
            let params: [String: Any] = ["name": name, "arguments": arguments]
            area.handle(["id": id, "method": "tools/call", "params": params], for: client)
        }
        // It asks the main thread nothing: the other suites can keep that one busy for longer than the wait here.
        send(1, "browser", ["action": "quit", "engine": "devtools"])
        try #require(started.wait(timeout: .now() + 10) == .success)
        send(2, "help", ["tool": "act"])
        try #require(written.wait(timeout: .now() + 10) == .success)
        send(3, "help", ["tol": "act"])
        try #require(written.wait(timeout: .now() + 10) == .success)
        let answers = replies.withLock { $0 }
        #expect(answers[1] == nil && answers[2]?.contains("the permission Accessibility is missing") == true)
        #expect(answers[3]?.contains("Nearest: tool") == true && answers[3]?.contains("invalid_call") == true)
        release.signal()
        try #require(written.wait(timeout: .now() + 10) == .success)
        // F5: the nearest name of the catalog reaches the agent.
        send(4, "actt", [:])
        try #require(written.wait(timeout: .now() + 10) == .success)
        #expect(replies.withLock { $0[4] }?.contains("Nearest: act") == true)
        area.stop { ended.signal() }
        #expect(ended.wait(timeout: .now() + 10) == .success)
    }
    /// The combined list of a connection has the same live states, also while a Mac call of the connection runs.
    @Test func theReaderGivesTheLiveStates() throws {
        defer { try? FileManager.default.removeItem(at: Self.areaURL) }
        let release = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0)
        let engine = try MacEngine(run: { _, call in
            call.client.approvedApps = ["notes"]
            started.signal()
            #expect(release.wait(timeout: .now() + 20) == .success, "The live states waited for the call")
            return nil
        }, probe: MacStateTests.bare())
        let mac = try HostedMac(hostedConfiguration(Self.areaURL), engine: engine)
        defer {
            let stopped = DispatchSemaphore(value: 0)
            mac.stop { stopped.signal() }
            #expect(stopped.wait(timeout: .now() + 10) == .success)
        }
        let reader = try #require(mac.open(connection(), .new, {}, { _ in }))
        let kinds = [PermissionGate.Kind.accessibility, .screenRecording]
        let asked = kinds.map(PermissionGate.shared.count)
        let act: [String: Any] = ["app": "Example", "actions": [["type": "wait"]]]
        defer { release.signal() }
        try reader.receive(JSONSerialization.data(withJSONObject: [
            "id": 1, "method": "tools/call", "params": ["name": "act", "arguments": act]
        ]))
        try #require(started.wait(timeout: .now() + 10) == .success)
        guard case .unavailable(let reason, _) = reader.live([MacTool.accessibility]) else {
            Issue.record("The permission is missing")
            return
        }
        #expect(reason == "the permission Accessibility is missing")
        guard case .partly(let text) = reader.live([MacTool.appApproval]) else {
            Issue.record("One app is allowed")
            return
        }
        #expect(text.contains("allowed are notes"))
        #expect(reader.live([.lease]) == .unknown)
        #expect(kinds.map(PermissionGate.shared.count) == asked)
    }
}

extension AreaTests {
    @Test func storedConsentBypassesAnOccupiedMacWorker() throws {
        defer { try? FileManager.default.removeItem(at: Self.areaURL) }
        let release = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0)
        let engine = try MacEngine(run: { _, call in
            call.client.approvedApps = ["com.apple.safari"]
            started.signal()
            #expect(release.wait(timeout: .now() + 5) == .success)
            return nil
        }, ask: { _, _, _ in
            Issue.record("An approved application reached the question")
        }, probe: MacStateTests.bare())
        let mac = try HostedMac(hostedConfiguration(Self.areaURL), engine: engine)
        defer {
            let stopped = DispatchSemaphore(value: 0)
            mac.stop { stopped.signal() }
            #expect(stopped.wait(timeout: .now() + 10) == .success)
        }
        let reader = try #require(mac.open(connection(), .new, {}, { _ in }))
        defer { release.signal() }
        let act: [String: Any] = ["app": "Example", "actions": [["type": "wait"]]]
        try reader.receive(JSONSerialization.data(withJSONObject: [
            "id": 1, "method": "tools/call", "params": ["name": "act", "arguments": act]
        ]))
        try #require(started.wait(timeout: .now() + 10) == .success)
        try reader.approve("Safari", "com.apple.Safari") { false }
        #expect(throws: ToolError.self) { try reader.approve("Safari", "com.apple.Safari") { true } }
        #expect(throws: ToolError.self) { try reader.approve("Safari", "com.apple.systempreferences") { false } }
    }
}
