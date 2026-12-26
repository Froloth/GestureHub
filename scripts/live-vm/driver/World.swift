import AppKit
import ApplicationServices

/// The paths and executables of one run. The executables under test are arguments.
struct Config {
    var tool = NSHomeDirectory() + "/Library/Application Support/mac-cu/mac-cu.app/Contents/MacOS/mac-cu"
    var old = NSHomeDirectory() + "/Library/Application Support/mac-cu/mac-cu.app/Contents/MacOS/mac-cu"
    var support = NSHomeDirectory() + "/Library/Application Support/mac-cu"
    var app: String?, gesturectl: String?, devApp: String?
    var fault = ""
    /// The product may not read itself: a candidate that crashes on such a read would spoil the steps after it.
    var holdOwnReads = false
    var only = ""
    var kit = NSHomeDirectory() + "/livekit/kit"
    var run = NSHomeDirectory() + "/livekit/run"
    let fixtures = NSHomeDirectory() + "/Applications/LiveKit"
    /// Every process of the tested product runs from this bundle.
    var bundle: String { tool.components(separatedBy: ".app/").first.map { $0 + ".app/" } ?? tool }
}

enum NeedMissing: Error { case missing(String) }

/// One step: fixtures, clients, the person, and the checks that decide its result.
final class World {
    let config: Config, step: String
    var checks: [JSON] = []
    private var clients: [Client] = [], cleanups: [() -> Void] = [], sequence = 0
    private(set) var web: WebServer?

    init(_ config: Config, step: String) {
        self.config = config
        self.step = step
    }

    // MARK: Results

    func check(_ name: String, _ passed: Bool, _ evidence: String = "") {
        checks.append(["name": name, "status": passed ? "pass" : "fail", "evidence": short(evidence, 600)])
        note("\(passed ? "PASS" : "FAIL") \(step) \(name) — \(short(evidence, 200))")
    }

    func notRun(_ name: String, _ reason: String) {
        checks.append(["name": name, "status": "not run", "evidence": reason])
        note("SKIP \(step) \(name) — \(reason)")
    }

    /// Runs one part of a step. A thrown error fails that part and the next part still runs.
    func part(_ name: String, _ body: () throws -> Void) {
        // --only runs the parts whose name holds that text, for one case again.
        guard config.only.isEmpty || name.contains(config.only) else { return }
        do { try body() } catch NeedMissing.missing(let reason) { notRun(name, reason) } catch { check(name, false, "\(error)") }
    }

    func needOwnReads() throws {
        try need(!config.holdOwnReads, "held back with --hold-own-reads: a read of GestureHub itself waits for a repair")
    }

    func need(_ condition: Bool, _ reason: String) throws {
        if !condition { throw NeedMissing.missing(reason) }
    }

    func needApp() throws -> String {
        guard let app = config.app, FileManager.default.fileExists(atPath: app) else {
            throw NeedMissing.missing("needs the candidate GestureHub.app (--app)")
        }
        return app
    }

    /// The product reads itself only with its own consent, as for every other target.
    func productIdentifier() throws -> String {
        let plist = try needApp() + "/Contents/Info.plist"
        guard let id = NSDictionary(contentsOfFile: plist)?["CFBundleIdentifier"] as? String else {
            throw Failure("No bundle identifier at \(plist)")
        }
        return id
    }

    func needAccessibility() throws {
        try need(AXIsProcessTrusted(), "the driver has no Accessibility permission in the guest (run set-up)")
    }

    func defer_(_ cleanup: @escaping () -> Void) { cleanups.append(cleanup) }

    // MARK: Product under test

    @discardableResult
    func tool(_ arguments: [String], timeout: Double = 20) -> Output { run(config.tool, arguments, timeout: timeout) }

    func client(_ name: String) throws -> Client {
        let client = try Client(name, config.tool)
        clients.append(client)
        return client
    }

    func simulatorClient(_ name: String) throws -> Client {
        guard let gesturectl = config.gesturectl else { throw NeedMissing.missing("needs gesturectl (--gesturectl)") }
        let client = try Client(name, gesturectl, ["mcp", "--areas", "simulator"])
        clients.append(client)
        return client
    }

    /// Every area of gesturectl, as an agent of GestureHub has it: its `browser` clicks with the pointer.
    func hubClient(_ name: String) throws -> Client {
        guard let gesturectl = config.gesturectl else { throw NeedMissing.missing("needs gesturectl (--gesturectl)") }
        let client = try Client(name, gesturectl, ["mcp"])
        clients.append(client)
        return client
    }

    func toolProcesses(_ marker: String? = nil) -> [Proc] {
        processes().filter { $0.command.hasPrefix(config.bundle) && (marker.map($0.command.contains) ?? true) }
    }

