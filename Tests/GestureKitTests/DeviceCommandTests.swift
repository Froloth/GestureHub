import Foundation
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

struct DeviceCommandTests {
    @Test func everyCommandPageHasOneShortLineAndEveryLineHasAPage() throws {
        let catalog = GestureMCPServer.catalog, overview = catalog.commandOverview()
        #expect(overview.utf8.count < 16 * 1024)
        let lines = overview.components(separatedBy: "\n\n").dropFirst().dropLast().flatMap { $0.components(separatedBy: "\n").dropFirst() }
        let pages = SimulatorCommandLine.help().components(separatedBy: "\n\n").filter { $0.hasPrefix("gesturectl ") }
        var expected: [String] = [], titles: [String] = []
        for entry in catalog.entries {
            for command in entry.commands where command.list == .command {
                let usage = Usage(entry, command, in: catalog)
                #expect(!usage.summary.isEmpty && usage.summary.count <= 160)
                expected.append(usage.overviewLine)
                titles.append(usage.line)
            }
        }
        #expect(lines.sorted() == expected.sorted())
        #expect(Set(lines).count == lines.count)
        #expect(pages.compactMap { $0.components(separatedBy: "\n").first }.sorted() == titles.sorted())
    }

    /// The overview names no line that the program refuses.
    @Test func eachLineOfTheOverviewIsTaken() throws {
        let parts = GestureMCPServer.catalog.commandOverview().components(separatedBy: "\n\n")
        let start = parts[0].components(separatedBy: "\n").compactMap { $0.components(separatedBy: "  ").first }
        #expect(start == ["gesturectl <command> --help", "gesturectl --help --all"])
        let all = try SimulatorCommandLine.programWords(["--help", "--all"])
        #expect(all.asksForHelp && all.words == ["--all"])
        for line in parts.dropFirst().dropLast().flatMap({ $0.components(separatedBy: "\n").dropFirst() }) {
            let words = line.split(separator: " ").prefix { !"<([".contains($0.prefix(1)) }.map(String.init)
            let usage = try #require(line.components(separatedBy: "  ").first)
            let command = Array(words.prefix(usage.split(separator: " ").count)) + ["--help"]
            let own = try SimulatorCommandLine.programWords(command)
            #expect(try own.asksForHelp && SimulatorCommandLine.route(own.words) == command[0], "\(line)")
        }
    }

    @Test func handlersAndEntriesAgreeInBothDirections() throws {
        let file = OldCall.file.deletingLastPathComponent().appendingPathComponent("3c-commands.txt")
        let inventory = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        let commands = DeviceEntries.entries.filter { $0.kind != .internal }.flatMap(\.commands)
        #expect(commands.map { $0.words.joined(separator: " ") }.sorted() == inventory)
        func differences(_ entries: [Entry], _ handlers: Set<String>) -> Set<String> {
            let paths = Set(entries.flatMap(\.commands).map { $0.words.joined(separator: " ") })
            return paths.symmetricDifference(handlers)
        }
        let entries = SimulatorCatalog.deviceEntries
        let handlers = Set(DeviceRoute.allCases.map(\.rawValue))
        #expect(differences(entries, handlers).isEmpty)
        for word in ["forgotten", "lease forgotten"] {
            let planted = DeviceCommand.queue.entry.with { $0.commands = [CommandUse(word)] }
            #expect(differences(entries + [planted], handlers) == [word])
            #expect(differences(entries, handlers.union([word])) == [word])
            #expect(throws: InputError.self) { try GestureMCPServer.catalog.command([word]) }
        }
    }

    @Test func legacyTapTimeoutAndSpacedLocation() throws {
        let catalog = GestureMCPServer.catalog
        _ = try catalog.command(["env", "--location", "37.5665, 126.9780"])
        _ = try catalog.command(["ax", "tap", "--label", "Done", "--timeout", "10"])
        #expect(throws: InputError.self) { try catalog.command(["tap", "0", "1", "--timeout", "10"]) }
    }

    @Test func generatedHelpUsesOnlyApplicableOptions() {
        for word in ["touch", "pointer"] {
            #expect(SimulatorCommandLine.help(for: word).contains("same --udid or --lease"))
        }
        #expect(SimulatorCommandLine.help(for: "mcp").contains("--owner"))
        #expect {
            try GestureMCPServer.catalog.command(["--ttl", "invalid", "--no-app", "mcp"])
        } throws: { error in
            error.localizedDescription.contains("--ttl: unknown option for mcp")
        }
        #expect(SimulatorCommandLine.help(for: "serve").contains("default 30m"))
        for word in ["list", "sessions", "saved", "serve", "lease"] {
            let help = SimulatorCommandLine.help(for: word)
            #expect(!help.contains("--dump") && !help.contains("--apple-encoder"))
        }
    }

    @Test func installedCommands() throws {
        let entries = SimulatorCatalog.deviceEntries.filter { $0.kind != .internal }
        #expect(throws: InputError.self) { try GestureMCPServer.catalog.command(["helper"]) }
        for use in entries.flatMap(\.commands) {
            let call = try GestureMCPServer.catalog.command(use.words + use.example)
            #expect(call.words == use.words)
            #expect(DeviceRoute(rawValue: call.words.joined(separator: " ")) != nil)
        }
    }

    @Test func freeTextAndOptions() throws {
        let catalog = DeviceEntryAuditTests.catalog
        let id = "11111111-2222-3333-4444-555555555555"
        _ = try catalog.command(["--wait", "5", "webinspector", "list"])
        let expression = try catalog.command(["webinspector", "eval", "document.title", "--wait", "5"])
        #expect(try expression.arguments.require("code") == "document.title")
        let typed = try catalog.command(["physical", "--json", "type", id, "hello", "--name=Max"])
        #expect(try typed.arguments.value("text", as: String.self) == "hello --name=Max")
        let code = try catalog.command(["webinspector", "eval", "-1", "--json", "+", "2"])
        #expect(try code.arguments.value("code", as: String.self) == "-1 + 2")
        let sessions = try catalog.command(["--lease=T", "sessions"])
        #expect(try sessions.common.value("lease", as: String.self) == "T")
        let file = try catalog.command(["catalog", "validate", "--", "-example"])
        #expect(try file.arguments.value("file", as: String.self) == "-example")
        for bad in [["catalog", "--builtin"], ["saved", "--sizes"], ["lease", "acquire", "--famly", "iPad"], ["webinspector", "cookies", "--name", "session"],
                    ["webinspector", "network", "--url", "X"]] {
            #expect(throws: InputError.self) { try catalog.command(bad) }
        }
    }
}
