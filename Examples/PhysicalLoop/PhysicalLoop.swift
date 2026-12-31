// Reads the text of an app on a real device, taps a text when it is there, and repeats. No model, no package.
//
//     swiftc -parse-as-library PhysicalLoop.swift -o physical-loop
//     ./physical-loop DEVICE_UUID BUNDLE_ID TEXT ROUNDS SECONDS [/path/to/gesturectl --owner my-loop mcp]
//
// SECONDS is the longest wait for one answer, and for the runner to be ready. 240 is enough for every device.
// It only uses a device that a person approved before, and a runner that is already alive. It never approves a device and
// never makes the device ask. It taps a text only when exactly one text on the screen is equal to TEXT, except for case.
// The contract is docs/INTEGRATION.md.
import Foundation

struct Refused: Error { let code: String, message: String }

/// One connection. The device selection ends with it. `close` always ends the child process.
final class GestureHub {
    let seconds: Double
    private let process = Process(), input = Pipe(), output = Pipe()
    private var buffer = Data(), number = 0

    init(_ command: [String], seconds: Double) throws {
        self.seconds = seconds
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.standardInput = input
        process.standardOutput = output
        try process.run()
    }

    func hello() throws {
        let hello = try request("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](),
                                               "clientInfo": ["name": "PhysicalLoop", "version": "1"]])
        let experimental = (hello["capabilities"] as? [String: Any])?["experimental"] as? [String: Any]
        guard (experimental?["gesturehub"] as? [String: Any])?["contract"] as? Int == 1 else {
            throw Refused(code: "contract", message: "This program knows contract 1.")
        }
        try send(["method": "notifications/initialized"])
    }

    private func send(_ message: [String: Any]) throws {
        var line = try JSONSerialization.data(withJSONObject: message.merging(["jsonrpc": "2.0"]) { $1 })
        line.append(0x0A)
        do { try input.fileHandleForWriting.write(contentsOf: line) } catch { throw closed }
    }

    private var closed: Refused {
        Refused(code: "closed", message: "GestureHub closed the connection. If gesturectl is not on your PATH, give its path. "
            + "docs/INTEGRATION.md says how to find it.")
    }

    private func readLine(until deadline: Date) throws -> Data {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                defer { buffer = Data(buffer[(end + 1)...]) }
                return Data(buffer[..<end])
            }
            var ready = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&ready, 1, Int32(max(0, deadline.timeIntervalSinceNow) * 1000)) > 0 else {
                throw Refused(code: "no_answer", message: "No answer in \(seconds) seconds. If this was an input, it may have gone out.")
            }
            let more = output.fileHandleForReading.availableData
            if more.isEmpty { throw closed }
            buffer.append(more)
        }
    }

    private func request(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        number += 1
        let deadline = Date(timeIntervalSinceNow: seconds)
        try send(["id": number, "method": method, "params": params])
        while true {
            let line = try readLine(until: deadline)
            guard let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any], reply["id"] as? Int == number else { continue }
            if let result = reply["result"] as? [String: Any] { return result }
            throw Refused(code: "protocol", message: "\(reply["error"] ?? "")")
        }
    }

    @discardableResult
    func call(_ tool: String, _ action: String, _ arguments: [String: Any] = [:]) throws -> [String: Any] {
        let result = try request("tools/call", ["name": tool, "arguments": arguments.merging(["action": action]) { $1 }])
        let fields = result["structuredContent"] as? [String: Any] ?? [:]
        guard result["isError"] as? Bool != true else {
            let error = fields["error"] as? [String: Any]
            throw Refused(code: error?["code"] as? String ?? "failed", message: error?["message"] as? String ?? "")
        }
        return fields
    }

    /// The end of its input asks gesturectl to finish. A process that does not is stopped.
    func close() {
        try? input.fileHandleForWriting.close()
        for signal in [SIGTERM, SIGKILL] {
            let deadline = Date(timeIntervalSinceNow: min(10, seconds))
            while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            guard process.isRunning else { return }
            kill(process.processIdentifier, signal)
        }
        process.waitUntilExit()
    }
}

func waitUntilReady(_ hub: GestureHub) throws {
    let deadline = Date(timeIntervalSinceNow: hub.seconds)
    while try hub.call("physical", "xctest_status")["state"] as? String != "ready" {
        guard Date() < deadline else { throw Refused(code: "not_ready", message: "The runner was not ready in \(hub.seconds) seconds.") }
        Thread.sleep(forTimeInterval: 0.5)
    }
}

/// The one word that is equal to the text. "Discontinue" is not "Continue", and of two equal ones nobody knows which.
func find(_ words: [[String: Any]], _ text: String) throws -> [String: Any]? {
    func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces).lowercased() }
    let same = words.filter { ($0["text"] as? String).map(plain) == plain(text) }
    guard same.count < 2 else {
        throw Refused(code: "ambiguous", message: "\(same.count) texts on the screen are \"\(text)\". Nothing was tapped.")
    }
    return same.first
}

func run(_ hub: GestureHub, device: String, bundle: String, text: String, rounds: Int) throws {
    guard try hub.call("physical", "list")["approvals_shared"] as? Bool == true else {
        throw Refused(code: "no_app", message: "GestureHub.app does not run, so this connection does not know its approvals and runners. "
            + "Open the app first.")
    }
    // Never without `approved_only`: that would approve the device again after a person revoked it.
    try hub.call("physical", "allow", ["device": device, "approved_only": true])
    let started = try hub.call("physical", "xctest_start", ["bundle_id": bundle, "reuse_only": true])
    print("reused", started["reused"] as? Bool ?? false)
    try waitUntilReady(hub)
    for _ in 0..<rounds {
        let words = try hub.call("physical", "xctest_ocr")["items"] as? [[String: Any]] ?? []
        guard let hit = try find(words, text), let x = hit["center_x"], let y = hit["center_y"] else {
            print("not there")
            Thread.sleep(forTimeInterval: 1)
            continue
        }
        try hub.call("physical", "xctest_tap", ["x": x, "y": y])
        print("tapped", hit["text"] ?? "")
    }
    // The runner stays alive for the next agent or program. After an error the end of the connection releases the device.
    try hub.call("physical", "release")
}

@main enum PhysicalLoop {
    static func main() {
        // Writing to a child that has ended must be an error and not the end of this program.
        signal(SIGPIPE, SIG_IGN)
        let words = Array(CommandLine.arguments.dropFirst())
        guard words.count >= 5, let rounds = Int(words[3]), let seconds = Double(words[4]) else {
            print("usage: physical-loop DEVICE_UUID BUNDLE_ID TEXT ROUNDS SECONDS [server command]")
            exit(64)
        }
        exit(loop(words, rounds, seconds))
    }

    /// `exit` runs no `defer`, so the child is closed before it.
    private static func loop(_ words: [String], _ rounds: Int, _ seconds: Double) -> Int32 {
        do {
            let hub = try GestureHub(words.count > 5 ? Array(words[5...]) : ["gesturectl", "--owner", "physical-loop", "mcp"], seconds: seconds)
            defer { hub.close() }
            try hub.hello()
            try run(hub, device: words[0], bundle: words[1], text: words[2], rounds: rounds)
            return 0
        } catch let error as Refused {
            // Never repeat an input after `unconfirmed` or `no_answer`.
            print("refused", error.code + ":", error.message)
            return 2
        } catch {
            print("failed", error.localizedDescription)
            return 1
        }
    }
}
