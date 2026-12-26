import AutomatedChromeCLI
import HubCLI
import Testing

private struct SharedOptions: ParsableArguments {
    @Option(name: .long, help: "Session identifier.")
    var session: String?

    @Flag(name: .long, help: "Emit JSON output.")
    var json = false
}

private enum ModeFlag: String, EnumerableFlag {
    case headed
    case headless

    static func help(for value: Self) -> ArgumentHelp? {
        switch value {
        case .headed: "Show the window."
        case .headless: "Hide the window."
        }
    }
}

private struct SampleModeGroup: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mode",
        abstract: "Mode commands.",
        subcommands: [SetMode.self]
    )

    struct SetMode: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Set mode.")
        @OptionGroup var shared: SharedOptions
        @Flag(help: "Window mode.")
        var mode: ModeFlag?
    }
}

private struct SampleRoot: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "sample",
        abstract: "Sample CLI root.",
        version: "1.2.3",
        subcommands: [RunLeaf.self, SampleModeGroup.self, VersionShadowLeaf.self]
    )

    struct RunLeaf: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "run",
            abstract: "Run an action.",
            discussion: "Detailed explanation of the action."
        )

        @OptionGroup var shared: SharedOptions

        @Argument(help: ArgumentHelp("Target name.", valueName: "target"))
        var targetArg: String

        @Argument(help: "Extra items.")
        var items: [String]

        @Option(name: .long, help: "Required action.")
        var action: String

        @Option(name: .customLong("dx"), parsing: .unconditional, help: "Horizontal delta.")
        var deltaX: Double?

        @Option(name: .customLong("header"), help: "Repeatable header.")
        var headers: [String] = []

        @Option(name: .long, help: "Timeout in milliseconds.")
        var timeoutMs: Int?
    }

    struct VersionShadowLeaf: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "install",
            abstract: "Install a version."
        )

        @Option(name: .long, help: "Exact version.")
        var version: String?
    }
}

@Suite struct HubCLITests {
    @Test func parsesOptionsFlagsArgumentsAndOptionGroups() throws {
        let parsed = try SampleRoot.parseAsRoot([
            "run", "--session", "s1", "--json", "btn", "a", "b",
            "--action", "click", "--dx", "-42.5",
            "--header", "X-A:1", "--header=X-B:2", "--timeout-ms=500"
        ])
        let cmd = try #require(parsed as? SampleRoot.RunLeaf)
        #expect(cmd.shared.session == "s1")
        #expect(cmd.shared.json)
        #expect(cmd.targetArg == "btn")
        #expect(cmd.items == ["a", "b"])
        #expect(cmd.action == "click")
        #expect(cmd.deltaX == -42.5)
        #expect(cmd.headers == ["X-A:1", "X-B:2"])
        #expect(cmd.timeoutMs == 500)
    }

    @Test func parsesEnumerableFlagAndRejectsMutualExclusion() throws {
        let parsed = try SampleRoot.parseAsRoot(["mode", "set-mode", "--headed", "--headed"])
        let cmd = try #require(parsed as? SampleModeGroup.SetMode)
        #expect(cmd.mode == .headed)

        do {
            _ = try SampleRoot.parseAsRoot(["mode", "set-mode", "--headed", "--headless"])
            Issue.record("Expected mutual exclusion error")
        } catch {
            #expect(SampleRoot.exitCode(for: error) != .success)
            let msg = SampleRoot.fullMessage(for: error)
            #expect(msg.contains("Value to be set with flag '--headless' had already been set with flag '--headed'"))
        }
    }

    @Test func versionFlagInheritedAndShadowedByOption() throws {
        do {
            _ = try SampleRoot.parseAsRoot(["run", "--version"])
            Issue.record("Expected version clean exit")
        } catch {
            #expect(SampleRoot.exitCode(for: error) == .success)
            #expect(SampleRoot.fullMessage(for: error) == "1.2.3")
        }

        let installed = try SampleRoot.parseAsRoot(["install", "--version", "9.9.9"])
        let cmd = try #require(installed as? SampleRoot.VersionShadowLeaf)
        #expect(cmd.version == "9.9.9")

        do {
            _ = try SampleRoot.parseAsRoot(["install", "--version"])
            Issue.record("Expected missing value for shadowed --version option")
        } catch {
            #expect(SampleRoot.exitCode(for: error) != .success)
            #expect(SampleRoot.fullMessage(for: error).contains("Missing value for '--version <version>'"))
        }
    }

    @Test func commandSpecDescribesParametersAndDrivesAutomatedChromeHelp() throws {
        let spec = SampleRoot.commandSpec
        #expect(spec.name == "sample")
        #expect(spec.version == "1.2.3")
        #expect(spec.subcommands.map(\.name) == ["run", "mode", "install"])

        let runSpec = try #require(spec.subcommands.first)
        #expect(runSpec.parameters.map(\.propertyName) == [
            "session", "json", "targetArg", "items", "action", "deltaX", "headers", "timeoutMs"
        ])
        #expect(runSpec.parameters.map(\.valueType) == [
            .string, .boolean, .string, .stringList, .string, .number, .stringList, .integer
        ])
        #expect(runSpec.parameters[1].defaultValue == "false")
        #expect(runSpec.parameters[6].defaultValue == "[]")

        let cliSpec = AutomatedChromeCLI.commandSpec
        #expect(cliSpec.name == "browserctl")
        #expect(cliSpec.subcommands.count == 41)
        let helpText = BrowserHelp.page([])
        for child in cliSpec.subcommands {
            #expect(helpText.contains("\n\(child.name)"), "\(child.name)")
        }
    }
}
