import ABCore
@testable import AutomatedChromeCLI
@testable import HubCatalog
import Testing

extension BrowserCatalogTests {
    /// Check the constraints the command parser and handler add after the wire type check.
    @Test func automationBounds() throws {
        let integers: [String: ClosedRange<Double>] = [
            "gen": 1 ... .infinity, "max_tokens": 1 ... .infinity, "depth": 1 ... .infinity,
            "max_events": 1 ... .infinity, "since": 0 ... .infinity, "limit": 1...500,
            "status": 100...599, "width": 1...10_000, "height": 1...10_000
        ]
        let sizes = ["session": SessionID.maxLength, "owner": ControlOwner.maxLength, "user_agent": 1_024,
                     "pattern": RoutePattern.maxLength, "version": 32, "sha256": 64]
        var checked = Set<String>()
        for command in ChromeCommands.all {
            for field in command.entry.shape.fields {
                if field.name == "status", command.guide.name == "install" { continue }
                if let range = integers[field.name] {
                    guard case let .whole(bounds) = field.type else { Issue.record("expected integer"); continue }
                    #expect(bounds.range == range)
                    checked.insert(field.name)
                }
                if let size = sizes[field.name] {
                    guard case let .sized(limit) = field.type else { Issue.record("expected bounded text"); continue }
                    #expect(limit.bytes == size)
                    checked.insert(field.name)
                }
            }
        }
        #expect(checked == Set(integers.keys).union(sizes.keys))
        for words in [["emulate", "viewport", "320", "480", "--scale", "0"], ["screenshot", "--inline"],
                      ["wait", "--download", "--fn", "true"], ["events", "--limit", "501"]] {
            #expect(throws: InputError.self) { try Self.catalog.command(words, on: .browserCommand) }
        }
    }

    @Test func visibleEngineDifferences() {
        let old = Self.catalog.help(tool: "browser", action: "cookies", on: .browserHub)
        for detail in ["document.cookie", "HttpOnly", "60 characters", "Values hidden"] {
            #expect(old.contains(detail), "\(detail)")
        }
        let script = Self.catalog.help(tool: "browser", action: "js")
        for detail in ["Safari refuses", "Promise", "main_world"] {
            #expect(script.contains(detail), "\(detail)")
        }
        let command = Self.catalog.help(tool: "browser", action: "command")
        for detail in ["takeover", "handback", "cookie values", "emulate viewport", "console"] {
            #expect(command.contains(detail), "\(detail)")
        }
    }
}
