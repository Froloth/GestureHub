import AutomatedChromeCLI
import Foundation
import HubCLI
import Testing

/// Freeze the declared inputs independently of both the generated manual and the wire-method catalog.
private func declared(_ command: CommandSpec) -> [String] {
    if !command.subcommands.isEmpty { return command.subcommands.flatMap(declared) }
    let fields = command.parameters.map { field in
        let name = field.propertyName
        let form: String = switch field.kind {
        case let .argument(word, many): "<\(word)>" + (many ? "..." : "")
        case .option(let option): "--" + option.longName + (option.isRepeatable ? "..." : "")
        case .flag(let flag): "--" + flag + "!"
        case .enumerableFlag(let cases): cases.map { "--" + $0.flagName }.joined(separator: "|")
        }
        let value = field.isRequired ? "*" : field.defaultValue.map { "=" + $0 } ?? ""
        return "\(name):\(form):\(field.valueType.rawValue)\(value)"
    }
    return [([command.path.joined(separator: " ")] + fields).joined(separator: "\t")]
}

@Test func browserDeclaredCommands() throws {
    let text = declared(AutomatedChromeCLI.commandSpec).sorted().joined(separator: "\n") + "\n"
    if let dir = ProcessInfo.processInfo.environment["RECORD_5B"] {
        try text.write(toFile: dir + "/5b-commands.tsv", atomically: true, encoding: .utf8)
    } else {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../scripts/checks/5b-commands.tsv")
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
    }
}
