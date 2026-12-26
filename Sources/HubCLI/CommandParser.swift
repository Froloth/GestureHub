/// Clean exits (help, version) and parse errors surfaced through `ParsableCommand.parseAsRoot`.
enum CLIOutcome: Error, Equatable, Sendable {
    case help(CommandSpec, isHelpSubcommand: Bool = false)
    case version(String)
    case failure(String)

    var exitCode: ExitCode {
        switch self {
        case .help, .version:
            .success
        case .failure:
            .validationFailure
        }
    }

    /// `describing` completes the texts of a help page. It cannot change what the parser takes or refuses.
    func message(describing: (CommandSpec) -> CommandSpec) -> String {
        switch self {
        case let .help(spec, isHelpSubcommand):
            HelpFormatter.helpMessage(for: describing(spec), isHelpSubcommand: isHelpSubcommand)
        case .version(let text):
            text
        case .failure(let message):
            message
        }
    }
}

/// Accumulated token scan state for the synthetic `help` subcommand.
private struct HelpScanState {
    var targetNames: [String] = []
    var sawVersion = false
    var firstUnknown: String?
    var afterTerminator = false
}

/// Accumulated token scan state for a group command (with subcommands).
private struct GroupScanState {
    var positionals: [String] = []
    var unknownOptions: [String] = []
    var sawHelp = false
    var sawVersion = false
    var afterTerminator = false
}

/// Top-level command-line parser handling subcommand dispatch and the synthetic `help` subcommand.
enum CommandParser {
    static func parseAsRoot(
        _ rootType: any ParsableCommand.Type,
        arguments: [String]
    ) throws -> any ParsableCommand {
        let rootSpec = CommandReflection.commandSpec(for: rootType)
        try validateSyntaxBeforeDispatch(arguments, rootSpec: rootSpec)
        if arguments.first == "help" {
            try handleHelpSubcommand(rootSpec: rootSpec, arguments: Array(arguments.dropFirst()))
        }
        return try dispatch(commandType: rootType, spec: rootSpec, arguments: arguments)
    }

    static func isOptionToken(_ token: String) -> Bool {
        token.hasPrefix("-") && token.count > 1 && token != "--"
    }

    /// With `=`, only the exact names `-h` and `--help` are help; without `=`, combined short flags
    /// containing `h` (such as `-hx` or `-help`) also count.
    static func isHelpFlag(token: String) -> Bool {
        let hasEquals = token.contains("=")
        let rawName = splitOptionToken(token).name
        if rawName == "--help" || rawName == "-h" { return true }
        if !hasEquals, rawName.hasPrefix("-"), !rawName.hasPrefix("--") {
            return rawName.dropFirst().contains("h")
        }
        return false
    }

    /// Splits `token` on the first `=`. For `--name=` with an empty value, returns `nil` as inline
    /// value so it behaves identically to `--name`, matching ArgumentParser's `SplitArguments`.
    static func splitOptionToken(_ token: String) -> (name: String, inlineValue: String?) {
        guard let eqIndex = token.firstIndex(of: "=") else { return (token, nil) }
        let name = String(token[..<eqIndex])
        let value = String(token[token.index(after: eqIndex)...])
        if name.hasPrefix("--"), value.isEmpty {
            return (name, nil)
        }
        return (name, value)
    }

    static func unexpectedArgumentsError(_ extras: [String], spec: CommandSpec) -> String {
        if extras.count == 1, let single = extras.first {
            return HelpFormatter.errorMessage("Unexpected argument '\(single)'", spec: spec)
        }
        let quoted = extras.map { "'\($0)'" }.joined(separator: ", ")
        return HelpFormatter.errorMessage("\(extras.count) unexpected arguments: \(quoted)", spec: spec)
    }

    private static func validateSyntaxBeforeDispatch(_ arguments: [String], rootSpec: CommandSpec) throws {
        for token in arguments {
            if token == "--" { break }
            if token.hasPrefix("---") || token.hasPrefix("-=") {
                throw CLIOutcome.failure(HelpFormatter.errorMessage("Invalid option: \(token)", spec: rootSpec))
            }
        }
    }

    private static func handleHelpSubcommand(rootSpec: CommandSpec, arguments: [String]) throws -> Never {
        let helpSpec = HelpFormatter.helpSubcommandSpec(root: rootSpec)
        var state = HelpScanState()
        for token in arguments {
            if !state.afterTerminator, token == "--" {
                state.afterTerminator = true
                continue
            }
            if !state.afterTerminator, isOptionToken(token) {
                try classifyHelpOption(token, rootSpec: rootSpec, helpSpec: helpSpec, state: &state)
            } else {
                state.targetNames.append(token)
            }
        }
        if state.sawVersion { throw CLIOutcome.version(rootSpec.version) }
        if let unknown = state.firstUnknown {
            let msg = HelpFormatter.errorMessage(
                "Unknown option '\(unknown)'", spec: helpSpec, includeSeeHelp: false)
            throw CLIOutcome.failure(msg)
        }
        throw resolveHelpTarget(rootSpec: rootSpec, helpSpec: helpSpec, targetNames: state.targetNames)
    }

