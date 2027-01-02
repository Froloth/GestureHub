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
        let v4Actions = list.served.catalog.entries.filter { $0.tool == "browser" && $0.kind == .action }
        #expect(v4Actions.count == 50)
        for entry in v4Actions {
            #expect(!entry.examples.isEmpty, "\(entry.name)")
            for example in entry.examples {
                let input = try #require(try JSONSerialization.jsonObject(with: Data(example.utf8)) as? [String: Any])
                let command = try BrowserV4Command(input)
                #expect(command.action == input["action"] as? String)
            }
        }
        struct PathCase {
            let action: String
            let field: String
            let raw: Any
            let expected: Any
        }
        let paths = HostPaths(directory: URL(fileURLWithPath: "/tmp/project", isDirectory: true))
        let examples: [PathCase] = [
            PathCase(action: "pdf", field: "output", raw: "~/file",
                     expected: paths.home.appendingPathComponent("file").path),
            PathCase(action: "pdf", field: "output", raw: "file", expected: "/tmp/project/file"),
            PathCase(action: "download", field: "save_as", raw: "folder/file", expected: "/tmp/project/folder/file"),
            PathCase(action: "frames", field: "output_dir", raw: "frames", expected: "/tmp/project/frames"),
            PathCase(action: "upload", field: "files", raw: ["test", "/tmp/a"],
                     expected: ["/tmp/project/test", "/tmp/a"]),
            PathCase(action: "har", field: "path", raw: "../file", expected: "/tmp/project/../file"),
            PathCase(action: "cookies", field: "path", raw: "folder", expected: "folder")
        ]
        for sample in examples {
            let input: [String: Any] = ["action": sample.action, sample.field: sample.raw]
            var call: [String: Any] = ["method": "tools/call", "params": ["name": "browser", "arguments": input]]
            #expect(!paths.resolve(&call))
            let frame = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: call))
            let target = try JSONSerialization.data(withJSONObject: [sample.expected])
            let value = try JSONDecoder().decode([JSONValue].self, from: target).first
            #expect(frame["params"]?["arguments"]?[sample.field] == value)
        }
    }

    @Test func wrongOptionsNeverOpenAService() throws {
        let host = try JoinedFixture()
        let peer = try host.peer()
        defer { peer.close() }
        let invalid: [[String: Any]] = [
            ["action": "command", "engine": "chromium", "command": "tab list"],
            ["action": "cookies", "show_values": true],
            ["action": "network", "show_sensitive": false],
            ["action": "events", "watch": true],
            ["action": "fill", "target": "@e1", "secret_env": "TEST"],
            ["action": "open", "url": "file:///tmp/x"],
            ["action": "select_tab", "tab": "bad"],
            ["action": "click", "target": "bad"],
            ["action": "press", "key": "Bogus"],
            ["action": "emulate", "op": "viewport", "width": 0, "height": 3],
            ["action": "emulate", "op": "ua", "user_agent": "a\nb"],
            ["action": "console", "limit": -1],
            ["action": "trace", "op": "stop", "path": "../file"],
            ["action": "har", "path": "file"],
            ["action": "pdf", "output": "/tmp/../file"],
            ["action": "upload", "target": "@e1", "files": ["file"]]
        ]
        for input in invalid {
            let answer = try host.call(peer, input)
            #expect(answer.contains("isError") && answer.contains("help"), "\(input) \(answer)")
        }
        for engine in ["webkit", "devtools", "apple_events", "extension", "automated_chrome"] {
            let reply = try host.call(peer, ["action": "tabs", "engine": engine])
            #expect(reply.contains("isError"), "\(engine) \(reply)")
        }
        #expect(!FileManager.default.fileExists(atPath: host.home.path))
    }

    @Test("browser-hidden-chrome-commands find, browser-hidden-js-world find, browser-R6 find")
    func searchTheHostedList() throws {
        let list = try HostedList.make(appVersion: "5")
        let search = Search(list.served.catalog.entries)
        #expect(try list.help(["tool": "browser", "action": "js"]).contains("main_world"))
        #expect(try list.help(["tool": "browser", "action": "network"]).contains("masked"))
        let routes = [
            "Wait until a target is hidden": "browser wait",
            "Where are the Chromium console logs?": "browser console",
            "Can I emulate a mobile screen size?": "browser emulate",
            "How do I tick a checkbox?": "browser click",
            "Read the accessibility tree of a web page": "browser read",
            "How do I drag and drop?": "browser drag",
            "How do I pick a dropdown option?": "browser select",
            "How do I mock a response?": "browser route",
            "How do I attach files?": "browser upload",
            "Hover over a button": "browser hover",
            "Request human help with a captcha": "browser request_human",
            "Can I save a full page image?": "browser screenshot",
            "How do I list cookies?": "browser cookies",
            "List downloads": "browser download"
        ]
        for (query, expected) in routes {
            guard case let .hits(matches) = search.find(query) else { Issue.record("Missing \(query)"); continue }
            let names = matches.prefix(3).map(\.entry.name)
            #expect(names.contains(expected), "\(query) \(names)")
        }
        let profile = "Open a session with a persistent profile"
        guard case let .hits(hits) = search.find(profile) else { Issue.record("Missing profile"); return }
        #expect(hits.prefix(3).contains { $0.entry.name == "browser session_open" })
    }

    @Test func shellOnlySearchResults() throws {
        let list = try HostedList.make(appVersion: "5")
        for (query, route) in ["How do I pair my phone?": "browserctl remote pair",
                               "Open a captcha window": "browserctl portal"] {
            let text = try list.help(["query": query])
            let hit = try #require(text.split(separator: "\n").first { $0.hasPrefix(route) })
            #expect(hit.contains("(command)") || hit.contains("not in this list"), "\(hit)")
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
        #expect(point["description"] as? String == "0-1")
        // Fields without a common unit keep their own.
        #expect(try object("browser", "properties", "dx")["description"] as? String == "CSS pixels")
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
            "headers": ["webinspector boolean", "browser array"],
            "height": size, "width": size, "x": point, "y": point, "x2": finger, "y2": finger,
            "path": ["app string", "inspect string", "browser string", "act array"],
            "scale": ["browser number device pixels per CSS pixel", "gesture number factor"],
            "steps": ["input number", "tutor array"],
            "target": ["inspect object", "gesture object", "tutor object", "browser string"],
            "to": ["device string",
                   "gesture number distance of each finger from the middle, fraction of the screen width"],
            "value": ["tutor boolean", "tutor string", "tutor number/string",
                      "gesture string", "inspect string", "browser string"],
            "values": ["webinspector boolean", "browser array"]
        ]
    }
}

