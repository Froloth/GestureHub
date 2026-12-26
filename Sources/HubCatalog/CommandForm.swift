/// How a command takes a parameter. A parameter without a form is not available there.
public enum CommandForm: Sendable, Equatable {
    case option(String)
    /// An option without a value. It stands for true, or for the named value. `saying`: what the flag does. Without it
    /// help takes the text of the parameter, so only a flag for true may leave it out.
    case flag(String, is: Constant = true, saying: String = "")
    /// One value of an option that takes several, such as `--at x y`.
    case part(String, Int)
    /// In the order of the entry. The text names it in the usage line.
    case argument(String)
    /// `on` or `off` as an argument.
    case onOff(String)
    /// All words that are left, as a list.
    case rest(String)
    /// All words that are left, as one text. A word with a dash is text too, unless the command declares that option.
    case text(String)
    /// The fields of this object have their own forms.
    case inside

    var optionName: String? {
        switch self {
        case .option(let name), .flag(let name, _, _), .part(let name, _): name
        case .argument, .onOff, .rest, .text, .inside: nil
        }
    }

    var isFlag: Bool { if case .flag = self { true } else { false } }

    /// Whether it is a flag for this value.
    func sets(_ value: Constant) -> Bool { if case .flag(_, value, _) = self { true } else { false } }

    /// How many words after the option belong to it, as far as this form knows: the second part is there for two.
    var count: Int {
        switch self {
        case .option: 1
        case .part(_, let index): index + 1
        default: 0
        }
    }

    var usage: String {
        switch self {
        case .option(let name): "\(name) <value>"
        case .flag(let name, _, _): name
        case let .part(name, index): index == 0 ? "\(name) <value>" : "\(name), value \(index + 1)"
        case .argument(let name): "<\(name)>"
        case .onOff(let name): "<\(name): on|off>"
        case .rest(let name): "<\(name)>..."
        case .text(let name): "<\(name)...>"
        case .inside: ""
        }
    }
}
