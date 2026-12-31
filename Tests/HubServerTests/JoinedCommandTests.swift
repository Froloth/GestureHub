import ABCore
import AutomatedChromeCLI
import BrowserKit
import Foundation
@testable import HubCatalog
import HubIPC
import HubList
import HubMCP
@testable import HubServer
import Testing

struct JoinedCommandTests {
    @Test func variantsAndPaths() throws {
        let list = try HostedList.make(appVersion: "5")
        let entry = try #require(list.served.catalog.entries.first { $0.name == "browser command" })
        #expect(entry.examples.count == 52)
        for example in entry.examples {
            let input = try #require(try JSONSerialization.jsonObject(with: Data(example.utf8)) as? [String: Any])
            let command = try BrowserCommand(input)
            #expect(command.name == input["command"] as? String)
            #expect(command.session.rawValue == "default")
            if command.name == "wait" { #expect(command.params["state"] == "hidden") }
        }
        let paths = HostPaths(directory: URL(fileURLWithPath: "/tmp/project", isDirectory: true))
        let examples: [((String, String), (Any, Any))] = [
            (("pdf", "output"), ("~/file", paths.home.appendingPathComponent("file").path)),
            (("pdf", "output"), ("file", "/tmp/project/file")),
            (("wait", "save_as"), ("folder/file", "/tmp/project/folder/file")),
            (("upload", "files"), (["test", "/tmp/a"], ["/tmp/project/test", "/tmp/a"])),
            (("record stop", "path"), ("../file", "/tmp/project/../file")),
            (("cookie delete", "path"), ("folder", "folder"))
        ]
        for ((command, field), (raw, expected)) in examples {
            let input: [String: Any] = ["action": "command", "command": command, "options": [field: raw]]
            var call: [String: Any] = ["method": "tools/call", "params": ["name": "browser", "arguments": input]]
            #expect(!paths.resolve(&call))
            let frame = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: call))
            let target = try JSONSerialization.data(withJSONObject: [expected])
            let value = try JSONDecoder().decode([JSONValue].self, from: target).first
            #expect(frame["params"]?["arguments"]?["options"]?[field] == value)
        }
        let shot = try BrowserCommand(["engine": "chromium", "command": "screenshot",
                                       "options": ["output": "/tmp/sub/../shot"]])
        #expect(shot.params["outputPath"] == "/tmp/shot")
    }

    @Test func wrongOptionsNeverOpenAService() throws {
        let host = try JoinedFixture()
        let peer = try host.peer()
        defer { peer.close() }
        let excluded = ["takeover", "handback", "human input", "daemon stop", "daemon status", "session open",
                        "session list", "session close", "session resume", "session relaunch", "connect", "cookie set",
                        "storage set", "storage get", "storage list", "tui", "replay", "schema", "install"]
        let invalid: [(String, [String: Any])] = [
            ("cookie list", ["show_values": true]), ("network list", ["show_sensitive": false]),
            ("network har", ["show_sensitive": true]), ("events", ["watch": true]),
            ("fill", ["target": "@e1", "secret_env": "TEST"]), ("fill", ["target": "@e1", "secret_stdin": true]),
            ("wait", ["target": "css=input", "load": "yes"]),
            ("eval", ["expression": "x", "session": "foreign"]), ("open", ["url": "file:///tmp/x"]),
            ("tab switch", ["tab": "bad"]), ("click", ["target": "bad"]), ("press", ["key": "Bogus"]),
            ("emulate viewport", ["width": 0, "height": 3]), ("emulate ua", ["user_agent": "a\nb"]),
            ("get", ["property": "attr"]), ("console", ["limit": -1]), ("tab list", ["limit": 1]),
            ("record stop", [:]), ("trace stop", [:]), ("trace stop", ["path": "../file"]),
            ("record stop", ["path": "/tmp/../file"]), ("network har", ["path": "file"]),
            ("pdf", ["output": "/tmp/../file"]), ("screenshot", ["output": "file"]),
            ("wait", ["download": true, "save_as": "file"]), ("upload", ["target": "@e1", "files": ["file"]])
        ]
        for (name, fields) in invalid + excluded.map({ ($0, [:]) }) {
            var input: [String: Any] = ["engine": "chromium", "action": "command", "command": name]
            if !fields.isEmpty { input["options"] = fields }
            let answer = try host.call(peer, input)
            #expect(answer.contains("isError") && answer.contains("help"), "\(name) \(answer)")
            if excluded.contains(name) || fields["show_values"] != nil {
                #expect(answer.contains("browserctl") && answer.contains("CLI only"), "\(name) \(answer)")
            }
        }
        for engine in ["webkit", "devtools", "apple_events", "extension", "automated_chrome"] {
            let reply = try host.call(peer, ["action": "command", "command": "tab list", "engine": engine])
            #expect(reply.contains("isError") && reply.contains("chromium"), "\(engine) \(reply)")
        }
        #expect(!FileManager.default.fileExists(atPath: host.home.path))
    }

    @Test("browser-hidden-chrome-commands find, browser-hidden-js-world find, browser-R6 find")
    func searchTheHostedList() throws {
        let list = try HostedList.make(appVersion: "5")
        let search = Search(list.served.catalog.entries)
        let commandHelp = try list.help(["tool": "browser", "action": "command"])
        #expect(commandHelp.contains("CLI-only commands"))
        #expect(try list.help(["tool": "browser", "action": "command eval"]).contains("main_world"))
        #expect(try list.help(["tool": "browser", "action": "command network list"]).contains("masked"))
        let wait = try list.help(["tool": "browser", "action": "command wait"])
        #expect(wait.contains("read-only fn") && wait.contains("Commands that use the page queue until"))
        let routes = [
            "Wait until a target is hidden": "wait", "Inspect shadow DOM": "snapshot",
            "Where are the Chromium console logs?": "console",
            "Can I emulate a mobile screen size?": "emulate viewport",
            "How do I tick a checkbox?": "click", "Read the accessibility tree of a web page": "snapshot",
            "browser Read the accessibility tree": "snapshot", "How do I drag and drop?": "drag",
            "How do I pick a dropdown option?": "select", "How do I mock a response?": "route add",
            "How do I attach files?": "upload", "Hover over a button": "hover", "How do I fill a password?": "fill",
            "Request human help with a captcha": "request-human", "Can I save a full page image?": "screenshot",
            "How do I list cookies?": "cookie list", "List downloads": "download list"
        ]
        for (query, command) in routes {
            guard case let .hits(matches) = search.find(query) else { Issue.record("Missing \(query)"); continue }
            let first = matches.prefix(3)
            let names = first.map(\.entry.name)
            let options = first.first { $0.entry.name == "browser command" }?.variants?.map(\.value.name) ?? []
            #expect(options.contains(command), "\(query) \(names) \(options)")
            let text = try list.help(["query": query])
            #expect(text.contains("browser command"), "\(query) \(text.prefix(120))")
            #expect(text.contains(#"help {"tool":"browser","action":"command \#(command)"}"#), "\(query)")
            if command == "drag" { #expect(names == ["gesture drag", "act", "browser command"]) }
        }
        let profile = "Open a session with a persistent profile"
        guard case let .hits(hits) = search.find(profile) else { Issue.record("Missing profile"); return }
        #expect(hits.prefix(3).contains { $0.entry.name == "browser open" })
        #expect(try list.help(["query": profile]).contains("profile"))
    }

    @Test func shellOnlySearchResults() throws {
        let list = try HostedList.make(appVersion: "5")
        for (query, route) in ["How do I pair my phone?": "browserctl remote pair",
                               "Open a captcha window": "browserctl portal"] {
            let text = try list.help(["query": query])
            let hit = try #require(text.split(separator: "\n").first { $0.hasPrefix(route) })
            #expect(hit.contains("not in this list"), "\(hit)")
        }
    }

    @Test func listBudget() throws {
        let list = try HostedList.make(appVersion: "5")
        let bytes = try JSONSerialization.data(withJSONObject: list.tools,
                                               options: [.sortedKeys, .withoutEscapingSlashes])
        print("Hosted instructions bytes \(list.instructions.utf8.count)")
        print("Hosted tool bytes \(bytes.count)")
        if let path = ProcessInfo.processInfo.environment["GH_LIST_OUT"] {
            try bytes.write(to: URL(fileURLWithPath: path))
        }
        #expect(bytes.count <= 21_504)
    }

    /// The four numbers of a rectangle are points of the window. The list says that once and loses no unit.
    @Test func aSharedUnitIsSaidOnce() throws {
        let list = try HostedList.make(appVersion: "5")
        func object(_ tool: String, _ path: String...) throws -> [String: Any] {
            let found = list.tools.first { $0["name"] as? String == tool }
            let start = try #require(found?["inputSchema"] as? [String: Any])
            return try path.reduce(start) { try #require($0[$1] as? [String: Any], "\(tool) \($1)") }
        }
        let rect = try object("tutor", "properties", "step_patch", "properties", "target", "properties", "rect")
        #expect(rect["description"] as? String == "window points")
        let sides = try #require(rect["properties"] as? [String: [String: Any]])
        #expect(Set(sides.keys) == ["x", "y", "width", "height"])
        #expect(sides.values.allSatisfy { $0["description"] == nil })
        let point = try object("gesture", "properties", "points", "items")
        #expect(point["description"] as? String == "fraction 0-1")
        // Fields without a common unit keep their own.
        let options = try object("browser", "properties", "options")
        #expect(options["description"] == nil)
        let fields = try #require(options["properties"] as? [String: [String: Any]])
        #expect(fields["dx"]?["description"] as? String == "CSS pixels")
        #expect(try object("physical", "properties", "x")["description"] as? String == "points or 0-1")
    }
}

extension JoinedCommandTests {
    /// Compare all names recursively, including selectors which are absent from shape.fields.
    /// Keep unrelated namespaces separate. In particular an element rectangle belongs to a window,
    /// and gesture locations use fractions of their own surface. Seconds can be whole or fractional.
    @Test func vocabulary() throws {
        let list = try HostedList.make(appVersion: "5")
        var uses: [String: Set<String>] = [:]
        func add(_ shape: Shape, tool: String, action: String) {
            for field in shape.alternatives(on: .new).flatMap(\.self) {
                let kind = field.type.members.map(\.jsonName).sorted().joined(separator: "/")
                let type = kind == "integer" ? "number" : kind
                let unit = field.unit.isEmpty ? type : type + " " + field.unit
                uses[field.name, default: []].insert(tool + " " + unit)
                if tool == "gesture", field.name == "distance" {
                    #expect(field.unit == (action == "vision_camera" ? "meters" : "fraction of the screen width"))
                }
                for nested in field.type.shapes { add(nested, tool: tool, action: action) }
            }
        }
        for entry in list.served.catalog.entries where entry.kind == .action {
            add(entry.shape, tool: entry.tool, action: entry.action)
        }
        let collisions = uses.filter { Set($0.value.map { $0.drop { $0 != " " } }).count > 1 }
        #expect(collisions == Self.scopedMeanings)
    }

    private static var scopedMeanings: [String: Set<String>] {
        let finger: Set = [
            "gesture number fraction 0-1 of the portrait screen, not pixels",
            "gesture number fraction 0-1 of the view, from the top left, not pixels",
            "physical number fraction of the current app frame",
            "physical number points of the portrait screen, not fractions and not pixels"
        ]
        let point = finger.union(["tutor number points from the top left of the window", "browser number CSS pixels"])
        let size: Set = ["tutor number points", "browser number CSS pixels"]
        return [
            "body": ["browser string", "app object/string"],
            "distance": ["gesture number fraction of the screen width", "gesture number meters"],
            "height": size, "width": size, "x": point, "y": point, "x2": finger, "y2": finger,
            "scale": ["browser number device pixels per CSS pixel", "gesture number factor"],
            "steps": ["input number", "tutor array"],
            "to": ["device string",
                   "gesture number distance of each finger from the middle, fraction of the screen width"],
            "path": ["app string", "inspect string", "browser string", "act array"],
            "snapshot": ["device string", "browser boolean"],
            "target": ["inspect object", "gesture object", "tutor object", "browser string"],
            "values": ["webinspector boolean", "browser array"],
            "value": ["tutor boolean", "tutor string", "tutor number/string",
                      "gesture string", "inspect string", "browser string"]
        ]
    }
}

extension JoinedCommandTests {
    @Test func privacyAndBounds() throws {
        let host = try JoinedFixture()
        let peer = try host.peer()
        defer { peer.close() }
        let marker = "DONT_COPY_784392"
        let cases: [((String, [String: Any]), String)] = [
            (("press", ["key": marker]), "help"), (("events", ["kinds": marker]), "help"),
            (("click", ["target": "role=button[\(marker)=x]"]), "help"),
            (("console", ["level": marker]), "Valid"), (("console", ["limit": marker]), "expected"),
            (("console", ["limit": 784392]), "1 to 500"),
            (("emulate ua", ["user_agent": String(repeating: marker, count: 100)]), "1024 bytes"),
            (("emulate viewport", ["scale": 0, "width": 1, "height": 2]), "0 to 10, not 0"),
            (("upload", ["files": [], "target": "@e1"]), "at least 1"),
            ((marker, [:]), "Valid")
        ]
        for ((name, fields), expected) in cases {
            var input: [String: Any] = ["engine": "chromium", "action": "command", "command": name]
            if !fields.isEmpty { input["options"] = fields }
            let answer = try host.call(peer, input)
            #expect(answer.contains("isError") && answer.contains(expected), "\(name) \(answer)")
            #expect(!answer.contains("784392"), "\(answer)")
        }
        #expect(!FileManager.default.fileExists(atPath: host.home.path))
    }

    @Test func lengthsInRefusals() {
        let sample = Entry("sample", "check", "Check lengths.", [
            Parameter("names", .list(of: .string, count: 1...2)),
            Parameter("label", .limited(characters: 3, bytes: 8)),
            Parameter("offset", .number(-Double.infinity...5))
        ])
        let cases: [([String: Any], String)] = [
            (["names": ["one", "two", "three"]], "1 to 2"),
            (["label": "four"], "at most 3 characters and 8 bytes"),
            (["offset": 6], "at most 5")
        ]
        for (input, range) in cases {
            let failure = #expect(throws: InputError.self) { try Arguments(input, for: sample) }
            #expect(failure?.reason.contains(range) == true)
        }
    }

    @Test func homePaths() throws {
        let paths = HostPaths(directory: URL(fileURLWithPath: "/tmp/work", isDirectory: true),
                              home: URL(fileURLWithPath: "/tmp/client", isDirectory: true))
        for expand in [true, false] {
            let args = ["path": "~/next", "baseline_path": "~/next", "timeline": "~/next"]
            var call: [String: Any] = ["method": "tools/call", "params": ["name": "inspect", "arguments": args]]
            _ = paths.resolve(&call, expandHome: expand)
            let params = try #require(call["params"] as? [String: Any])
            let values = try #require(params["arguments"] as? [String: String])
            let old = URL(fileURLWithPath: "~/next", relativeTo: paths.directory).absoluteURL.path
            #expect(values == args.mapValues { _ in expand ? "/tmp/client/next" : old })
        }
        for (name, folder, right) in [("upload", "Desktop", "read"), ("pdf", "Documents", "write")] {
            let file = "/tmp/client/\(folder)/file"
            let options: [String: Any] = name == "pdf" ? ["output": file] : ["files": [file], "target": "@e1"]
            let command = try BrowserCommand(["command": name, "engine": "chromium", "options": options])
            let answer = command.failure(BrowserError(.browser, "Permission denied for \(file)"))
            let content = try #require(answer["content"] as? [[String: String]])
            #expect(content.first?["text"]?.contains("\(right) access to \(folder)") == true)
        }
    }
}