    func daemonPID() -> pid_t? { toolProcesses("--daemon").first?.pid }

    /// The process that serves the Mac area and takes the signals: the daemon of mac-cu, or the candidate app.
    func servicePID() -> pid_t? {
        guard let app = config.app else { return daemonPID() }
        return processes().first { $0.command.hasPrefix(app + "/Contents/MacOS/GestureHub") }?.pid
    }

    func quitProduct() {
        _ = run(config.old, ["--quit-daemon"], timeout: 10)
        if config.tool != config.old { _ = run(config.tool, ["--quit-daemon"], timeout: 10) }
        // A candidate keeps running after its Mac sessions drain. SIGTERM lets the app release what it holds.
        if config.app != nil, let pid = servicePID() { kill(pid, SIGTERM) }
        waitUntil(5) { toolProcesses().isEmpty }
        for proc in toolProcesses() { kill(proc.pid, SIGKILL) }
    }

    func setMode(_ input: String) { tool(["--mode", "input=" + input, "show=off"]) }
    func mode() -> String { tool(["--mode"]).text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Writes the saved approvals. The panel tests pass an empty list.
    func allow(_ identifiers: [String]) {
        try? FileManager.default.createDirectory(atPath: config.support, withIntermediateDirectories: true)
        try? identifiers.map { $0 + "\n" }.joined().write(toFile: config.support + "/always-allow.txt", atomically: true, encoding: .utf8)
    }

    static let kitX = "dev.gesturehub.livekit.x", kitY = "dev.gesturehub.livekit.y"
    static let everyTarget = [kitX, kitY, "mac-cu.devtools", "com.google.Chrome"]

    func reset(allow identifiers: [String] = World.everyTarget) {
        quitProduct()
        stopFixtures()
        try? FileManager.default.removeItem(atPath: config.run)
        try? FileManager.default.createDirectory(atPath: config.run, withIntermediateDirectories: true)
        allow(identifiers)
        setMode("auto")
    }

    func finish() {
        note(Client.answers.line)
        for client in clients { client.close() }
        cleanups.reversed().forEach { $0() }
        web?.stop()
        run("/usr/bin/pkill", ["-x", "Google Chrome"])
        setMode("auto")
        allow([])
        quitProduct()
        stopFixtures()
    }

    // MARK: Fixtures

    func stopFixtures() {
        for proc in processes() where proc.command.hasPrefix(config.fixtures) { kill(proc.pid, SIGKILL) }
        waitUntil(3) { !processes().contains { $0.command.hasPrefix(config.fixtures) } }
    }

    func start(_ name: String) throws {
        var arguments = ["-g", "-n", config.fixtures + "/" + name + ".app", "--args", "--root", config.run]
        if !config.fault.isEmpty { arguments += ["--fault", config.fault] }
        run("/usr/bin/open", arguments)
        guard waitUntil(10, { events(name).contains { $0["event"] as? String == "ready" } }) else {
            throw Failure("Fixture \(name) did not start")
        }
        pause(0.5)
    }

    func events(_ name: String, since: Int = 0) -> [JSON] {
        let text = (try? String(contentsOfFile: config.run + "/" + name + ".jsonl", encoding: .utf8)) ?? ""
        return text.split(separator: "\n").dropFirst(since).compactMap { decode(String($0)) }
    }

    func mark(_ name: String) -> Int { events(name).count }

    func count(_ name: String, _ event: String, since: Int = 0, where filter: (JSON) -> Bool = { _ in true }) -> Int {
        events(name, since: since).filter { $0["event"] as? String == event && filter($0) }.count
    }

    func command(_ name: String, _ text: String) throws {
        let folder = config.run + "/cmd-" + name
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let before = mark(name)
        sequence += 1
        try text.write(toFile: folder + "/.next", atomically: false, encoding: .utf8)
        try FileManager.default.moveItem(atPath: folder + "/.next", toPath: folder + "/\(sequence)")
        guard waitUntil(8, { count(name, "command", since: before) { $0["command"] as? String == text } > 0 }) else {
            throw Failure("Fixture \(name) did not run \(text)")
        }
        pause(0.3)
    }

    func typed(_ name: String, since: Int = 0) -> String {
        events(name, since: since).filter { $0["event"] as? String == "keyDown" }.compactMap { $0["chars"] as? String }.joined()
    }

    /// Keys and buttons that went down and did not come up, from the fixture log.
    func held(_ name: String, since: Int = 0) -> [String] {
        var down: [String: Int] = [:]
        for event in events(name, since: since) {
            switch event["event"] as? String {
            case "keyDown" where event["repeat"] as? Bool != true: down["key \(event["code"] ?? "?")", default: 0] += 1
            case "keyUp": down["key \(event["code"] ?? "?")", default: 0] -= 1
            case "mouseDown": down["button \(event["button"] ?? "?")", default: 0] += 1
            case "mouseUp": down["button \(event["button"] ?? "?")", default: 0] -= 1
            default: break
            }
        }
        return down.filter { $0.value > 0 }.map(\.key).sorted()
    }

    /// What the window server still holds, independent of any app's log.
    func systemHeld() -> [String] {
        var held = (0..<128).filter { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }.map { "key \($0)" }
        if NSEvent.pressedMouseButtons != 0 { held.append("buttons \(NSEvent.pressedMouseButtons)") }
        return held
    }

    /// Releases what an earlier step left held, so that each step judges only its own input.
    func releaseLeftovers() {
        let before = systemHeld()
        guard !before.isEmpty else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        for code in 0..<128 where CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code)) {
            CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false)?.post(tap: .cghidEventTap)
        }
        pause(0.3)
        note("released keys that an earlier step left held: \(before), still held: \(systemHeld())")
    }

    func checkReleased(_ name: String, _ app: String, since: Int = 0) {
        pause(0.5)
        let log = held(app, since: since), system = systemHeld()
        check(name, log.isEmpty && system.isEmpty, "held in \(app) log: \(log), in the system: \(system)")
    }

    // MARK: Front app

    func front() -> String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "?" }

    func openEditor() throws {
        let file = config.run + "/editor.txt"
        try "editor\n".write(toFile: file, atomically: true, encoding: .utf8)
        run("/usr/bin/open", ["-a", "TextEdit", file])
        defer_ { run("/usr/bin/pkill", ["-x", "TextEdit"]) }
        guard waitUntil(10, { front() == "TextEdit" }) else { throw Failure("TextEdit did not come to the front, front is \(front())") }
        pause(0.5)
    }

    /// A GestureHub window without Xcode asks macOS to install its command line tools; that dialog is not part of a check.
    /// Banners of the guest cover the upper right corner, where the tutor window goes over a full-screen app.
    func dismissNotices() { run("/usr/bin/killall", ["NotificationCenter"]) }

    func dismissToolsPrompt() { run("/usr/bin/pkill", ["-f", "Install Command Line Developer Tools"]) }

    func enterFullScreen(_ name: String) throws {
        try activate(name)
        try command(name, "fullscreen")
        dismissNotices()
        guard waitUntil(8, { count(name, "window") { $0["fullScreen"] as? Bool == true } > 0 }) else {
            throw Failure("\(name) did not enter full screen")
        }
        pause(1.5)
    }

    func fixtureWindowsOnScreen(_ name: String) -> Int {
        windowsOnScreen(of: processes().first { $0.command.hasPrefix(config.fixtures + "/" + name + ".app") }?.pid ?? 0)
    }

    func activate(_ name: String) throws {
        // `open` activates a running app. An app cannot take the front from another app by itself.
        run("/usr/bin/open", [config.fixtures + "/" + name + ".app"])
        guard waitUntil(5, { front() == name }) else { throw Failure("\(name) did not come to the front, front is \(front())") }
    }

    // MARK: The person

    /// Asks the host to act on the virtual machine as a person would, with hardware events.
    func person(_ action: String, _ body: JSON = [:]) throws {
        sequence += 1
        let id = "\(step)-\(getpid())-\(sequence)"
        var request = body
        request["do"] = action
        request["id"] = id
        request["screenWidth"] = Int(NSScreen.screens.first?.frame.width ?? 1440)
        emit("person", request)
        let ack = NSHomeDirectory() + "/livekit/ack/" + id
        let end = Date().addingTimeInterval(40)
        while !FileManager.default.fileExists(atPath: ack), Date() < end {
            if let serve { serve() } else { pause(0.05) }
        }
        guard FileManager.default.fileExists(atPath: ack) else { throw Failure("The host did not \(action)") }
        let answer = (try? String(contentsOfFile: ack, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        try? FileManager.default.removeItem(atPath: ack)
        if answer != "ok" { throw Failure("The host could not \(action): \(answer)") }
        pause(0.5)
    }

    /// Runs in place of the sleep while the host acts, for a check that reads events of its own.
    var serve: (() -> Void)?

    /// The clients of the parts so far end, with what they hold, such as the desktop focus of a chain.
    func closeClients() {
        clients.forEach { $0.close() }
        clients = []
    }

    func key(_ keys: String) throws { try person("key", ["keys": keys]) }
    func type(_ text: String) throws { try person("type", ["text": text]) }
    func click(_ point: CGPoint) throws {
        try clearPrompt()
        try person("click", ["x": Int(point.x), "y": Int(point.y)])
    }

    // MARK: Web

    func startWeb() throws -> WebServer {
        let server = try WebServer(folder: config.kit + "/web")
        web = server
        return server
    }
}
