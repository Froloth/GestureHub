/// Help text and optional display value name for a CLI parameter.
public struct ArgumentHelp: ExpressibleByStringLiteral, Equatable, Sendable {
    public var abstract: String
    public var valueName: String?

    public init(_ abstract: String = "", valueName: String? = nil) {
        self.abstract = abstract
        self.valueName = valueName
    }

    public init(stringLiteral value: String) {
        self.abstract = value
        self.valueName = nil
    }
}

/// Option or flag name configuration.
public enum NameSpecification: Equatable, Sendable {
    case long
    case customLong(String)
}

/// How an `@Option` consumes its following token.
public enum SingleValueParsingStrategy: Equatable, Sendable {
    /// Rejects dash-prefixed tokens as missing values unless passed inline with `=`.
    case next
    /// Accepts the immediately following token unconditionally, including negative numbers.
    case unconditional
}

/// Scalar value types accepted by `@Option` and `@Argument`.
public protocol CLIValue: Sendable {
    static var cliValueType: ParameterValueType { get }
    static func parseCLIValue(_ raw: String) -> Self?
}

extension String: CLIValue {
    public static var cliValueType: ParameterValueType { .string }

    public static func parseCLIValue(_ raw: String) -> String? { raw }
}

extension Int: CLIValue {
    public static var cliValueType: ParameterValueType { .integer }

    public static func parseCLIValue(_ raw: String) -> Int? { Int(raw) }
}

extension Double: CLIValue {
    public static var cliValueType: ParameterValueType { .number }

    public static func parseCLIValue(_ raw: String) -> Double? { Double(raw) }
}

/// A mutually exclusive set of long flags derived from a string-backed enum.
public protocol EnumerableFlag: CaseIterable, RawRepresentable, Equatable, Sendable where RawValue == String {
    static func help(for value: Self) -> ArgumentHelp?
}

extension EnumerableFlag {
    public static func help(for value: Self) -> ArgumentHelp? {
        _ = value
        return nil
    }
}

/// Process exit code returned by `ParsableCommand.exitCode(for:)`.
public struct ExitCode: Error, Equatable, Sendable {
    public var rawValue: Int32

    public init(_ rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let success = Self(0)
    public static let failure = Self(1)
    public static let validationFailure = Self(64)
}

/// Static declaration of a command's name, help text, version, and subcommands.
public struct CommandConfiguration: Sendable {
    public var commandName: String?
    public var abstract: String
    public var discussion: String
    public var version: String
    public var subcommands: [any ParsableCommand.Type]

    public init(
        commandName: String? = nil,
        abstract: String = "",
        discussion: String = "",
        version: String = "",
        subcommands: [any ParsableCommand.Type] = []
    ) {
        self.commandName = commandName
        self.abstract = abstract
        self.discussion = discussion
        self.version = version
        self.subcommands = subcommands
    }
}

/// A group of CLI options, flags, and arguments that can be parsed or embedded with `@OptionGroup`.
public protocol ParsableArguments: SendableMetatype {
    init()
}

/// A command parsed by `HubCLI`.
public protocol ParsableCommand: ParsableArguments {
    static var configuration: CommandConfiguration { get }
    mutating func run() throws
}

extension ParsableCommand {
    public static var configuration: CommandConfiguration { CommandConfiguration() }

    public mutating func run() throws {
        if !Self.configuration.subcommands.isEmpty {
            throw CLIOutcome.help(Self.commandSpec)
        }
    }
}

/// An asynchronous command parsed by `HubCLI`.
public protocol AsyncParsableCommand: ParsableCommand {
    mutating func run() async throws
}

extension AsyncParsableCommand {
    public mutating func run() async throws {
        await Task.yield()
        if !Self.configuration.subcommands.isEmpty {
            throw CLIOutcome.help(Self.commandSpec)
        }
    }
}
