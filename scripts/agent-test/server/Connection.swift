import Foundation
import HubCatalog
import HubMCP

/// What one MCP server offers.
protocol ToolSource {
    var name: String { get }
    func instructions() throws -> String
    func tools() -> [[String: Any]]
    /// The answer and what it was: `help`, `valid` or `page`. An error is a refused call.
    func call(_ tool: String, _ arguments: [String: Any]) throws -> (text: String, outcome: String)
}

struct CatalogTools: ToolSource {
    let name = "gesturehub"
    func instructions() throws -> String { JoinedCatalog.list.instructions }
    func tools() -> [[String: Any]] { JoinedCatalog.list.tools }

    func call(_ tool: String, _ arguments: [String: Any]) throws -> (text: String, outcome: String) {
        let checked = try CallCheck.call(tool, arguments)
        if let help = checked.help { return (help, "help") }
        return ("The call is valid: \(checked.entry). This is a test server. It did not run the call.", "valid")
    }
}

/// The pages of a skill for an agent without files.
struct PageTools: ToolSource {
    let name = "skills"
    let pages: [String: URL]

    init(folder: String) throws {
        let root = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        let names = try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".md") }
        guard !names.isEmpty else { throw Failed("\(folder) has no pages") }
        pages = Dictionary(uniqueKeysWithValues: names.map { ($0, root.appendingPathComponent($0)) })
    }

    func instructions() -> String { "The files of the installed skills. A skill names its pages by path." }

    func tools() -> [[String: Any]] {
        [["name": "read", "description": "Reads one file of a skill.", "inputSchema": [
            "type": "object", "additionalProperties": false, "required": ["path"],
            "properties": ["path": ["type": "string", "enum": pages.keys.sorted()]]
        ]]]
    }

    func call(_ tool: String, _ arguments: [String: Any]) throws -> (text: String, outcome: String) {
        guard tool == "read", let path = arguments["path"] as? String, let page = pages[path] else {
            throw Failed("No such page. The pages are: \(pages.keys.sorted().joined(separator: ", "))")
        }
        return (try String(contentsOf: page, encoding: .utf8), "page")
    }
}

/// One line for each call. The runner counts them by the time of a question.
struct CallLog {
    private let file: FileHandle

    init(_ path: String) throws {
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        file = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
    }

    func add(_ server: String, _ tool: String, _ arguments: [String: Any], _ outcome: String, _ answer: String) throws {
        let line: [String: Any] = [
            "time": Date().timeIntervalSince1970, "server": server, "tool": tool, "arguments": arguments,
            "outcome": outcome, "bytes": answer.utf8.count, "error": outcome == "refused" ? answer : ""
        ]
        try file.seekToEnd()
        try file.write(contentsOf: Data((JSON.text(line) + "\n").utf8))
    }
}

struct Connection {
    private let source: any ToolSource
    private let log: CallLog?

    init(_ source: any ToolSource, log: CallLog?) {
        self.source = source
        self.log = log
    }

    func run() throws {
        while let line = readLine() {
            guard let request = try? JSON.object(Data(line.utf8)), let id = request["id"], !(id is NSNull) else { continue }
            var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
            if let result = try result(of: request) {
                reply["result"] = result
            } else {
                reply["error"] = ["code": -32601, "message": "Method not found"]
            }
            print(try JSON.text(reply))
        }
    }

    private func result(of request: [String: Any]) throws -> [String: Any]? {
        let params = request["params"] as? [String: Any] ?? [:]
        switch request["method"] as? String {
        case "initialize":
            return [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": source.name, "version": "test"],
                "instructions": try source.instructions()
            ]
        case "ping": return [:]
        case "tools/list": return ["tools": source.tools()]
        case "tools/call": return try called(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
        default: return nil
        }
    }

    private func called(_ tool: String, _ arguments: [String: Any]) throws -> [String: Any] {
        let text: String, outcome: String
        do {
            (text, outcome) = try source.call(tool, arguments)
        } catch {
            (text, outcome) = (error.localizedDescription, "refused")
        }
        try log?.add(source.name, tool, arguments, outcome, text)
        return ["content": [["type": "text", "text": text]], "isError": outcome == "refused"]
    }
}
