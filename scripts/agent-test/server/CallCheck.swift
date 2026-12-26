import Foundation
import HubCatalog
import HubMCP

/// Checks a proposed call with the parser of the app. A file that the call names need not exist.
enum CallCheck {
    /// `{"tool":…,"arguments":{…}}` or `{"command":["gesturectl","tap",…]}`.
    static func answer(_ line: [String: Any]) -> [String: Any] {
        do {
            if let words = line["command"] as? [String] { return ["ok": true, "entry": try command(words)] }
            guard let tool = line["tool"] as? String else { throw Failed("The line has neither tool nor command") }
            return ["ok": true, "entry": try call(tool, line["arguments"] as? [String: Any] ?? [:]).entry]
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    /// The name of the entry, and the answer of `help` when it is that tool.
    static func call(_ tool: String, _ arguments: [String: Any]) throws -> (entry: String, help: String?) {
        if tool == "help" { return ("help", try JoinedCatalog.list.help(arguments)) }
        let checked = try JoinedCatalog.served.check(tool, arguments, files: .examples)
        try StaticRefusals.check(checked, tool, arguments)
        return (checked.entry.name, nil)
    }

    private static func command(_ words: [String]) throws -> String {
        guard let program = words.first else { throw Failed("The command is empty") }
        let shells = JoinedCatalog.shells
        guard let list = shells.flatMap(\.entries).flatMap(\.commands).map(\.list).first(where: { $0.name == program }) else {
            throw Failed("\(program) is no program of the catalog")
        }
        let own = Array(words.dropFirst())
        do {
            return try shells[0].command(own, on: list).entry.name
        } catch {
            for shell in shells.dropFirst() {
                if let call = try? shell.command(own, on: list) { return call.entry.name }
            }
            // The parser reads a file that a command names. Each document has an example, so one of them fits its place.
            for file in try examples() {
                let named = own.map { $0.hasSuffix(".json") ? file.path : $0 }
                if named != own, let call = try? shells[0].command(named, on: list) { return call.entry.name }
            }
            throw error
        }
    }

    private static func examples() throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agent-test-documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try JoinedCatalog.catalog.entries.filter { $0.kind == .document }.compactMap { entry in
            guard let text = entry.examples.first else { return nil }
            let file = folder.appendingPathComponent(entry.tool + ".json")
            try Data(text.utf8).write(to: file, options: .atomic)
            return file
        }
    }
}
