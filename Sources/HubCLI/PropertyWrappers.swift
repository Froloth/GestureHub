/// Declares a named `--option <value>` on a `ParsableCommand` or `ParsableArguments`.
@propertyWrapper
public struct Option<Value: Sendable>: Sendable, FieldReflectable {
    private var slot: ValueSlot<Value>
    private let nameSpec: NameSpecification
    private let parsing: SingleValueParsingStrategy
    private let help: ArgumentHelp?
    private let valueType: ParameterValueType
    private let isRequired: Bool
    private let isRepeatable: Bool
    private let defaultDescription: String?
    private let binderFactory: @Sendable (ValueSlot<Value>) -> any FieldBinder

    public var wrappedValue: Value {
        get {
            guard let value = slot.read() else {
                preconditionFailure("HubCLI @Option read before parsing")
            }
            return value
        }
        set {
            slot = ValueSlot(value: newValue)
        }
    }

    public init(
        name: NameSpecification = .long,
        parsing: SingleValueParsingStrategy = .next,
        help: ArgumentHelp? = nil
    ) where Value: CLIValue {
        self.slot = ValueSlot()
        self.nameSpec = name
        self.parsing = parsing
        self.help = help
        self.valueType = Value.cliValueType
        self.isRequired = true
        self.isRepeatable = false
        self.defaultDescription = nil
        self.binderFactory = { ScalarOptionBinder(slot: $0) }
    }

    public init<Wrapped: CLIValue>(
        name: NameSpecification = .long,
        parsing: SingleValueParsingStrategy = .next,
        help: ArgumentHelp? = nil
    ) where Value == Wrapped? {
        self.slot = ValueSlot(value: nil)
        self.nameSpec = name
        self.parsing = parsing
        self.help = help
        self.valueType = Wrapped.cliValueType
        self.isRequired = false
        self.isRepeatable = false
        self.defaultDescription = nil
        self.binderFactory = { OptionalScalarBinder(slot: $0) }
    }

    public init<Element: CLIValue>(
        wrappedValue: Value,
        name: NameSpecification = .long,
        parsing: SingleValueParsingStrategy = .next,
        help: ArgumentHelp? = nil
    ) where Value == [Element] {
        self.slot = ValueSlot(value: wrappedValue)
        self.nameSpec = name
        self.parsing = parsing
        self.help = help
        self.valueType = .stringList
        self.isRequired = false
        self.isRepeatable = true
        self.defaultDescription = "[]"
        self.binderFactory = { ArrayOptionBinder(slot: $0, isRequired: false) }
    }

    func makeBoundField(propertyName: String) -> BoundField {
        let longName = CLIIdentifier.optionLongName(propertyName: propertyName, specification: nameSpec)
        let valueName = help?.valueName ?? longName
        let optionSpec = OptionSpec(
            longName: longName, valueName: valueName, parsing: parsing, isRepeatable: isRepeatable)
        var spec = ParameterSpec(
            propertyName: propertyName,
            kind: .option(optionSpec),
            valueType: valueType,
            help: help?.abstract ?? ""
        )
        spec.isRequired = isRequired
        spec.defaultValue = defaultDescription
        return BoundField(spec: spec, binder: binderFactory(slot))
    }
}

/// Declares a boolean `--flag` or mutually exclusive `EnumerableFlag` on a command or option group.
@propertyWrapper
public struct Flag<Value: Sendable>: Sendable, FieldReflectable {
    private var slot: ValueSlot<Value>
    private let nameSpec: NameSpecification
    private let help: ArgumentHelp?
    private let enumCases: [EnumerableFlagCase]?
    private let defaultDescription: String?
    private let binderFactory: @Sendable (ValueSlot<Value>) -> any FieldBinder

    public var wrappedValue: Value {
        get {
            guard let value = slot.read() else {
                preconditionFailure("HubCLI @Flag read before parsing")
            }
            return value
        }
        set {
            slot = ValueSlot(value: newValue)
        }
    }

