import CoreGraphics
import Foundation
@testable import GestureAutomationServer
import GestureCore
import HubCatalog
import SimBridge
import SimulatorCoordination
import Testing
@testable import SimulatorEngine

/// The valid calls of the lists before the merge, with what reached the device and what the caller got. They were
/// written down on the server before the catalog, by this test with `GESTUREHUB_RECORD_OLD_CALLS=1`.
struct OldCall: Decodable, Sendable, CustomTestStringConvertible {
    /// The name of the call and the parameter that it is for.
    let id: String
    let list: String
    let tool: String
    /// JSON text, so that a number keeps its form.
    let arguments: String
    var family: String?
    var screens: Int?
    /// The call takes at least this many seconds: the only visible effect of a time to hold.
    var seconds: Double?
    /// An earlier call to the same tool, for a parameter that only counts on a repeated one.
    var before: String?
    /// The tool of that earlier call when it is another one.
    var beforeTool: String?
    /// The device keeps no setting that is written, as after a failed write.
    var isBroken: Bool?
    /// Writes below the state folder of the user.
    var state: Bool?
    var effects: [String]?
    var result: String?
    /// All text of the answer, also the one beside a structured result. It is not recorded.
    var answer: String?

    var testDescription: String { id }

    /// Named changes (KNOWLEDGE.md): the call is an error now, which names the way that works. sim-H2: it destroyed the
    /// keychain and did not say so.
    static let refused: Set<String> = ["app env enabled"]

    /// Named changes of a text (KNOWLEDGE.md). The effects stay, and the result is the old one after this change.
    var changedResult: String? {
        guard let result else { return nil }
        if tool == "set_orientation" || id.hasPrefix("input orientation") {
            // sim-S23: the device does not tell its orientation.
            let line = result.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            return ([line[0], "Sent, not checked: the device does not tell its orientation."] + line.dropFirst()).joined(separator: "\n")
        }
        // sim-F5: where the angle comes from.
        if id.hasPrefix("input control hinge") { return result.dropLast() + #","source":"last_command"}"# }
        // sim-F4: nothing is reserved.
        if id == "app net capture bundle_id" {
            return "Nothing is captured yet: com.example.demo must start again. Call net capture with grant:true."
        }
        // sim-F4: without a restart an app under capture goes on recording.
        if id == "app net capture enabled" {
            return "Capture of com.example.demo is off from its next start. If it runs under capture, it goes on recording until it ends. "
                + "Call net capture with enabled:false and grant:true to end it now."
        }
        return result
    }

    /// The one named change of what reaches the device, sim-R7: `defaults` prints another text for a missing key on each
    /// system, so the preferences are exported, and only an override that is there is deleted. For `mode high` an earlier
    /// `mode fast` writes it, which is part of the effects.
    var changedEffects: [String] {
        let domain = "com.apple.iphonesimulator"
        let old = effects ?? []
        return switch id {
        case "app fidelity read": old.map { $0 == "run defaults read \(domain) GraphicsQualityOverride" ? "run defaults export \(domain) -" : $0 }
        case "app fidelity mode high": (Self.all.first { $0.id == "app fidelity mode fast" }?.effects ?? []) + old
        default: old
        }
    }

    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("scripts/checks/3b-old-calls.jsonl")

    static let all: [OldCall] = {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map { line in
            do {
                return try JSONDecoder().decode(OldCall.self, from: Data(line.utf8))
            } catch {
                fatalError("\(line): \(error)")
            }
        }
    }()

    var line: String {
        var object: [String: Any] = ["id": id, "list": list, "tool": tool, "arguments": arguments]
        object["family"] = family
        object["screens"] = screens
        object["seconds"] = seconds
        object["before"] = before
        object["state"] = state
        object["effects"] = effects
        object["result"] = result
        return OldCallRun.json(object)
    }
}

/// One call on a server and a device of its own.
struct OldCallRun {
    let call: OldCall
    /// The entry and the arguments after the call has run.
    var observe: ((Entry, Arguments) -> Void)?
    private let udid = "REC-\(UUID().uuidString)"
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("old-\(UUID().uuidString)")
        .resolvingSymlinksInPath()

    init(_ call: OldCall) { self.call = call }

    static func json(_ object: Any) -> String {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        let data = try? JSONSerialization.data(withJSONObject: object, options: options)
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "not JSON"
    }

