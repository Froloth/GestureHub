import ABProtocol
@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
import HubCatalog
import HubCLI
import Testing

/// What the tool list, `browserctl help` and `browserctl schema` say. Each statement was false or missing before.
struct BrowserTextTests {
    private static func page(_ words: String...) -> String { BrowserHelp.page(words) }

    private static func words(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test("browser-false-console text") func theListDoesNotOfferConsole() throws {
        let properties = try #require(browserToolDefinition.dict("inputSchema")?.dict("properties"))
        let actions = try #require(properties.dict("action")?["enum"] as? [String])
        #expect(!actions.contains("console") && actions.contains("network"))
        let page = Self.page("browser", "console").split(separator: "\n")
        let start = "Always refuses; for Chromium run browserctl console capture on"
        #expect(page.dropFirst().first?.hasPrefix(start) == true)
        #expect(!page.contains { $0.hasPrefix("Example:") })
        let help = try BrowserHelp.catalog.help(["tool": "browser", "action": "console"], on: .browserHub)
        #expect(help.contains("Always refuses;") && !help.contains("Example:"), "\(help)")
    }

    /// Each shell call is a connection of its own, so a number without the ref of its page is always refused.
    @Test func theExamplesOfTheShellCarryARef() {
        for action in ["click", "fill"] {
            let example = Self.page("browser", action).split(separator: "\n").last ?? ""
            #expect(example.contains("--backend chromium") && example.contains("--ref REF_FROM_BROWSER_PAGE"))
        }
    }

    @Test func theOverviewSaysWhereErrorsGo() {
        let overview = Self.words(Self.page())
        #expect(overview.contains("errors to stderr, but --batch and an automation command with --json give the error "
            + "of a call as JSON on stdout."))
        #expect(Self.page("--all").contains("GESTUREHUB_NO_AUTO_LAUNCH=1 does not start GestureHub.app."))
    }

    @Test("browser-false-webdriver text") func theLauncherPromisesNothingAboutDetection() {
        let open = CommandCatalog.descriptor(for: .sessionOpen).summary
        #expect(open.contains("AutomationControlled off. Sites can still recognize automation."))
        let page = Self.page("browser", "open")
        #expect(page.contains("disables AutomationControlled. Sites can still detect automation."))
        let everything = Self.page("--all") + CommandCatalog.all.map(\.summary).joined()
        #expect(!everything.contains("navigator.webdriver is"))
    }

    @Test("browser-false-webkit-input text") func anOffscreenSessionRefusesOnlyClickAndFill() {
        let overview = Self.words(Self.page())
        #expect(overview.contains("No click or fill in an offscreen session"))
        #expect(!overview.contains("takes no agent input"))
    }

    /// A profile that a session of the browser tool gets by its name lasts. One of a bare `session open` does not.
    @Test("browser-false-persistent-profile text") func eachKindOfProfileIsNamed() {
        let overview = Self.words(Self.page())
        #expect(overview.contains("keeps its own persistent profile unless --profile gives a name or private."))
        #expect(overview.contains("started without a profile is temporary, also for --backend."))
        let open = Self.words(Self.page("browser", "open"))
        #expect(open.contains("Omit for a persistent pro"))
        let bare = "Sessions started without a profile by automated_chrome or browserctl open are temporary."
        #expect(open.contains(bare))
    }

    @Test("browser-false-screenshot-inline text") func inlineNamesItsCondition() {
        #expect(Self.page("screenshot").contains("needs --json"))
    }

    @Test("browser-hidden-timeout-range find") func eachTimeoutHasItsRange() {
        let commands = ChromeCommands.leaves(AutomatedChromeCLI.commandSpec)
            .filter { $0.parameters.contains { $0.forms == [.option("--timeout-ms")] } }
        #expect(commands.count > 15)
        for command in commands {
            let path = Array(command.path.dropFirst())
            let lines = BrowserHelp.page(path).split(separator: "\n")
            let line = lines.first { $0.contains("--timeout-ms <value>:") }
            let range = path == ["events"] ? "whole number 1 to 86400000" : "whole number 1 to 600000"
            #expect(line?.contains(range) == true, "\(path)")
            // The page of `--help` comes from the same entry.
            let described = BrowserHelp.described(command).parameters.map(\.help).joined(separator: "\n")
            #expect(described.contains(range), "\(path)")
        }
    }

    @Test("browser-hidden-rpc-only find text") func internalMethodsAreMarkedAndNotOffered() {
        let rows = SchemaDocument.current().commands
        let marked = Set(rows.filter { $0.internal == true }.map(\.method))
        #expect(marked == Set(BrowserCatalog.internalMethods.map(\.rawValue)))
        #expect(marked.isDisjoint(with: ChromeCommands.all.flatMap(\.guide.methods).map(\.rawValue)))
        // An event has the name of a method too, and `events --kinds` lists the events.
        let lines = Self.page("--all").split(separator: "\n").filter { !$0.contains("--kinds <value>:") }
        let pages = lines.joined(separator: "\n")
        for name in marked where name.contains(".") { #expect(!pages.contains(name), "\(name)") }
    }

    /// `browserctl browser fill 3 --help` and `browserctl open URL --help` ask for the page of the command.
    @Test func thePageOfACommandWithItsArguments() {
        #expect(Self.page("open", "https://example.org") == Self.page("open"))
        #expect(Self.page("browser", "fill", "3") == Self.page("browser", "fill"))
        #expect(Self.page("browser", "fill") != Self.page("fill"))
        #expect(Self.page("bogus") == Self.page())
    }

    @Test("browser-R12 text") func eachOptionOfControlNamesItsOperation() {
        let page = Self.page("browser", "control").split(separator: "\n")
        let force = page.first { $0.contains("--force:") }, headed = page.first { $0.contains("--headed:") }
        #expect(force?.contains("needs op = release") == true)
        #expect(headed?.contains("needs op = take") == true)
    }
}
