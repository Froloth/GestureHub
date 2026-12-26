import Foundation

// browserctl: the BrowserHub `browser` tool and the automated Chrome commands from the command line.

private let usage = """
usage: browserctl browser [--engine E | --backend B] <action> [arguments] [options]   one action of the browser tool
       browserctl [--engine E | --backend B] [--browser B] --batch   one JSON object of its arguments per stdin line
       browserctl <command> [arguments] [options]   one automation command in a Chromium session
       browserctl mcp | status | daemon | portal … | remote …
       browserctl help   the commands, engines, exit codes and environment
       browserctl browser <action> --help   the page of one action; <command> --help does the same for a command
"""

private func fail(_ message: String, _ status: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8)); exit(status)
}

/// Command-line words to tool arguments: positionals by action, `--name value` options, `--read` as a flag.
private func toolArguments(_ words: [String]) -> [String: Any] {
    var args: [String: Any] = [:], rest: [String] = [], i = 0
    let integers: Set = ["element", "limit", "text_limit"], flags = commandLineFlags
    while i < words.count {
        let w = words[i]
        if w.hasPrefix("--") {
            let name = String(w.dropFirst(2)).replacingOccurrences(of: "-", with: "_")
            if flags.contains(name) { args[name] = true; i += 1; continue }
            guard i + 1 < words.count else { fail("\(w) needs a value.\n\n\(usage)", 64) }
            let value = words[i + 1]
            if integers.contains(name) { guard let n = Int(value) else { fail("\(w) needs a number.", 64) }; args[name] = n }
            else if name == "seconds" || name == "wait" { guard let n = Double(value), n.isFinite else { fail("\(w) needs a number.", 64) }; args[name] = n }
            else { args[name] = value }
            i += 2; continue
        }
        rest.append(w); i += 1
    }
    guard let action = rest.first else { fail(usage, 64) }
    args["action"] = action
    let positional: [String: [String]] = [
        "open": ["url"], "navigate": ["url"], "select_tab": ["tab"], "select": ["tab"], "close_tab": ["tab"],
        "click": ["element"], "fill": ["element", "text"], "key": ["key"], "js": ["code"], "response_body": ["request_id"],
        "control": ["op"],
    ]
    let names = positional[action] ?? []
    let values = Array(rest.dropFirst())
    guard values.count <= names.count else { fail("Too many arguments for \(action).\n\n\(usage)", 64) }
    for (name, value) in zip(names, values) {
        if integers.contains(name) { guard let n = Int(value) else { fail("\(name) needs a number.", 64) }; args[name] = n }
        else { args[name] = value }
    }
    return args
}

/// Both executable names enter here before any generic option or help scan. `help` gives the overview for no words.
@MainActor
public func browserMain(
    _ arguments: [String],
    retiredError: () -> String?,
    help: ([String]) -> String,
    native: () -> Never,
    remote: ([String]) async -> Int32,
    portal: ([String]) -> Int32,
    daemon: () -> Never,
    status: () -> [String: Any]?,
    mcp: () -> Never,
    automated: ([String]) async -> Never,
    call: ([String: Any]) -> [String: Any]
) async -> Never {
    let route = CommandLineRoute.resolve(arguments)
    if case let .page(words) = route {
        print(help(words))
        exit(0)
    }
    if NativeMessaging.isHostLaunch(["browserctl"] + arguments) { native() }
    if arguments.first == "remote" { exit(await remote(Array(arguments.dropFirst()))) }
    if arguments.first == "portal" { exit(portal(Array(arguments.dropFirst()))) }
    switch route {
    case .browser, .mcp, .status:
        // The automated Chrome commands and the daemon refuse these themselves.
        if let message = retiredError() { fail(message, 64) }
    default: break
    }
    switch route {
    case .help, .page:
        print(usage + "\n\n" + help([]))
        exit(arguments.isEmpty || arguments == ["browser"] ? 64 : 0)
    case .daemon:
        daemon()
    case .status:
        let reply = status()
        let data = reply.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.prettyPrinted, .sortedKeys]) }
        print(data.map { String(decoding: $0, as: UTF8.self) } ?? "No BrowserHub daemon runs.")
        exit(0)
    case .mcp:
        mcp()
    case let .usage(message, status):
        fail("error: " + message, status)
    case let .automatedChrome(arguments):
        await automated(arguments)
    case let .browser(arguments):
        numbered(arguments, call: call)
    }
}

private func numbered(_ arguments: [String], call: ([String: Any]) -> [String: Any]) -> Never {
    var words = arguments
    var engine = "apple_events"
    var explicitEngine = false
    if let at = words.firstIndex(of: "--engine") {
        guard at + 1 < words.count else { fail(usage, 64) }
        engine = words[at + 1]; words.removeSubrange(at...at + 1); explicitEngine = true
    }
    var backend: String?
    if let at = words.firstIndex(of: "--backend") {
        guard at + 1 < words.count, !explicitEngine else { fail("Use either --backend or --engine.\n\n" + usage, 64) }
        backend = words[at + 1]; words.removeSubrange(at...at + 1)
    }
    /// Tool arguments of a command-line call or `--batch` line: see `commandLineArguments`.
    func routed(_ args: [String: Any]) throws -> [String: Any] {
        try commandLineArguments(args, backendFlag: backend, engineFlag: explicitEngine ? engine : nil,
                                 environment: ProcessInfo.processInfo.environment)
    }
    var batchBrowser: String?
    // Command-line calls go through the daemon too, so they wait for MCP sessions and keep the engine state between runs.

    /// The text, image, error and error kind of an MCP tool result.
    func unpack(_ result: [String: Any]) -> (text: String, jpeg: String?, error: Bool, kind: String?) {
        let content = result["content"] as? [[String: Any]] ?? []
        let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        let jpeg = content.first { $0["type"] as? String == "image" }?["data"] as? String
        return (text, jpeg, result["isError"] as? Bool == true, (result["structuredContent"] as? [String: Any])?["kind"] as? String)
    }

    if words.first == "--browser", words.count == 3, words[2] == "--batch" { batchBrowser = words[1]; words = ["--batch"] }
    if words == ["--batch"] {
        // One reply line per request line: {"text": …, "jpeg"?: …} or {"error": …, "kind": …}.
        let batch = BrowserBatch(backend: backend, engine: explicitEngine ? engine : nil, browser: batchBrowser,
                                 environment: ProcessInfo.processInfo.environment)
        while let line = readLine() {
            guard let reply = batch.reply(to: line, call: call) else { continue }
            let data = (try? JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
            FileHandle.standardOutput.write(data + Data([0x0a]))
        }
        exit(0)
    }

    var args: [String: Any]
    do { args = try routed(toolArguments(words)) } catch { fail("error: \(error)", 64) }
    let out = args.str("action") == "screenshot" ? args.removeValue(forKey: "out") as? String : nil
    if args.str("action") == "screenshot", out == nil { fail("screenshot needs --out <file.jpg>.", 64) }
    let result = unpack(call(args))
    if result.error { fail(result.text, result.kind == BrowserError.Kind.invalidRequest.rawValue ? 64 : 1) }
    if let jpeg = result.jpeg, let out {
        guard let data = Data(base64Encoded: jpeg), (try? data.write(to: URL(fileURLWithPath: out))) != nil else { fail("Could not save the screenshot to \(out).", 1) }
        print(result.text + " Saved to \(out).")
    } else {
        print(result.text)
    }
    exit(0)
}