    /// The call with what it did. `seconds` stays: the caller compares it with the time that the call took.
    func recorded() throws -> (call: OldCall, elapsed: Double) {
        try prepare()
        let store = LeaseStore(directory: folder.appendingPathComponent("leases"))
        let session = OldCallSession(udid: udid, family: call.family ?? "iPhone", screens: call.screens ?? 1, folder: folder)
        session.keepsSettings = call.isBroken != true
        let identity = AgentIdentity(agentName: "old", provider: "test", sessionID: "old")
        let list = try #require(["legacy": ToolList.legacy, "simulator": .simulator, "new": .new, "gesturectl": .command][call.list])
        let isLegacy = list == .legacy
        nonisolated(unsafe) var helpers: [InputChild] = []
        nonisolated(unsafe) var opened: DeviceController?
        let open: (String) throws -> DeviceController = { _ in
            let device = DeviceController(session: session, developerDir: "", sink: session)
            device.gate.beforeStart = session.replace
            // The helper is there from the start. Otherwise the engine would build it in the cache folder of the user.
            let helper = InputChild("/bin/sh", ["hidserve"])
            helpers.append(helper)
            do { try device.dispatcher.attach(helper.task) } catch { Issue.record(error) }
            opened = device
            return device
        }
        let server = GestureMCPServer(hub: nil, owner: "old", list: list, store: store,
                                      connection: .init(pid: getpid(), identity: identity), controllerFactory: open)
        server.snapshot = { _ in Self.tree(udid) }
        server.observe = observe
        defer {
            server.closeConnection()
            for helper in helpers where helper.task.processIdentifier != 0 {
                helper.task.terminate()
                #expect(helper.end())
            }
            for file in written { try? FileManager.default.removeItem(at: file) }
            KeyboardStateCache.shared.forget(udid: udid)
            try? FileManager.default.removeItem(at: folder)
        }
        if list == .command {
            var done = call
            if let before = call.before { _ = command(before, store: store, open: open) }
            let start = DispatchTime.now().uptimeNanoseconds
            done.result = plain(command(call.arguments, store: store, open: open), token: "no token")
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
            done.effects = (session.effects + session.inputs + files).map { plain($0, token: "no token") }
            return (done, elapsed)
        }
        var acquire: [String: Any] = ["udid": udid, "boot": false, "wait_seconds": 0]
        if !isLegacy { acquire["action"] = "acquire" }
        let acquired = connectionCall(server, acquire, tool: isLegacy ? "acquire_device" : "device")
        try #require(acquired["isError"] as? Bool == false, "\(acquired["content"] ?? "Missing reply")")
        let token = try #require(store.lease(for: udid)?.token)
        func arguments(_ json: String) throws -> [String: Any] {
            let text = json.replacingOccurrences(of: "$TMP", with: folder.path)
            let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            return object.merging(["token": token]) { $1 }
        }
        if let before = call.before { _ = connectionCall(server, try arguments(before), tool: call.beforeTool ?? call.tool) }
        let sent = try arguments(call.arguments)
        let start = DispatchTime.now().uptimeNanoseconds
        let reply = connectionCall(server, sent, tool: call.tool)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        var done = call
        let effects = session.effects
        // The engine lifts forwarded keys on a queue of its own. This key goes through the same queue, so it comes last.
        try? opened?.key(0, down: false)
        done.effects = (effects + session.inputs + files).map { plain($0, token: token) }
        done.result = plain(Self.result(reply), token: token)
        let texts = (reply["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        done.answer = plain(texts.joined(separator: "\n"), token: token)
        return (done, elapsed)
    }

    /// The words of `gesturectl`, one in each line. The result is what it prints, and its status when that is not 0.
    private func command(_ text: String, store: LeaseStore, open: @escaping (String) throws -> DeviceController) -> String {
        nonisolated(unsafe) var lines: [String] = []
        let words = text.replacingOccurrences(of: "$TMP", with: folder.path).split(separator: "\n").map(String.init)
        var options = SimulatorCommandLine.Options(owner: "old")
        options.udid = udid
        options.wait = 0
        let host = SimulatorCommandLine.Host(devices: { [.init(udid: udid, name: "Old", isBooted: true)] }, open: open,
                                             store: store) { lines.append($0) }
        do {
            let line = try SimulatorCommandLine(words, options: options, host: host)
            defer { observe?(line.entry, line.arguments) }
            let status = try line.run()
            if status != 0 { lines.append("status \(status)") }
        } catch {
            lines = ["error", error.localizedDescription] + lines
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Files of the call

    private func prepare() throws {
        let manager = FileManager.default
        let app = folder.appendingPathComponent("Demo.app"), data = folder.appendingPathComponent("data/Library/Preferences")
        let other = folder.appendingPathComponent("Other.app"), pictures = folder.appendingPathComponent("other.baselines")
        for directory in [app, other, data, pictures, folder.appendingPathComponent("out")] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        func write(_ plist: [String: Any], _ url: URL) throws {
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: url)
        }
        try write(["CFBundleExecutable": "Demo", "CFBundleIdentifier": "com.example.demo", "CFBundleName": "Demo"],
                  app.appendingPathComponent("Info.plist"))
        try write(["CFBundleExecutable": "Other", "CFBundleIdentifier": "com.other", "CFBundleName": "Other"],
                  other.appendingPathComponent("Info.plist"))
        try write(["AppleKeyboards": ["en_US@sw=QWERTY;hw=Automatic", "ko_KR@sw=Korean;hw=Automatic", "emoji@sw=Emoji"]],
                  data.appendingPathComponent(".GlobalPreferences.plist"))
        try write(["HWKeyboardCapsLockRomanSwitch": true], data.appendingPathComponent("com.apple.keyboard.preferences.plist"))
        // A Mach-O header with one LC_UUID.
        var words = [UInt32](repeating: 0, count: 14)
        (words[0], words[4], words[8], words[9], words[10]) = (0xFEED_FACF, 1, 0x1B, 24, 0x0403_0201)
        try words.withUnsafeBytes { Data($0) }.write(to: app.appendingPathComponent("Demo"))
        words[10] = 0x0807_0605
        try words.withUnsafeBytes { Data($0) }.write(to: other.appendingPathComponent("Other"))
        for file in [folder.appendingPathComponent("near.png"), pictures.appendingPathComponent("near.png")] { try near().write(to: file) }
        for name in ["a.png", "b.png"] { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
        try Scenario(name: "Demo", steps: [.init(.gesture(GestureSpec(kind: .tap))), .init(.wait(0.01))])
            .save(to: folder.appendingPathComponent("demo.json"))
        try Scenario(name: "Two", steps: [.init(.shake), .init(.expectScreen(name: "home", tolerance: 0, region: nil)),
                                           .init(.captureScreenshot(name: "end"))])
            .save(to: folder.appendingPathComponent("screen.json"))
        // Its baseline picture is there and differs from the screen.
        try Scenario(name: "Other", steps: [.init(.expectScreen(name: "near", tolerance: 0, region: nil))])
            .save(to: folder.appendingPathComponent("other.json"))
        // An unknown key in the first step.
        let step = try OldCallRun.json(JSONSerialization.jsonObject(with: JSONEncoder().encode(ScenarioStep(.shake))))
        try Data(#"{"name":"Typo","steps":[\#(step.dropLast()),"pause":1}]}"#.utf8).write(to: folder.appendingPathComponent("typo.json"))
        try Data(#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#.utf8)
            .write(to: folder.appendingPathComponent("run.json"))
        let requests = [["bundleID": "com.example.demo", "method": "GET", "url": "https://example.com/a", "status": 200],
                        ["bundleID": "com.other", "method": "GET", "url": "https://example.com/b", "status": 404]]
        let lines = requests.map { Self.json($0) + "\n" }.joined()
        try manager.createDirectory(at: network, withIntermediateDirectories: true)
        try Data(lines.utf8).write(to: network.appendingPathComponent("requests.jsonl"))
    }

    /// A picture that is a little darker than the screen of `OldCallSession`.
    private func near() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 128, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 176 / 255, green: 176 / 255, blue: 176 / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 256))
        return try SurfaceImage.png(#require(context.makeImage()))
    }

    private var network: URL { URL(fileURLWithPath: "/tmp/gesturehub-net/\(udid)") }
    private var pointer: URL { URL(fileURLWithPath: "/tmp/gesturehub-pointer-\(udid).json") }
    private var written: [URL] {
        [network, pointer, VisionCameraStore.directory.appendingPathComponent("\(udid).json")]
    }

    /// The files that a call leaves behind.
    private var files: [String] {
        let known = [network.appendingPathComponent("mocks.json"), network.appendingPathComponent("captured_bundles.json"), pointer]
        let contents = known.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { "file \(url.lastPathComponent) \(Self.sorted($0))" }
        }
        let out = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("out").path)) ?? []
        return contents + out.sorted().map { "file out/\($0)" } + baselines
    }

    /// The baseline pictures that a scenario has written.
    private var baselines: [String] {
        let old = try? near(), all = (try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []
        return all.filter { $0.contains(".baselines/") && $0.hasSuffix(".png") }.sorted().filter { path in
            (try? Data(contentsOf: folder.appendingPathComponent(path))) != old
        }.map { "file \($0)" }
    }

    private static func sorted(_ text: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return text }
        return json(object)
    }

    // MARK: Results

    private static func tree(_ udid: String) -> SimulatorAXSnapshot {
        let size = CGSize(width: 500, height: 1000)
        let button = SimulatorAXElement(index: 0, role: "Button", label: "Continue",
                                        frame: CGRect(x: 10, y: 20, width: 90, height: 40), screenSize: size)
        return SimulatorAXSnapshot(udid: udid, screenSize: size, elements: [button])
    }

    private static func result(_ reply: [String: Any]) -> String {
        let content = (reply["content"] as? [[String: Any]] ?? []).map { part in
            part["text"] as? String ?? "\(part["type"] ?? "") \(part["mimeType"] ?? "")"
        }
        let error = reply["isError"] as? Bool == true ? ["error"] : []
        let data = reply["structuredContent"].map { [json($0)] } ?? []
        // The text beside a structured result is a summary of it.
        return (error + (data.isEmpty ? content : data)).joined(separator: "\n")
    }

    /// Without the names, times and sizes that differ on every run.
    private func plain(_ text: String, token: String) -> String {
        var text = text.replacingOccurrences(of: token, with: "TOKEN")
        for path in [folder.path, "/private" + folder.path, folder.path.replacingOccurrences(of: "/private", with: "")] {
            text = text.replacingOccurrences(of: path, with: "$TMP")
        }
        text = text.replacingOccurrences(of: udid, with: "UDID")
        let numbers = "elapsed_ms|elapsedMs|createdAt|ts|durationMs|memoryMB|cpuPercent|processes|axSnapshotMs|"
            + "screenshotMedianMs|screenshotMinMs|jpegStreamMedianMs|buffers"
        text = text.replacingOccurrences(of: #""(\#(numbers))":("[^"]*"|[-0-9.e]+)"#, with: "\"$1\":0", options: .regularExpression)
        // The names of keyboards are in the language of the user.
        text = text.replacingOccurrences(of: #""(label|current_label)":"[^"]*""#, with: "\"$1\":0", options: .regularExpression)
        text = text.replacingOccurrences(of: "(입력 언어|추가했습니다): .*", with: "$1: NAME", options: .regularExpression)
        // The short form of the same values ends at a fixed length, so nothing after the first time can be compared.
        text = text.replacingOccurrences(of: #"\belapsed_ms=[-0-9.e]+"#, with: "elapsed_ms=0", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\bid=[0-9a-f]{8}\b"#, with: "id=0", options: .regularExpression)
        text = text.replacingOccurrences(of: "axSnapshotMs=.*", with: "axSnapshotMs=0", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\b[0-9.]+( ?)ms\b"#, with: "0$1ms", options: .regularExpression)
        text = text.replacingOccurrences(of: "메모리 .* · CPU .* · 프로세스 [0-9]+개", with: "METRICS", options: .regularExpression)
        text = text.replacingOccurrences(of: #""id":"[0-9a-f]{8}""#, with: #""id":0"#, options: .regularExpression)
        return text.replacingOccurrences(of: #"\b\d+B\b"#, with: "nB", options: .regularExpression)
    }
}

@Suite(.watchdog) struct OldCallTests {
    static let environment = ProcessInfo.processInfo.environment
    static let records = environment["GESTUREHUB_RECORD_OLD_CALLS"] == "1"
    /// The calls that write a state file run only with a state folder of their own, which `scripts/check.sh` sets.
    static let calls = OldCall.all.filter { $0.state != true || environment["GESTUREHUB_STATE_DIR"] != nil }

    /// Commands that change nothing. The repaired calls read back what they wrote (sim-S6, S14, S18, S23).
    private static func isReadBack(_ effect: String) -> Bool {
        effect.hasPrefix("run ") && [" read ", " export ", " launchctl list", " device info displays "].contains { "\(effect) ".contains($0) }
    }

    @Test(.enabled(if: !records), arguments: calls)
    func sameAsBefore(_ old: OldCall) throws {
        let (now, elapsed) = try OldCallRun(old).recorded()
        guard !OldCall.refused.contains(old.id) else {
            #expect(now.result?.hasPrefix("error\n") == true && now.effects == [])
            return
        }
        let before = old.changedEffects
        let kept = (now.effects ?? []).filter { !Self.isReadBack($0) || before.contains($0) }
        #expect(kept == before)
        #expect(now.result == old.changedResult)
        if let seconds = old.seconds { #expect(elapsed >= seconds) }
    }

    @Test(.enabled(if: records)) func record() throws {
        try #require(Self.calls.count == OldCall.all.count, "Set GESTUREHUB_STATE_DIR")
        let lock = NSLock()
        nonisolated(unsafe) var lines = [String?](repeating: nil, count: Self.calls.count)
        DispatchQueue.concurrentPerform(iterations: Self.calls.count) { index in
            let line = (try? OldCallRun(Self.calls[index]).recorded().call.line) ?? "failed: \(Self.calls[index].id)"
            lock.withLock { lines[index] = line }
        }
        let text = lines.compactMap(\.self).joined(separator: "\n") + "\n"
        try #require(!text.contains("/Users/") && !text.contains("failed: "), "A call did not end, or names a local path")
        try Data(text.utf8).write(to: OldCall.file)
    }
}