    private static func classifyHelpOption(
        _ token: String,
        rootSpec: CommandSpec,
        helpSpec: CommandSpec,
        state: inout HelpScanState
    ) throws {
        let (name, value) = splitOptionToken(token)
        if isExactHelpOption(name) {
            if let value {
                let text = "The option '\(name)' does not take any value, but '\(value)' was specified."
                throw CLIOutcome.failure(HelpFormatter.errorMessage(text, spec: helpSpec, includeSeeHelp: false))
            }
            return
        }
        if value == nil, let packed = packedHelpOptionResult(name) {
            if !packed.isEmpty, state.firstUnknown == nil {
                state.firstUnknown = packed
            }
            return
        }
        recordHelpOption(name, rootSpec: rootSpec, state: &state)
    }

    private static func isExactHelpOption(_ name: String) -> Bool {
        name == "-h" || name == "--help" || name == "-help"
    }

    private static func packedHelpOptionResult(_ name: String) -> String? {
        guard name.hasPrefix("-"), !name.hasPrefix("--") else { return nil }
        let letters = name.dropFirst()
        guard letters.contains("h") else { return nil }
        let remaining = letters.filter { $0 != "h" }
        return remaining.first.map { "-\($0)" } ?? ""
    }

    private static func recordHelpOption(_ name: String, rootSpec: CommandSpec, state: inout HelpScanState) {
        if name == "--version", !rootSpec.version.isEmpty {
            state.sawVersion = true
        } else if state.firstUnknown == nil {
            state.firstUnknown = name
        }
    }

    private static func resolveHelpTarget(
        rootSpec: CommandSpec,
        helpSpec: CommandSpec,
        targetNames: [String]
    ) -> CLIOutcome {
        if targetNames.first == "help" {
            return .help(helpSpec, isHelpSubcommand: true)
        }
        var current = rootSpec
        for name in targetNames {
            guard let child = current.subcommands.first(where: { $0.name == name }) else {
                break
            }
            current = child
        }
        return .help(current)
    }

    private static func dispatch(
        commandType: any ParsableCommand.Type,
        spec: CommandSpec,
        arguments: [String]
    ) throws -> any ParsableCommand {
        let subcommandTypes = commandType.configuration.subcommands
        if subcommandTypes.isEmpty {
            return try LeafParser.parse(commandType: commandType, spec: spec, arguments: arguments)
        }
        guard let first = arguments.first else {
            throw CLIOutcome.help(spec)
        }
        if !isOptionToken(first), first != "--",
           let match = matchSubcommand(name: first, types: subcommandTypes, specs: spec.subcommands) {
            return try dispatch(
                commandType: match.type,
                spec: match.spec,
                arguments: Array(arguments.dropFirst())
            )
        }
        try failGroupTokens(arguments, spec: spec)
    }

    private static func failGroupTokens(_ arguments: [String], spec: CommandSpec) throws -> Never {
        var state = GroupScanState()
        for token in arguments {
            if !state.afterTerminator, token == "--" {
                state.afterTerminator = true
                continue
            }
            if !state.afterTerminator, isOptionToken(token) {
                classifyGroupOption(token, spec: spec, state: &state)
            } else {
                state.positionals.append(token)
            }
        }
        if state.sawHelp { throw CLIOutcome.help(spec) }
        if state.sawVersion { throw CLIOutcome.version(spec.version) }
        if let unknown = state.unknownOptions.first {
            throw CLIOutcome.failure(HelpFormatter.errorMessage("Unknown option '\(unknown)'", spec: spec))
        }
        if state.positionals.isEmpty { throw CLIOutcome.help(spec) }
        throw CLIOutcome.failure(unexpectedArgumentsError(state.positionals, spec: spec))
    }

    private static func classifyGroupOption(_ token: String, spec: CommandSpec, state: inout GroupScanState) {
        if isHelpFlag(token: token) {
            state.sawHelp = true
            return
        }
        let name = splitOptionToken(token).name
        if name == "--version", !spec.version.isEmpty {
            state.sawVersion = true
            return
        }
        state.unknownOptions.append(name)
    }

    private static func matchSubcommand(
        name: String,
        types: [any ParsableCommand.Type],
        specs: [CommandSpec]
    ) -> (type: any ParsableCommand.Type, spec: CommandSpec)? {
        for index in types.indices where specs[index].name == name {
            return (types[index], specs[index])
        }
        return nil
    }
}

extension ParsableCommand {
    /// Renders the help message of this command from `commandSpec`.
    public static func helpMessage() -> String {
        HelpFormatter.helpMessage(for: Self.commandSpec)
    }

    /// Parses `arguments` (without the program name) starting at this root command.
    public static func parseAsRoot(_ arguments: [String]) throws -> any ParsableCommand {
        try CommandParser.parseAsRoot(Self.self, arguments: arguments)
    }

    /// Returns `.success` for help/version requests, or `.validationFailure` for parse errors.
    public static func exitCode(for error: any Error) -> ExitCode {
        if let outcome = error as? CLIOutcome {
            return outcome.exitCode
        }
        if let code = error as? ExitCode {
            return code
        }
        return .failure
    }

    /// Returns the formatted help, version, or error output for an error thrown by `parseAsRoot`. `describing`
    /// completes the texts of a help page. An error keeps the texts of the declaration.
    public static func fullMessage(for error: any Error,
                                   describing: (CommandSpec) -> CommandSpec = \.self) -> String {
        if let outcome = error as? CLIOutcome {
            return outcome.message(describing: describing)
        }
        return String(describing: error)
    }
}
