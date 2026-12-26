import Synchronization

/// Stored value state inside a thread-safe property-wrapper slot.
enum ValueSlotState<Value: Sendable>: Sendable {
    case unset
    case value(Value)
}

/// Reference box backing a property wrapper so `Mirror` reflection can bind parsed values into a command instance.
final class ValueSlot<Value: Sendable>: Sendable {
    private let state: Mutex<ValueSlotState<Value>>

    init() {
        self.state = Mutex(.unset)
    }

    init(value: Value) {
        self.state = Mutex(.value(value))
    }

    func read() -> Value? {
        state.withLock { current in
            switch current {
            case .unset:
                nil
            case .value(let stored):
                stored
            }
        }
    }

    func write(_ newValue: Value) {
        state.withLock { $0 = .value(newValue) }
    }
}

/// Result of attempting to apply one parsed token to a field binder.
enum BindResult: Equatable {
    case applied
    case invalidValue
    case conflictingFlag(previousFlag: String)
}

/// Internal protocol implemented by property-wrapper binders to write parsed values into `ValueSlot`.
protocol FieldBinder {
    func applyScalar(_ raw: String) -> BindResult
    func applyFlag(flagName: String) -> BindResult
    func isSet() -> Bool
}

/// A reflected parameter specification paired with its live field binder.
struct BoundField {
    var spec: ParameterSpec
    var binder: any FieldBinder
}

/// Internal protocol for property wrappers that contribute one `BoundField`.
protocol FieldReflectable {
    func makeBoundField(propertyName: String) -> BoundField
}

/// Internal protocol for `@OptionGroup` wrappers that contribute nested fields.
protocol OptionGroupReflectable {
    func collectBoundFields() -> [BoundField]
}

struct ScalarOptionBinder<Value: CLIValue>: FieldBinder {
    let slot: ValueSlot<Value>

    func applyScalar(_ raw: String) -> BindResult {
        guard let parsed = Value.parseCLIValue(raw) else { return .invalidValue }
        slot.write(parsed)
        return .applied
    }

    func applyFlag(flagName: String) -> BindResult {
        _ = flagName
        return .invalidValue
    }

    func isSet() -> Bool { slot.read() != nil }
}

struct OptionalScalarBinder<Value: CLIValue>: FieldBinder {
    let slot: ValueSlot<Value?>

    func applyScalar(_ raw: String) -> BindResult {
        guard let parsed = Value.parseCLIValue(raw) else { return .invalidValue }
        slot.write(parsed)
        return .applied
    }

    func applyFlag(flagName: String) -> BindResult {
        _ = flagName
        return .invalidValue
    }

    func isSet() -> Bool { true }
}

struct ArrayOptionBinder<Element: CLIValue>: FieldBinder {
    let slot: ValueSlot<[Element]>
    let isRequired: Bool

    func applyScalar(_ raw: String) -> BindResult {
        guard let parsed = Element.parseCLIValue(raw) else { return .invalidValue }
        var items = slot.read() ?? []
        items.append(parsed)
        slot.write(items)
        return .applied
    }

    func applyFlag(flagName: String) -> BindResult {
        _ = flagName
        return .invalidValue
    }

    func isSet() -> Bool {
        if !isRequired { return true }
        return !(slot.read() ?? []).isEmpty
    }
}

struct BoolFlagBinder: FieldBinder {
    let slot: ValueSlot<Bool>

    func applyScalar(_ raw: String) -> BindResult {
        _ = raw
        return .invalidValue
    }

    func applyFlag(flagName: String) -> BindResult {
        _ = flagName
        slot.write(true)
        return .applied
    }

    func isSet() -> Bool { true }
}

struct EnumerableFlagBinder<EnumType: EnumerableFlag>: FieldBinder {
    let slot: ValueSlot<EnumType?>
    let casesByFlag: [String: EnumType]
    let flagByCase: [String: String]

    func applyScalar(_ raw: String) -> BindResult {
        _ = raw
        return .invalidValue
    }

    func applyFlag(flagName: String) -> BindResult {
        guard let matched = casesByFlag[flagName] else { return .invalidValue }
        if let wrapped = slot.read(), let existing = wrapped {
            if existing == matched { return .applied }
            let previous = flagByCase[existing.rawValue] ?? CLIIdentifier.kebabCase(existing.rawValue)
            return .conflictingFlag(previousFlag: previous)
        }
        slot.write(matched)
        return .applied
    }

    func isSet() -> Bool { true }
}
