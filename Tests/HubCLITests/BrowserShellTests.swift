import ABCore
@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
@testable import HubCatalog
import Testing

extension BrowserCatalogTests {
    /// The hand-written shell parsers have no CommandSpec. Compare their actual case labels.
    private func labels(_ path: String, from start: String, to end: String) throws -> Set<String> {
        let source = try #require(String(data: Self.fixture("Sources/" + path), encoding: .utf8))
        let body = try #require(source.components(separatedBy: start).dropFirst().first)
        let part = try #require(body.components(separatedBy: end).first)
        var labels = Set<String>()
        for line in part.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("case \""), let cases = text.split(separator: ":").first else { continue }
            for name in cases.dropFirst(5).components(separatedBy: ", ") {
                if let word = name.split(separator: "\"").first { labels.insert(String(word)) }
            }
        }
        return labels
    }

    @Test func legacySelectorsAndValueSources() throws {
        let bad = [
            ["browser", "page", "--engine", "apple_events", "--session", "foreign"],
            ["browser", "page", "--backend", "webkit", "--browser", "Safari"],
            ["browser", "control", "take", "--backend", "webkit", "--headed"],
            ["browser", "control", "status", "--backend", "chromium", "--force"],
            ["fill", "@e1"], ["fill", "@e1", "ordinary", "--secret-stdin"]
        ]
        for words in bad {
            #expect(throws: InputError.self) { try Self.catalog.command(words, on: .browserCommand) }
        }
    }

    @Test func handwrittenCommandOptions() throws {
        let shell = BrowserCatalog.shell
        let portal = try labels("ABPortal/PortalOptions.swift", from: "case \"--help\", \"-h\":", to: "default:")
        let remote = try labels("HubRemote/RemoteCLIOptions.swift", from: "private mutating func setFlag",
                                to: "func resolvedHost")
        let names = try labels("HubRemote/RemoteCLI.swift", from: "switch ", to: "default:")
        let commands = shell.flatMap(\.commands).map(\.words)
        let verbs = Set(commands.filter { $0.first == "remote" }.compactMap(\.last))
        #expect(verbs == names)
        let shared: Set<String> = ["--transport", "--host", "--bind", "--port", "--require-remotesudo",
                                   "--no-remotesudo"]
        let pair = shared.union(["--ttl", "--print-only", "--auto-approve"])
        let serve = shared.union(["--hostname", "--auth-key"])
        #expect(pair.union(serve) == remote)
        let table: [String: Set<String>] = [
            "remote pair": pair, "remote serve": serve, "remote revoke": [], "remote devices": [], "remote help": [],
            "portal": portal, "--batch": ["--engine", "--backend", "--browser"], "help": [], "--version": [],
            "daemon": [], "status": [], "mcp": [], "--native-host": []
        ]
        #expect(!portal.isEmpty)
        #expect(Set(shell.map(\.action)) == Set(table.keys))
        for entry in shell {
            let options = entry.shape.fields.flatMap(\.command).compactMap(\.optionName)
            #expect(Set(options) == table[entry.action], "\(entry.action)")
        }
        for words in [["portal", "--full", "--crop", "1,2,3,4"], ["remote", "pair", "--ttl", "29"],
                      ["remote", "serve", "--transport", "swiftail", "--host", "127.0.0.1"]] {
            #expect(throws: InputError.self) { try Self.catalog.command(words, on: .browserCommand) }
        }
    }
}

extension BrowserCatalogTests {
    private func source(_ path: String) throws -> String {
        try #require(String(data: Self.fixture("Sources/" + path + ".swift"), encoding: .utf8))
    }

