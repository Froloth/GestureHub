import Foundation

/// Where `browserctl` sends its command-line words (BH-7.4b, option A).
///
/// - `browserctl browser <action>` and the `--batch` / leading `--engine` / `--backend` / `--browser` forms run the `browser`
///   tool. Its errors exit 1, usage errors exit 64.
/// - Every other word is an automated Chrome command at the top level, with exit codes 2–10.
/// - Words that mix the two forms are refused with a hint to the right one.
public enum CommandLineRoute: Equatable {
    case help
    /// The page of one command, given by its words, or `--all`.
    case page([String])
    case daemon
    case status
    case mcp
    /// Words for the `browser` tool (`browser` itself removed), including the `--batch` forms.
    case browser([String])
    /// Words for the automated Chrome commands.
    case automatedChrome([String])
    /// A refused call: the message and its exit status.
    case usage(String, status: Int32)

    /// The `browser` tool actions that have no top-level command of the same name.
    public static let browserOnlyActions: Set<String> = [
        "tabs", "navigate", "select_tab", "close_tab", "page", "key", "js", "response_body", "cookies", "quit",
    ]

    public static func resolve(_ words: [String]) -> CommandLineRoute {
        guard let first = words.first else { return .help }
        if let named = pageRequest(words) { return .page(named) }
        switch first {
        case "--help", "-h": return .help
        case "help" where words.count == 1: return .help
        case "daemon" where words.count == 1: return .daemon
        case "status" where words.count == 1: return .status
        case "mcp" where words.count == 1: return .mcp
        case "--batch", "--engine", "--backend", "--browser": return browserRoute(words)
        case "browser": return browserRoute(Array(words.dropFirst()))
        default: break
        }
        if browserOnlyActions.contains(first) {
            return .usage(
                "\(first) is a browser tool action: run `browserctl browser \(words.joined(separator: " "))`.",
                status: 2)
        }
        // A question for help is never answered with a hint.
        let asksHelp = words.contains("--help") || words.contains("-h")
        if !asksHelp, ["click", "fill"].contains(first), let target = positionals(Array(words.dropFirst())).first,
           Int(target) != nil {
            return .usage(
                "Element numbers come from `browserctl browser page`; "
                    + "run `browserctl browser \(words.filter { $0 != "--json" }.joined(separator: " "))`, "
                    + "or use an @eN ref from `browserctl snapshot`.",
                status: 2)
        }
        return .automatedChrome(words)
    }

    private static func browserRoute(_ words: [String]) -> CommandLineRoute {
        if words.isEmpty { return .help }
        if words.contains("--help") || words.contains("-h") {
            if words.contains("--batch") { return .page(["--batch"]) }
            let plain = positionals(words)
            return plain.isEmpty ? .help : .page(["browser"] + plain)
        }
        let plain = positionals(words)
        if let action = plain.first, ["click", "fill"].contains(action),
           let target = plain.dropFirst().first, target.hasPrefix("@") {
            let command = withoutSelectors(words).joined(separator: " ")
            return .usage(
                "\(target) is a ref from `browserctl snapshot`: run `browserctl \(command)`, "
                    + "or use the element number from `browserctl browser page`.",
                status: 64)
        }
        return .browser(words)
    }

    /// The commands of the hub itself, whose words no parser of the automation commands knows.
    private static let own: Set<String> = ["status", "mcp", "--batch", "--native-host"]

    private static func pageRequest(_ words: [String]) -> [String]? {
        if ["--help --all", "--all --help", "help --all"].contains(words.joined(separator: " ")) { return ["--all"] }
        let isFlag = ["--help", "-h"].contains(words.last ?? "")
        if words.count == 2, isFlag, own.contains(words[0]) { return [words[0]] }
        if words.count == 3, isFlag, words[0] == "remote" { return Array(words.prefix(2)) }
        // `help help`, `--version` with another word, and the automation commands belong to their own parser.
        if words.count > 1, words[0] == "help", own.union(["browser", "remote", "portal"]).contains(words[1]) {
            return Array(words.dropFirst())
        }
        return nil
    }

    /// The words without the choice of an engine, which the automation commands do not have.
    private static func withoutSelectors(_ words: [String]) -> [String] {
        var left: [String] = [], rest = words[...]
        while let word = rest.popFirst() {
            if ["--engine", "--backend", "--browser"].contains(word) { _ = rest.popFirst() } else { left.append(word) }
        }
        return left
    }

    /// The words that are neither an option nor an option's value.
    private static func positionals(_ words: [String]) -> [String] {
        var found: [String] = [], index = words.startIndex
        while index < words.endIndex {
            let word = words[index]
            if word.hasPrefix("--") {
                index += word.contains("=") || ["--read", "--json", "--help"].contains(word) ? 1 : 2
                continue
            }
            if word != "-h" { found.append(word) }
            index += 1
        }
        return found
    }
}
