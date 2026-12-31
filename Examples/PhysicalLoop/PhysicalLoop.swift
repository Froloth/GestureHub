// Reads the text of an app on a real device, taps a text when it is there, and repeats. No model, no package.
//
//     swiftc -parse-as-library PhysicalLoop.swift -o physical-loop
//     ./physical-loop DEVICE_UUID BUNDLE_ID TEXT ROUNDS [/path/to/gesturectl --owner my-loop mcp]
//
// It only uses a device that a person approved before, and a runner that is already alive. It never makes the device ask.
// The contract is docs/INTEGRATION.md.
import Foundation

struct Refused: Error { let code: String, message: String }

/// One connection. The device selection ends with it.
final class GestureHub {
    private let process = Process(), input = Pipe(), output = Pipe()
    private var buffer = Data(), number = 0

    init(_ command: [String]) throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.standardInput = input
        process.standardOutput = output
        try process.run()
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
        try input.fileHandleForWriting.write(contentsOf: line)
    }

    private func readLine() -> Data? {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                defer { buffer = Data(buffer[(end + 1)...]) }
                return Data(buffer[..<end])
            }
            let more = output.fileHandleForReading.availableData
            if more.isEmpty { return nil }
            buffer.append(more)
        }
    }

    private func request(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        number += 1
        try send(["id": number, "method": method, "params": params])
        while let line = readLine() {
            guard let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any], reply["id"] as? Int == number else { continue }
            if let result = reply["result"] as? [String: Any] { return result }
            throw Refused(code: "protocol", message: "\(reply["error"] ?? "")")
        }
        throw Refused(code: "closed", message: "No answer. If gesturectl is not on your PATH, give its path. docs/INTEGRATION.md says how to find it.")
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

    func close() {
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
    }
}

func run(_ hub: GestureHub, device: String, bundle: String, text: String, rounds: Int) throws {
    let devices = try hub.call("physical", "list")["devices"] as? [[String: Any]] ?? []
    guard devices.first(where: { $0["identifier"] as? String == device.uppercased() })?["approved"] as? Bool == true else {
        throw Refused(code: "not_approved", message: "A person must choose this device once, in an agent, before a program uses it.")
    }
    try hub.call("physical", "allow", ["device": device])
    // The runner stays alive for the next agent or program.
    defer { _ = try? hub.call("physical", "release") }
    let started = try hub.call("physical", "xctest_start", ["bundle_id": bundle, "reuse_only": true])
    print("reused", started["reused"] as? Bool ?? false)
    while try hub.call("physical", "xctest_status")["state"] as? String != "ready" { Thread.sleep(forTimeInterval: 0.5) }
    for _ in 0..<rounds {
        let words = try hub.call("physical", "xctest_ocr")["items"] as? [[String: Any]] ?? []
        guard let hit = words.first(where: { ($0["text"] as? String)?.localizedCaseInsensitiveContains(text) == true }),
              let x = hit["center_x"], let y = hit["center_y"] else {
            print("not there")
            Thread.sleep(forTimeInterval: 1)
            continue
        }
        try hub.call("physical", "xctest_tap", ["x": x, "y": y])
        print("tapped", hit["text"] ?? "")
    }
}

@main enum PhysicalLoop {
    static func main() {
        let words = Array(CommandLine.arguments.dropFirst())
        guard words.count >= 4, let rounds = Int(words[3]) else {
            print("usage: physical-loop DEVICE_UUID BUNDLE_ID TEXT ROUNDS [server command]")
            exit(64)
        }
        do {
            let hub = try GestureHub(words.count > 4 ? Array(words[4...]) : ["gesturectl", "--owner", "physical-loop", "mcp"])
            defer { hub.close() }
            try run(hub, device: words[0], bundle: words[1], text: words[2], rounds: rounds)
        } catch let error as Refused {
            print("refused", error.code + ":", error.message)
            exit(2)
        } catch {
            print("failed", error.localizedDescription)
            exit(1)
        }
    }
}