    @Test func shellDefaultsAndCodes() throws {
        let daemon = try source("ABDaemon/Daemon")
        let pair = try #require(BrowserCatalog.shell.first { $0.action == "remote pair" })
        let serve = try #require(BrowserCatalog.shell.first { $0.action == "remote serve" })
        for entry in [pair, serve] {
            #expect(entry.shape.fields.first { $0.name == "port" }?.fallback == 49_588)
        }
        let ttl = try #require(pair.shape.fields.first { $0.name == "ttl" })
        #expect(ttl.fallback == 300)
        guard case .whole(let bounds) = ttl.type else { Issue.record("TTL must be an integer"); return }
        #expect(bounds.range == 30...3_600)
        #expect(serve.shape.fields.first { $0.name == "hostname" }?.fallback == "browserhub-mac")
        #expect(daemon.contains("defaultSessionIdle: Duration = .seconds(1800)"))
        #expect(BrowserCatalog.idle.contains("after 1800 seconds by default"))
        let meanings: [ExitCode: String] = [
            .actionFailed: "action failed", .usage: "usage", .timeout: "timeout",
            .targetNotFound: "target or stale ref",
            .navigation: "navigation", .policyBlocked: "policy", .humanRequired: "person needed",
            .session: "session missing",
            .browser: "browser", .daemon: "daemon", .interrupted: "interrupted"
        ]
        #expect(Set(meanings.keys) == Set(ExitCode.allCases).subtracting([.success]))
        let automation = try #require(BrowserCatalog.exits.components(separatedBy: "automation/portal").last)
        let row = try #require(automation.components(separatedBy: "remote").first)
        for (code, meaning) in meanings { #expect(row.contains(" \(code.rawValue) " + meaning)) }
    }

    @Test func policyOnHelpPages() {
        let cli = Self.catalog.commandHelp(for: .browserCommand)
        for page in [cli] {
            #expect(page.contains("frames from denied hosts can fail to load"))
            #expect(page.contains("a document from a denied host fails before any route rule"))
            #expect(page.contains("without increasing the drop count"))
            #expect(!page.contains("stop the pixel stream"))
            #expect(page.contains(BrowserCatalog.policy))
            #expect(page.contains(BrowserCatalog.deniedPage))
            #expect(page.contains("disabled-by-default-devtools.screenshot"))
            #expect(page.contains("Dialog dismiss hides the message and prompt default"))
            #expect(page.contains("If the source is missing, the move fails and the next wait advances."))
        }
        #expect(cli.contains("Adds to the hosts in BROWSERHUB_ALLOW_DOMAINS"))
        #expect(cli.contains("Only transport swiftail"))
        #expect(cli.contains("Only with transport swiftail"))
        #expect(cli.components(separatedBy: "Domain rules check main pages only").count >= 3)
        #expect(Self.catalog.help(tool: "browser", action: "network", on: .new).contains(BrowserCatalog.frameGap))
        #expect(Self.catalog.help(tool: "browser", action: "network", on: .browserHub)
            .contains(BrowserCatalog.frameGap))
        let readPage = Self.catalog.help(tool: "browser", action: "read", on: .new)
        #expect(readPage.contains("Values are hidden for password fields at the time of the read."))
        let oldPage = Self.catalog.help(tool: "browser", action: "page", on: .browserHub)
        #expect(oldPage.contains("Values are hidden for password fields at the time of the read."))
        for entry in BrowserCatalog.entries where entry.tool == "browserctl" {
            #expect(cli.contains(entry.effect.proves), "\(entry.name)")
        }
    }

    /// A person in control holds back only commands that change something, see `Router.admit`.
    @Test func readsNeedNoPerson() throws {
        func cure(_ name: String) throws -> String? {
            let entry = try #require(BrowserCatalog.entries.first { $0.name == "browserctl " + name })
            return entry.errors.first { $0.code == "human_required" }?.cure
        }
        for name in ["cookie list", "network list", "network har", "events", "screenshot", "tab list"] {
            #expect(try cure(name) == nil, "\(name)")
        }
        #expect(try cure("snapshot")?.contains("--owner") == false)
        for name in ["fill", "eval", "wait", "cookie delete"] {
            #expect(try cure(name)?.contains("--owner that has the control") == true, "\(name)")
        }
    }

    @Test func shellVariables() throws {
        let files = ["ABCore/AppPaths", "ABChromium/BrowserLocator", "AutomatedChromeCLI/Commands",
                     "BrowserKit/HostedEngine", "ABCore/PolicyEngine", "ABChromium/BrowserInstaller",
                     "ABReader/OmniboxResolver", "ABPortal/PortalOptions"]
        let sources = try files.map(source).joined(separator: "\n")
        let tokens = BrowserCatalog.environment.split { !$0.isLetter && $0 != "_" }
        let variables = Set(tokens.filter { $0.hasPrefix("BROWSERHUB_") }.map(String.init))
        #expect(variables.count == 10)
        for name in variables { #expect(sources.contains("\"\(name)\""), "\(name)") }
    }
}
