// Reads the text of an app on a real device, taps a text when it is there, and repeats. No model, no package.
//
//     swiftc -parse-as-library PhysicalLoop.swift -o physical-loop
//     ./physical-loop DEVICE_UUID BUNDLE_ID TEXT ROUNDS SECONDS [/path/to/gesturectl --owner my-loop mcp]
//
// SECONDS is the longest wait for one answer, and for the runner to be ready: more than 0 and at most 86400. 240 is enough
// for every device.
// It only uses a device that a person approved before, and a runner that is already alive. It never approves a device and
// never makes the device ask. It taps a text only when exactly one text on the screen is equal to TEXT, except for case and
// for the way that accents and Hangul are stored.
// The contract is docs/INTEGRATION.md.
import Foundation

struct Refused: Error { let code: String, message: String }

/// One connection. The device selection ends with it. `close` always ends the child process.
final class GestureHub {
    /// No answer that this program asks for comes near 4 MiB.
    private static let longestLine = 4 << 20
    let seconds: Double
    private let process = Process(), input = Pipe(), output = Pipe()
    private var buffer = Data(), searched = 0, number = 0

    init(_ command: [String], seconds: Double) throws {
        self.seconds = seconds
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.standardInput = input
        process.standardOutput = output
        // A server that stops reading must not hold a write.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFL, O_NONBLOCK)
        try process.run()
    }

    func hello() throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        let hello = try request("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](),
                                               "clientInfo": ["name": "PhysicalLoop", "version": "1"]], until: deadline)
        let experimental = (hello["capabilities"] as? [String: Any])?["experimental"] as? [String: Any]
        guard (experimental?["gesturehub"] as? [String: Any])?["contract"] as? Int == 1 else {
            throw Refused(code: "contract", message: "This program knows contract 1.")
        }
        try send(["method": "notifications/initialized"], until: deadline)
    }

    /// Waits until the pipe can be read or written.
    private func isReady(_ pipe: FileHandle, _ events: Int32, until deadline: ContinuousClock.Instant) throws -> Bool {
        var ready = pollfd(fd: pipe.fileDescriptor, events: Int16(events), revents: 0)
        return poll(&ready, 1, Int32(try left(deadline).rounded(.up))) > 0
    }

    /// The milliseconds that are left. Asked before every write and read and before an answer counts.
    @discardableResult
    private func left(_ deadline: ContinuousClock.Instant) throws -> Double {
        let milliseconds = (deadline - .now) / .milliseconds(1)
        guard milliseconds > 0 else {
            throw Refused(code: "no_answer", message: "No answer in \(seconds) seconds. If this was an input, it may have gone out.")
        }
        return milliseconds
    }

    private func send(_ message: [String: Any], until deadline: ContinuousClock.Instant) throws {
        var line = try JSONSerialization.data(withJSONObject: message.merging(["jsonrpc": "2.0"]) { $1 })
        line.append(0x0A)
        let pipe = input.fileHandleForWriting
        while !line.isEmpty {
            guard try isReady(pipe, POLLOUT, until: deadline) else { continue }
            let count = line.withUnsafeBytes { write(pipe.fileDescriptor, $0.baseAddress, $0.count) }
            if count > 0 { line = Data(line.dropFirst(count)); continue }
            guard errno == EAGAIN || errno == EINTR else { throw closed }
            Thread.sleep(forTimeInterval: 0.01)  // There is room, but not for this piece.
        }
    }

    private var closed: Refused {
        Refused(code: "closed", message: "GestureHub closed the connection. If gesturectl is not on your PATH, give its path. "
            + "docs/INTEGRATION.md says how to find it.")
    }

    private func readLine(until deadline: ContinuousClock.Instant) throws -> Data {
        while true {
            try left(deadline)
            let end = buffer[searched...].firstIndex(of: 0x0A)
            searched = end ?? buffer.count
            guard searched <= Self.longestLine else {
                throw Refused(code: "too_long", message: "GestureHub sent a line of more than 4 MiB. If this was an input, it may have gone out.")
            }
            if let end {
                defer { (buffer, searched) = (Data(buffer[(end + 1)...]), 0) }
                return Data(buffer[..<end])
            }
            guard try isReady(output.fileHandleForReading, POLLIN, until: deadline) else { continue }
            let more = output.fileHandleForReading.availableData
            if more.isEmpty { throw closed }
            buffer.append(more)
        }
    }

    private func request(_ method: String, _ params: [String: Any], until limit: ContinuousClock.Instant? = nil) throws -> [String: Any] {
        number += 1
        let deadline = limit ?? .now + .seconds(seconds)
        try send(["id": number, "method": method, "params": params], until: deadline)
        while true {
            let line = try readLine(until: deadline)
            let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any]
            try left(deadline)  // Decoding takes time too.
            guard let reply, reply["id"] as? Int == number else { continue }
            if let result = reply["result"] as? [String: Any] { return result }
            throw Refused(code: "protocol", message: "\(reply["error"] ?? "")")
        }
    }

    @discardableResult
    func call(_ tool: String, _ action: String, _ arguments: [String: Any] = [:],
              until limit: ContinuousClock.Instant? = nil) throws -> [String: Any] {
        let result = try request("tools/call", ["name": tool, "arguments": arguments.merging(["action": action]) { $1 }], until: limit)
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
            let deadline = ContinuousClock.now + .seconds(min(10, seconds))
            while process.isRunning, .now < deadline { Thread.sleep(forTimeInterval: 0.02) }
            guard process.isRunning else { return }
            kill(process.processIdentifier, signal)
        }
        process.waitUntilExit()
    }
}

