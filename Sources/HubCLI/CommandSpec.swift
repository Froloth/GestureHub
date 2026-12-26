/// The scalar or collection type of a CLI parameter, for catalog inspection.
public enum ParameterValueType: String, Equatable, Sendable {
    case string
    case integer
    case number
    case boolean
    case stringList
    case choice
}

/// One flag case of an `EnumerableFlag` parameter.
public struct EnumerableFlagCase: Equatable, Sendable {
    public var rawValue: String
    public var flagName: String
    public var help: String

    public init(rawValue: String, flagName: String, help: String) {
        self.rawValue = rawValue
        self.flagName = flagName
        self.help = help
    }
}

/// Metadata for a named `--option <value>` parameter.
public struct OptionSpec: Equatable, Sendable {
    public var longName: String
    public var valueName: String
    public var parsing: SingleValueParsingStrategy
    public var isRepeatable: Bool

    public init(
        longName: String,
        valueName: String,
        parsing: SingleValueParsingStrategy = .next,
        isRepeatable: Bool = false
    ) {
        self.longName = longName
        self.valueName = valueName
        self.parsing = parsing
        self.isRepeatable = isRepeatable
    }
}

/// Structural kind of a declared CLI parameter.
public enum ParameterKind: Equatable, Sendable {
    case argument(valueName: String, isVariadic: Bool)
    case option(OptionSpec)
    case flag(longName: String)
    case enumerableFlag(cases: [EnumerableFlagCase])
}

/// Metadata for a single positional argument, option, or flag.
public struct ParameterSpec: Equatable, Sendable {
    public var propertyName: String
    public var kind: ParameterKind
    public var valueType: ParameterValueType
    public var isRequired = false
    public var defaultValue: String?
    public var help: String

    public init(
        propertyName: String,
        kind: ParameterKind,
        valueType: ParameterValueType,
        help: String = ""
    ) {
        self.propertyName = propertyName
        self.kind = kind
        self.valueType = valueType
        self.help = help
    }
}

/// Complete declarative specification of a command and its subcommands.
/// Help text is rendered directly from this value, and later stages compare it with the catalog.
public struct CommandSpec: Equatable, Sendable {
    public var name: String
    public var path: [String]
    public var abstract: String
    public var discussion: String
    public var version: String
    public var parameters: [ParameterSpec] = []
    public var subcommands: [Self] = []

    public init(
        name: String,
        path: [String],
        abstract: String = "",
        discussion: String = "",
        version: String = ""
    ) {
        self.name = name
        self.path = path
        self.abstract = abstract
        self.discussion = discussion
        self.version = version
    }
}

/// Identifier formatting helpers matching ArgumentParser's kebab-case rules.
enum CLIIdentifier {
    /// Converts Swift camelCase identifiers (such as `timeoutMs` or `sha256`) to kebab-case.
    static func kebabCase(_ raw: String) -> String {
        let chars = Array(raw)
        var result = ""
        for index in chars.indices {
            let char = chars[index]
            if char.isUppercase {
                if shouldInsertHyphen(at: index, in: chars) {
                    result.append("-")
                }
                result.append(char.lowercased())
            } else {
                result.append(char)
            }
        }
        return result
    }

    private static func shouldInsertHyphen(at index: Int, in chars: [Character]) -> Bool {
        guard index > 0 else { return false }
        let previous = chars[index - 1]
        if previous.isLowercase || previous.isNumber { return true }
        return previous.isUppercase && index + 1 < chars.count && chars[index + 1].isLowercase
    }

    static func resolvedName(for type: any ParsableCommand.Type) -> String {
        if let explicit = type.configuration.commandName, !explicit.isEmpty {
            return explicit
        }
        return kebabCase(String(describing: type))
    }

    static func optionLongName(propertyName: String, specification: NameSpecification) -> String {
        switch specification {
        case .long:
            kebabCase(propertyName)
        case .customLong(let custom):
            custom
        }
    }
}
