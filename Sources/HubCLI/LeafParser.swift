/// Parsed command-line token scan state for a leaf command.
private struct LeafScanState {
    var positionals: [String] = []
    var unknownOptions: [String] = []
    var sawHelp = false
    var sawVersion = false
    var afterTerminator = false
}

/// Metadata needed to parse one named option value.
private struct OptionRequest {
    let field: BoundField
    let label: String
    let parsing: SingleValueParsingStrategy
    let inlineValue: String?
}

/// Lookup entry for a declared long option or flag on a leaf command.
private enum OptionEntry {
    case option(BoundField, OptionSpec)
    case boolFlag(BoundField, longName: String)
    case enumFlag(BoundField, flagName: String)
}

/// Option parsing context for a single leaf command invocation.
private struct LeafContext {
    let spec: CommandSpec
    let fields: [BoundField]
    let table: [String: OptionEntry]
    let arguments: [String]
}

/// Tokenizes and binds options, flags, and positional arguments for a leaf `ParsableCommand`.
enum LeafParser {
    static func parse(
        commandType: any ParsableCommand.Type,
        spec: CommandSpec,
        arguments: [String]
    ) throws -> any ParsableCommand {
        let instance = commandType.init()
        let fields = CommandReflection.boundFields(of: instance)
        let context = LeafContext(spec: spec, fields: fields, table: buildOptionTable(fields), arguments: arguments)
        let scan = try scanTokens(in: context)
        let remainingPositionals = try bindPositionals(scan, fields: fields, spec: spec)
        try throwBuiltInIfRequested(scan, spec: spec)
        try verifyRequiredOptions(fields, spec: spec)
        if let unknown = scan.unknownOptions.first {
            throw unknownOptionError(unknown, fields: fields, spec: spec)
        }
        if !remainingPositionals.isEmpty {
            throw CLIOutcome.failure(CommandParser.unexpectedArgumentsError(remainingPositionals, spec: spec))
        }
        return instance
    }

    private static func throwBuiltInIfRequested(_ scan: LeafScanState, spec: CommandSpec) throws {
        if scan.sawHelp { throw CLIOutcome.help(spec) }
        if scan.sawVersion { throw CLIOutcome.version(spec.version) }
    }

    private static func buildOptionTable(_ fields: [BoundField]) -> [String: OptionEntry] {
        var table: [String: OptionEntry] = [:]
        for field in fields {
            switch field.spec.kind {
            case .argument:
                break
            case .option(let option):
                table[option.longName] = .option(field, option)
            case .flag(let longName):
                table[longName] = .boolFlag(field, longName: longName)
            case .enumerableFlag(let cases):
                for item in cases {
                    table[item.flagName] = .enumFlag(field, flagName: item.flagName)
                }
            }
        }
        return table
    }

    private static func scanTokens(in context: LeafContext) throws -> LeafScanState {
        var state = LeafScanState()
        var index = 0
        while index < context.arguments.count {
            let token = context.arguments[index]
            if !state.afterTerminator, token == "--" {
                state.afterTerminator = true
                index += 1
                continue
            }
            if state.afterTerminator || !CommandParser.isOptionToken(token) {
                state.positionals.append(token)
                index += 1
                continue
            }
            index = try consumeOptionToken(at: index, in: context, state: &state)
        }
        return state
    }

    private static func consumeOptionToken(
        at index: Int,
        in context: LeafContext,
        state: inout LeafScanState
    ) throws -> Int {
        let token = context.arguments[index]
        if CommandParser.isHelpFlag(token: token) {
            state.sawHelp = true
            return index + 1
        }
        let (rawName, inlineValue) = CommandParser.splitOptionToken(token)
        if rawName.hasPrefix("--") {
            let longName = String(rawName.dropFirst(2))
            if let entry = context.table[longName] {
                return try applyOptionEntry(entry, inlineValue: inlineValue, at: index, in: context)
            }
            if longName == "version", !context.spec.version.isEmpty {
                state.sawVersion = true
                return index + 1
            }
        }
        state.unknownOptions.append(rawName)
        return index + 1
    }

    private static func applyOptionEntry(
        _ entry: OptionEntry,
        inlineValue: String?,
        at index: Int,
        in context: LeafContext
    ) throws -> Int {
        switch entry {
        case let .boolFlag(field, longName):
            try rejectFlagValue(inlineValue, longName: longName, spec: context.spec)
            _ = field.binder.applyFlag(flagName: longName)
            return index + 1
        case let .enumFlag(field, flagName):
            try rejectFlagValue(inlineValue, longName: flagName, spec: context.spec)
            if case .conflictingFlag(let previous) = field.binder.applyFlag(flagName: flagName) {
                let text = "Value to be set with flag '--\(flagName)' had already been set with flag '--\(previous)'"
                throw CLIOutcome.failure(HelpFormatter.errorMessage(text, spec: context.spec))
            }
            return index + 1
        case let .option(field, option):
            let label = "--\(option.longName) <\(option.valueName)>"
            let request = OptionRequest(
                field: field, label: label, parsing: option.parsing, inlineValue: inlineValue)
            return try applyOptionValue(request, at: index, in: context)
        }
    }