    public init<EnumType: EnumerableFlag>(
        help: ArgumentHelp? = nil
    ) where Value == EnumType? {
        self.slot = ValueSlot(value: nil)
        self.nameSpec = .long
        self.help = help
        var builtCases: [EnumerableFlagCase] = []
        var byFlag: [String: EnumType] = [:]
        var byRaw: [String: String] = [:]
        for item in EnumType.allCases {
            let flagName = CLIIdentifier.kebabCase(item.rawValue)
            let caseHelp = EnumType.help(for: item)?.abstract ?? ""
            builtCases.append(EnumerableFlagCase(rawValue: item.rawValue, flagName: flagName, help: caseHelp))
            byFlag[flagName] = item
            byRaw[item.rawValue] = flagName
        }
        self.enumCases = builtCases
        self.defaultDescription = nil
        let casesMap = byFlag
        let namesMap = byRaw
        self.binderFactory = { EnumerableFlagBinder(slot: $0, casesByFlag: casesMap, flagByCase: namesMap) }
    }

    func makeBoundField(propertyName: String) -> BoundField {
        if let enumCases {
            let spec = ParameterSpec(
                propertyName: propertyName,
                kind: .enumerableFlag(cases: enumCases),
                valueType: .choice,
                help: help?.abstract ?? ""
            )
            return BoundField(spec: spec, binder: binderFactory(slot))
        }
        let longName = CLIIdentifier.optionLongName(propertyName: propertyName, specification: nameSpec)
        var spec = ParameterSpec(
            propertyName: propertyName,
            kind: .flag(longName: longName),
            valueType: .boolean,
            help: help?.abstract ?? ""
        )
        spec.defaultValue = defaultDescription
        return BoundField(spec: spec, binder: binderFactory(slot))
    }
}

extension Flag where Value == Bool {
    public init(
        wrappedValue: Bool = false,
        name: NameSpecification = .long,
        help: ArgumentHelp? = nil
    ) {
        self.slot = ValueSlot(value: wrappedValue)
        self.nameSpec = name
        self.help = help
        self.enumCases = nil
        self.defaultDescription = wrappedValue ? "true" : "false"
        self.binderFactory = { BoolFlagBinder(slot: $0) }
    }
}

/// Declares a positional argument on a `ParsableCommand` or `ParsableArguments`.
@propertyWrapper
public struct Argument<Value: Sendable>: Sendable, FieldReflectable {
    private var slot: ValueSlot<Value>
    private let help: ArgumentHelp?
    private let valueType: ParameterValueType
    private let isRequired: Bool
    private let isVariadic: Bool
    private let binderFactory: @Sendable (ValueSlot<Value>) -> any FieldBinder

    public var wrappedValue: Value {
        get {
            guard let value = slot.read() else {
                preconditionFailure("HubCLI @Argument read before parsing")
            }
            return value
        }
        set {
            slot = ValueSlot(value: newValue)
        }
    }

    public init(help: ArgumentHelp? = nil) where Value: CLIValue {
        self.slot = ValueSlot()
        self.help = help
        self.valueType = Value.cliValueType
        self.isRequired = true
        self.isVariadic = false
        self.binderFactory = { ScalarOptionBinder(slot: $0) }
    }

    public init<Wrapped: CLIValue>(help: ArgumentHelp? = nil) where Value == Wrapped? {
        self.slot = ValueSlot(value: nil)
        self.help = help
        self.valueType = Wrapped.cliValueType
        self.isRequired = false
        self.isVariadic = false
        self.binderFactory = { OptionalScalarBinder(slot: $0) }
    }

    public init<Element: CLIValue>(help: ArgumentHelp? = nil) where Value == [Element] {
        self.slot = ValueSlot(value: [])
        self.help = help
        self.valueType = .stringList
        self.isRequired = true
        self.isVariadic = true
        self.binderFactory = { ArrayOptionBinder(slot: $0, isRequired: true) }
    }

    func makeBoundField(propertyName: String) -> BoundField {
        let valueName = help?.valueName ?? CLIIdentifier.kebabCase(propertyName)
        var spec = ParameterSpec(
            propertyName: propertyName,
            kind: .argument(valueName: valueName, isVariadic: isVariadic),
            valueType: valueType,
            help: help?.abstract ?? ""
        )
        spec.isRequired = isRequired
        return BoundField(spec: spec, binder: binderFactory(slot))
    }
}

/// Embeds a reusable `ParsableArguments` group into a command.
@propertyWrapper
public struct OptionGroup<Value: ParsableArguments>: OptionGroupReflectable {
    public var wrappedValue: Value

    public init() {
        self.wrappedValue = Value()
    }

    func collectBoundFields() -> [BoundField] {
        CommandReflection.boundFields(of: wrappedValue)
    }
}

extension OptionGroup: Sendable where Value: Sendable {}
