import ABFixtureServer
import Foundation
import Testing

/// Real client, area and daemon, with a pipe stand-in and a loopback DevTools endpoint.
/// These are successful effects only. The parser, usage and failure probes live in 6b.
@Test("browser-hidden-capabilities same") func browserOldCLI() async throws {
    let peer = try await FakeDevToolsServer.start()
    let cli = CLI(browser: .fake)
    defer { cli.cleanUp() }
    do {
        try recordSession(cli, peer: peer)
    } catch {
        await peer.stop()
        throw error
    }
    await peer.stop()
}

private func recordSession(_ cli: CLI, peer: FakeDevToolsServer) throws {
    let endpoint = "http://127.0.0.1:\(peer.port)"
    let commands = [
        "session open --profile work --session work --no-eval --allow-domain localhost --deny-domain example.org",
        "session resume work --headless", "session list", "daemon status",
        "browser --backend chromium --session work capabilities",
        "browser --backend webkit --session work capabilities --presentation visible",
        "--backend chromium --session work control take --owner terminal",
        "browser --backend chromium --session work control release --owner terminal --force",
        "browser --backend chromium --session work control status",
        "--backend chromium --batch", "browser --batch",
        "browser --backend chromium --batch",
        "browser --backend chromium --session work control take --wait 9 --owner terminal",
        "browser --backend chromium --session work control release --wait 9 --owner terminal",
        "session close --session work --json", "connect ENDPOINT --session linked",
        "session list", "session close --session linked", "session list --session work --json",
        "daemon stop --session work --json", "daemon status --session work --json"
    ]
    var lines: [String] = []
    for command in commands {
        let words = command.replacingOccurrences(of: "ENDPOINT", with: endpoint).split(separator: " ").map(String.init)
        let start = peer.methods.count
        let stdin: String? = switch command {
        case "--backend chromium --batch": #"{"action":"control","session":"work","op":"status"}"#
        case "browser --backend chromium --batch":
            """
            {"action":"control","session":"work","op":"take","owner":"terminal","wait":9,"headed":false}
            {"action":"control","session":"work","op":"release","owner":"terminal","force":true,"wait":9}
            """
        case "browser --batch": #"{"backend":"webkit","action":"capabilities","presentation":"visible"}"#
        default: nil
        }
        let output = try cli.run(words, standardInput: stdin.map { Data(($0 + "\n").utf8) })
        try #require(output.status == 0, "\(command) \(output.stderr)")
        let result = output.stdout.replacingOccurrences(of: endpoint, with: "ENDPOINT")
            .replacingOccurrences(of: #"pid [0-9]+"#, with: "pid PID", options: .regularExpression)
            .replacingOccurrences(of: #"build [0-9][^\s]+"#, with: "build VERSION", options: .regularExpression)
        if command.contains("--batch") { try #require(!result.contains("\"error\""), "\(result)") }
        var row = ["command": command, "result": result, "cdp": peer.methods.dropFirst(start).joined(separator: " ")]
        row["stdin"] = stdin
        let data = try JSONEncoder.sorted.encode(row)
        lines.append(try #require(String(data: data, encoding: .utf8)))
    }
    let text = lines.joined(separator: "\n") + "\n"
    if let dir = ProcessInfo.processInfo.environment["RECORD_5B"] {
        try text.write(toFile: dir + "/5b-old-cli.jsonl", atomically: true, encoding: .utf8)
    } else {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../scripts/checks/5b-old-cli.jsonl")
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

/// The image has no other place than the JSON result, so the flag alone is refused before anything is asked for.
@Test("browser-false-screenshot-inline error") func inlineNeedsJSON() throws {
    let cli = CLI(browser: .fake)
    defer { cli.cleanUp() }
    let refused = try cli.run("screenshot", "--inline")
    #expect(refused.status == 2 && refused.stderr.contains("--inline needs --json"), "\(refused)")
    #expect(try !cli.run("screenshot", "--inline", "--json").stdout.contains("--inline needs"))
}

@Test func irrelevantBrowserOptionsDoNotDisappear() throws {
    let cli = CLI(browser: .fake)
    defer { cli.cleanUp() }
    for key in ["--out", "--sesion", "--tab"] {
        let response = try cli.run("browser", "--backend", "chromium", "capabilities", key, "irrelevant")
        #expect(response.status == 64, "\(key) \(response.stderr)")
        #expect(response.stderr.contains(String(key.dropFirst(2))))
    }
}