extension JoinedCommandTests {
    @Test func privacyAndBounds() throws {
        let host = try JoinedFixture()
        let peer = try host.peer()
        defer { peer.close() }
        let marker = "DONT_COPY_784392"
        let cases: [([String: Any], String)] = [
            (["action": "press", "key": marker], "help"),
            (["action": "events", "kinds": marker], "help"),
            (["action": "click", "target": "role=button[\(marker)=x]"], "help"),
            (["action": "console", "level": marker], "Valid"),
            (["action": "console", "limit": marker], "expected"),
            (["action": "console", "limit": 784392], "1 to 500"),
            (["action": "emulate", "op": "ua", "user_agent": String(repeating: marker, count: 100)], "1024 bytes"),
            (["action": "emulate", "op": "viewport", "scale": 0, "width": 1, "height": 2], "0 to 10, not 0"),
            (["action": "upload", "files": [], "target": "@e1"], "at least 1"),
            (["action": marker], "Valid")
        ]
        for (input, expected) in cases {
            let answer = try host.call(peer, input)
            #expect(answer.contains("isError") && answer.contains(expected), "\(input) \(answer)")
            if ["press", "events", "click"].contains(input["action"] as? String ?? "") {
                #expect(!answer.contains("784392"), "\(answer)")
            }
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
        for (action, folder, right) in [("upload", "Desktop", "read"), ("pdf", "Documents", "write")] {
            let file = "/tmp/client/\(folder)/file"
            let args: [String: Any] = action == "pdf"
                ? ["action": "pdf", "output": file]
                : ["action": "upload", "files": [file], "target": "@e1"]
            let command = try BrowserV4Command(args)
            let answer = command.failure(BrowserError(.browser, "Permission denied for \(file)"))
            let content = try #require(answer["content"] as? [[String: String]])
            #expect(content.first?["text"]?.contains("\(right) access to \(folder)") == true)
        }
    }
}
