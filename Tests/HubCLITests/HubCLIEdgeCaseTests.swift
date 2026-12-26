import HubCLI
import Testing

private struct EdgeRoot: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "edge",
        abstract: "Edge test root.",
        version: "0.1.0",
        subcommands: [Act.self]
    )

    struct Act: AsyncParsableCommand {
        static let configuration = CommandConfiguration(commandName: "act", abstract: "Act.")

        @Argument(help: "First arg.")
        var first: String

        @Option(name: .long, help: "Session name.")
        var session: String?

        @Option(name: .long, help: "Count value.")
        var count: Int?

        @Flag(name: .long, help: "Verbose output.")
        var verbose = false
    }
}

@Suite struct HubCLIEdgeCaseTests {
    @Test func missingRequiredArgumentTakesPrecedenceOverUnknownOption() {
        do {
            _ = try EdgeRoot.parseAsRoot(["act", "--unknown"])
            Issue.record("Expected missing argument error")
        } catch {
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("Error: Missing expected argument '<first>'"))
        }
    }

    @Test func invalidOptionValueTakesPrecedenceOverMissingArgumentAndHelp() {
        do {
            _ = try EdgeRoot.parseAsRoot(["act", "--count", "abc", "--help"])
            Issue.record("Expected invalid value error")
        } catch {
            let msg = EdgeRoot.fullMessage(for: error)
            #expect(msg.hasPrefix("Error: The value 'abc' is invalid for '--count <count>'"))
        }
    }

    @Test func nextStrategyRejectsDashPrefixedValuesAndInlineEmptyValue() {
        do {
            _ = try EdgeRoot.parseAsRoot(["act", "ok", "--count", "-5"])
            Issue.record("Expected missing value for negative under .next")
        } catch {
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("Error: Missing value for '--count <count>'"))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["act", "ok", "--session="])
            Issue.record("Expected missing value for empty inline value")
        } catch {
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("Error: Missing value for '--session <session>'"))
        }
    }

    @Test func terminatorAllowsDashPrefixedPositionalAndSurplusErrorsArePluralized() throws {
        let parsed = try EdgeRoot.parseAsRoot(["act", "--", "--help"])
        let cmd = try #require(parsed as? EdgeRoot.Act)
        #expect(cmd.first == "--help")

        do {
            _ = try EdgeRoot.parseAsRoot(["act", "one", "two", "three"])
            Issue.record("Expected plural unexpected arguments error")
        } catch {
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("Error: 2 unexpected arguments: 'two', 'three'"))
        }
    }

    @Test func nearMissSuggestsDeclaredLongOptionOnly() {
        do {
            _ = try EdgeRoot.parseAsRoot(["act", "ok", "--sesion"])
            Issue.record("Expected unknown option with suggestion")
        } catch {
            let msg = EdgeRoot.fullMessage(for: error)
            #expect(msg.hasPrefix("Error: Unknown option '--sesion'. Did you mean '--session'?"))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["act", "ok", "-x"])
            Issue.record("Expected unknown short option without suggestion")
        } catch {
            let firstLine = EdgeRoot.fullMessage(for: error).split(separator: "\n").first.map(String.init)
            #expect(firstLine == "Error: Unknown option '-x'")
        }
    }

    @Test func helpSubcommandHandlesUnknownTargetAndHelpSelf() {
        do {
            _ = try EdgeRoot.parseAsRoot(["help", "nonexistent"])
            Issue.record("Expected help clean exit")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) == .success)
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("OVERVIEW: Edge test root."))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["help", "help"])
            Issue.record("Expected help-of-help clean exit")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) == .success)
            let msg = EdgeRoot.fullMessage(for: error)
            #expect(msg.contains("USAGE: edge help [<subcommands> ...]"))
            #expect(!msg.contains("-h, --help"))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["help", "--help", "act"])
            Issue.record("Expected act help after skipped --help")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) == .success)
            #expect(EdgeRoot.fullMessage(for: error).contains("USAGE: edge act"))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["help", "act", "--unknown", "--version"])
            Issue.record("Expected version over unknown option in help")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) == .success)
            #expect(EdgeRoot.fullMessage(for: error) == "0.1.0")
        }
    }

    @Test func helpSubcommandRejectsPackedShortOptionsAndHelpValues() {
        do {
            _ = try EdgeRoot.parseAsRoot(["help", "act", "-header"])
            Issue.record("Expected unknown option -e from packed -header")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) != .success)
            let expected = "Error: Unknown option '-e'\nUsage: edge help [<subcommands> ...]"
            #expect(EdgeRoot.fullMessage(for: error) == expected)
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["help", "act", "--help=1", "--version"])
            Issue.record("Expected value error before version")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) != .success)
            let msg = EdgeRoot.fullMessage(for: error)
            #expect(msg.hasPrefix("Error: The option '--help' does not take any value, but '1' was specified."))
            #expect(!msg.contains("See '"))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["help", "act", "-h=1"])
            Issue.record("Expected value error for -h=1")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) != .success)
            let msg = EdgeRoot.fullMessage(for: error)
            #expect(msg.hasPrefix("Error: The option '-h' does not take any value, but '1' was specified."))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["help", "act", "-hh"])
            Issue.record("Expected act help for -hh")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) == .success)
            #expect(EdgeRoot.fullMessage(for: error).contains("USAGE: edge act"))
        }
    }

    @Test func builtInFlagPrecedenceMatchesOriginal() {
        do {
            _ = try EdgeRoot.parseAsRoot(["--version", "--help"])
            Issue.record("Expected help to take precedence over version")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) == .success)
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("OVERVIEW: Edge test root."))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["act", "ok", "--help", "--count", "abc"])
            Issue.record("Expected invalid option value before help")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) != .success)
            let msg = EdgeRoot.fullMessage(for: error)
            #expect(msg.hasPrefix("Error: The value 'abc' is invalid for '--count <count>'"))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["--"])
            Issue.record("Expected root help for bare terminator")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) == .success)
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("OVERVIEW: Edge test root."))
        }
    }

    @Test func emptyInlineAndInvalidSyntaxEdgeCases() throws {
        let emptyEqFlag = try EdgeRoot.parseAsRoot(["act", "ok", "--verbose="])
        let flagCmd = try #require(emptyEqFlag as? EdgeRoot.Act)
        #expect(flagCmd.verbose)

        let emptyEqOpt = try EdgeRoot.parseAsRoot(["act", "ok", "--session=", "work"])
        let optCmd = try #require(emptyEqOpt as? EdgeRoot.Act)
        #expect(optCmd.session == "work")

        do {
            _ = try EdgeRoot.parseAsRoot(["act", "ok", "-header=X:1"])
            Issue.record("Expected unknown option, not help")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) != .success)
            #expect(EdgeRoot.fullMessage(for: error).hasPrefix("Error: Unknown option '-header'"))
        }

        do {
            _ = try EdgeRoot.parseAsRoot(["act", "---foo"])
            Issue.record("Expected invalid option with root usage")
        } catch {
            #expect(EdgeRoot.exitCode(for: error) != .success)
            let msg = EdgeRoot.fullMessage(for: error)
            #expect(msg.contains("Error: Invalid option: ---foo"))
            #expect(msg.contains("Usage: edge <subcommand>"))
        }
    }
}