func waitUntilReady(_ hub: GestureHub) throws {
    let deadline = ContinuousClock.now + .seconds(hub.seconds)  // One for all answers together.
    do {
        while try hub.call("physical", "xctest_status", until: deadline)["state"] as? String != "ready" {
            Thread.sleep(forTimeInterval: min(0.5, max(0, (deadline - .now) / .seconds(1))))
        }
    } catch let error as Refused where error.code == "no_answer" {
        throw Refused(code: "not_ready", message: "The runner was not ready in \(hub.seconds) seconds.")
    }
}

/// The one word that is equal to the text. "Discontinue" is not "Continue", and of two equal ones nobody knows which.
func find(_ words: [[String: Any]], _ text: String) throws -> [String: Any]? {
    // Lower case, then NFC. Folding the case would also make "Maße" and "Masse" equal.
    func plain(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().precomposedStringWithCanonicalMapping
    }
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
    // Never without `approved_only`: that would approve a device that no person chose.
    // The program decides how long its work takes. After an hour this loop ends with `work_time_ended`.
    try hub.call("physical", "allow", ["device": device, "approved_only": true, "ttl_seconds": 3600,
                                       "purpose": "Tap \"\(text)\" in \(bundle)"])
    let started = try hub.call("physical", "xctest_start", ["bundle_id": bundle, "reuse_only": true])
    print("reused", started["reused"] as? Bool ?? false)
    try waitUntilReady(hub)
    // A runner that was still starting has not brought the app forward, and `xctest_ocr` needs the app in front.
    try hub.call("physical", "xctest_activate")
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
        // The comparison also refuses nan.
        guard words.count >= 5, let rounds = Int(words[3]), rounds > 0, let seconds = Double(words[4]), seconds > 0, seconds <= 86_400 else {
            print("usage: physical-loop DEVICE_UUID BUNDLE_ID TEXT ROUNDS SECONDS [server command]")
            print("ROUNDS is 1 or more. SECONDS is more than 0 and at most 86400.")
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
            // `not_approved`: a person must choose the device in an agent. `approval_revoked`: a person took it back, so ask that
            // person and nobody else. Never repeat an input after `unconfirmed` or `no_answer`.
            print("refused", error.code + ":", error.message)
            return 2
        } catch {
            print("failed", error.localizedDescription)
            return 1
        }
    }
}