    private static func rejectFlagValue(_ inlineValue: String?, longName: String, spec: CommandSpec) throws {
        guard let inlineValue else { return }
        let text = "The option '--\(longName)' does not take any value, but '\(inlineValue)' was specified."
        throw CLIOutcome.failure(HelpFormatter.errorMessage(text, spec: spec))
    }

    private static func applyOptionValue(
        _ request: OptionRequest,
        at index: Int,
        in context: LeafContext
    ) throws -> Int {
        let helpLine = HelpFormatter.parameterHelpLine(label: request.label, help: request.field.spec.help)
        let (rawValue, nextIndex) = try readOptionValue(request, helpLine: helpLine, at: index, in: context)
        guard request.field.binder.applyScalar(rawValue) == .applied else {
            let text = "The value '\(rawValue)' is invalid for '\(request.label)'"
            throw CLIOutcome.failure(HelpFormatter.errorMessage(text, helpLine: helpLine, spec: context.spec))
        }
        return nextIndex
    }

    private static func readOptionValue(
        _ request: OptionRequest,
        helpLine: String?,
        at index: Int,
        in context: LeafContext
    ) throws -> (String, Int) {
        if let inlineValue = request.inlineValue {
            return (inlineValue, index + 1)
        }
        let missing = HelpFormatter.errorMessage(
            "Missing value for '\(request.label)'", helpLine: helpLine, spec: context.spec)
        guard index + 1 < context.arguments.count else { throw CLIOutcome.failure(missing) }
        let candidate = context.arguments[index + 1]
        if request.parsing == .next, CommandParser.isOptionToken(candidate) || candidate == "--" {
            throw CLIOutcome.failure(missing)
        }
        return (candidate, index + 2)
    }

    private static func bindPositionals(
        _ scan: LeafScanState,
        fields: [BoundField],
        spec: CommandSpec
    ) throws -> [String] {
        var cursor = 0
        for field in fields {
            guard case .argument = field.spec.kind else { continue }
            cursor = try bindOneArgument(field, scan: scan, cursor: cursor, spec: spec)
        }
        return Array(scan.positionals.dropFirst(cursor))
    }

    private static func bindOneArgument(
        _ field: BoundField,
        scan: LeafScanState,
        cursor: Int,
        spec: CommandSpec
    ) throws -> Int {
        guard case let .argument(valueName, isVariadic) = field.spec.kind else { return cursor }
        let label = "<\(valueName)>"
        let helpLine = HelpFormatter.parameterHelpLine(label: label, help: field.spec.help)
        if cursor >= scan.positionals.count {
            if field.spec.isRequired {
                try throwBuiltInIfRequested(scan, spec: spec)
                let suffix = isVariadic ? " ..." : ""
                let text = "Missing expected argument '\(label)\(suffix)'"
                throw CLIOutcome.failure(HelpFormatter.errorMessage(text, helpLine: helpLine, spec: spec))
            }
            return cursor
        }
        let end = isVariadic ? scan.positionals.count : cursor + 1
        for posIndex in cursor..<end {
            let raw = scan.positionals[posIndex]
            guard field.binder.applyScalar(raw) == .applied else {
                let text = "The value '\(raw)' is invalid for '\(label)'"
                throw CLIOutcome.failure(HelpFormatter.errorMessage(text, helpLine: helpLine, spec: spec))
            }
        }
        return end
    }

    private static func verifyRequiredOptions(_ fields: [BoundField], spec: CommandSpec) throws {
        for field in fields where field.spec.isRequired {
            guard case .option(let option) = field.spec.kind else { continue }
            if !field.binder.isSet() {
                let label = "--\(option.longName) <\(option.valueName)>"
                let helpLine = HelpFormatter.parameterHelpLine(label: label, help: field.spec.help)
                let text = "Missing expected argument '\(label)'"
                throw CLIOutcome.failure(HelpFormatter.errorMessage(text, helpLine: helpLine, spec: spec))
            }
        }
    }

    private static func unknownOptionError(_ unknown: String, fields: [BoundField], spec: CommandSpec) -> CLIOutcome {
        var names: [String] = []
        for field in fields {
            switch field.spec.kind {
            case .argument:
                break
            case .option(let option):
                names.append(option.longName)
            case .flag(let longName):
                names.append(longName)
            case .enumerableFlag(let cases):
                names.append(contentsOf: cases.map(\.flagName))
            }
        }
        var message = "Unknown option '\(unknown)'"
        if let suggestion = EditDistance.nearestOption(to: unknown, candidates: names) {
            message += ". Did you mean '\(suggestion)'?"
        }
        return .failure(HelpFormatter.errorMessage(message, spec: spec))
    }
}
