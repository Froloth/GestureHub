import Darwin
import Foundation

/// Renders help screens, usage lines, and diagnostic messages strictly from `CommandSpec`.
enum HelpFormatter {
    private static let defaultScreenWidth = 80
    private static let labelColumnWidth = 26
    private static let collapsedOptionLimit = 12

    static func currentScreenWidth() -> Int {
        if let raw = ProcessInfo.processInfo.environment["COLUMNS"],
           let parsed = Int(raw), parsed > 0 {
            return parsed
        }
        var window = winsize()
        if ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &window) == 0, window.ws_col > 0 {
            return Int(window.ws_col)
        }
        return Self.defaultScreenWidth
    }

    static func helpMessage(
        for spec: CommandSpec,
        isHelpSubcommand: Bool = false,
        screenWidth: Int? = nil
    ) -> String {
        let width = screenWidth ?? currentScreenWidth()
        var sections: [String] = []
        if let intro = formatIntro(spec, width: width) {
            sections.append(intro)
        }
        sections.append("USAGE: \(usage(for: spec))")
        if let argumentsSection = formatArguments(spec.parameters, width: width) {
            sections.append(argumentsSection)
        }
        sections.append(formatOptions(spec, isHelpSubcommand: isHelpSubcommand, width: width))
        if let subcommandsSection = formatSubcommands(spec, width: width) {
            sections.append(subcommandsSection)
        }
        let joined = sections.joined(separator: "\n\n")
        return spec.subcommands.isEmpty ? joined + "\n" : joined
    }

    static func helpSubcommandSpec(root: CommandSpec) -> CommandSpec {
        var subArg = ParameterSpec(
            propertyName: "subcommands",
            kind: .argument(valueName: "subcommands", isVariadic: true),
            valueType: .stringList
        )
        subArg.defaultValue = "[]"
        var spec = CommandSpec(
            name: "help",
            path: [root.name, "help"],
            abstract: "Show subcommand help information.",
            version: root.version
        )
        spec.parameters = [subArg]
        return spec
    }

    static func usage(for spec: CommandSpec) -> String {
        let base = spec.path.joined(separator: " ")
        if !spec.subcommands.isEmpty {
            return "\(base) <subcommand>"
        }
        let optionItems = spec.parameters.filter { !isArgument($0.kind) }
        let optionalOptionCount = optionItems.filter { !$0.isRequired }.count
        if optionalOptionCount > Self.collapsedOptionLimit {
            return collapsedUsage(base: base, parameters: spec.parameters)
        }
        var parts = [base]
        for param in spec.parameters {
            parts.append(contentsOf: usageTokens(for: param))
        }
        return parts.joined(separator: " ")
    }

    static func errorMessage(
        _ errorText: String,
        helpLine: String? = nil,
        spec: CommandSpec,
        includeSeeHelp: Bool = true
    ) -> String {
        var lines = ["Error: \(errorText)"]
        if let helpLine {
            lines.append("Help:  \(helpLine)")
        }
        lines.append("Usage: \(usage(for: spec))")
        if includeSeeHelp {
            let cmd = spec.path.joined(separator: " ")
            lines.append("  See '\(cmd) --help' for more information.")
        }
        return lines.joined(separator: "\n")
    }

    static func parameterHelpLine(label: String, help: String) -> String? {
        guard !help.isEmpty else { return nil }
        return "\(label)  \(help)"
    }

    private static func formatIntro(_ spec: CommandSpec, width: Int) -> String? {
        var parts: [String] = []
        if !spec.abstract.isEmpty {
            parts.append("OVERVIEW: \(spec.abstract)")
        }
        if !spec.discussion.isEmpty {
            parts.append(spec.discussion)
        }
        guard !parts.isEmpty else { return nil }
        return wrap(parts.joined(separator: "\n\n"), width: width)
    }

    private static func collapsedUsage(base: String, parameters: [ParameterSpec]) -> String {
        var parts = [base, "[<options>]"]
        for param in parameters where !isArgument(param.kind) && param.isRequired {
            parts.append(contentsOf: usageTokens(for: param))
        }
        for param in parameters where isArgument(param.kind) {
            parts.append(contentsOf: usageTokens(for: param))
        }
        return parts.joined(separator: " ")
    }

    private static func usageTokens(for param: ParameterSpec) -> [String] {
        switch param.kind {
        case let .argument(valueName, isVariadic):
            if isVariadic {
                return param.isRequired ? ["<\(valueName)> ..."] : ["[<\(valueName)> ...]"]
            }
            return param.isRequired ? ["<\(valueName)>"] : ["[<\(valueName)>]"]
        case .option(let option):
            if option.isRepeatable {
                return ["[--\(option.longName) <\(option.valueName)> ...]"]
            }
            let raw = "--\(option.longName) <\(option.valueName)>"
            return param.isRequired ? [raw] : ["[\(raw)]"]
        case .flag(let longName):
            return ["[--\(longName)]"]
        case .enumerableFlag(let cases):
            return cases.map { "[--\($0.flagName)]" }
        }
    }

    private static func formatArguments(_ parameters: [ParameterSpec], width: Int) -> String? {
        let items = parameters.compactMap { param -> (String, String)? in
            guard case .argument(let valueName, _) = param.kind else { return nil }
            return ("<\(valueName)>", param.help)
        }
        guard !items.isEmpty else { return nil }
        let rows = items.map { formatRow(label: $0.0, description: $0.1, width: width) }
        return "ARGUMENTS:\n" + rows.joined(separator: "\n")
    }

    private static func formatOptions(_ spec: CommandSpec, isHelpSubcommand: Bool, width: Int) -> String {
        var rows: [String] = []
        for param in spec.parameters {
            appendOptionRows(for: param, width: width, into: &rows)
        }
        if !spec.version.isEmpty {
            rows.append(formatRow(label: "--version", description: "Show the version.", width: width))
        }
        if !isHelpSubcommand {
            rows.append(formatRow(label: "-h, --help", description: "Show help information.", width: width))
        }
        return "OPTIONS:\n" + rows.joined(separator: "\n")
    }

    private static func appendOptionRows(for param: ParameterSpec, width: Int, into rows: inout [String]) {
        switch param.kind {
        case .argument:
            break
        case .option(let option):
            let label = "--\(option.longName) <\(option.valueName)>"
            rows.append(formatRow(label: label, description: param.help, width: width))
        case .flag(let longName):
            rows.append(formatRow(label: "--\(longName)", description: param.help, width: width))
        case .enumerableFlag(let cases):
            for item in cases {
                rows.append(formatRow(label: "--\(item.flagName)", description: item.help, width: width))
            }
        }
    }

    private static func formatSubcommands(_ spec: CommandSpec, width: Int) -> String? {
        guard !spec.subcommands.isEmpty else { return nil }
        var rows = spec.subcommands.map { formatRow(label: $0.name, description: $0.abstract, width: width) }
        let rootName = spec.path.first ?? spec.name
        let middle = spec.path.dropFirst()
        let helpPath = ([rootName, "help"] + middle + ["<subcommand>"]).joined(separator: " ")
        rows.append("")
        rows.append("  See '\(helpPath)' for detailed help.")
        return "SUBCOMMANDS:\n" + rows.joined(separator: "\n")
    }

    private static func formatRow(label: String, description: String, width: Int) -> String {
        let prefixed = "  \(label)"
        guard !description.isEmpty else { return prefixed }
        let descriptionWidth = max(1, width - Self.labelColumnWidth)
        let wrappedLines = wrapLines(description, width: descriptionWidth)
        let indent = String(repeating: " ", count: Self.labelColumnWidth)
        guard let first = wrappedLines.first else { return prefixed }
        var lines: [String] = []
        if prefixed.count < Self.labelColumnWidth {
            let padding = String(repeating: " ", count: Self.labelColumnWidth - prefixed.count)
            lines.append(prefixed + padding + first)
        } else {
            lines.append(prefixed)
            lines.append(indent + first)
        }
        for line in wrappedLines.dropFirst() {
            lines.append(indent + line)
        }
        return lines.joined(separator: "\n")
    }

    private static func wrap(_ text: String, width: Int) -> String {
        wrapLines(text, width: max(1, width)).joined(separator: "\n")
    }

    /// Matches ArgumentParser's `wrapped(to:wrappingIndent:)`, including breaking a line whose length
    /// equals `width` when followed by a newline.
    private static func wrapLines(_ text: String, width: Int) -> [String] {
        var result: [String] = []
        var remaining = text[...]
        while true {
            let prefix = remaining.prefix(width)
            if let newline = prefix.firstIndex(of: "\n") {
                result.append(String(remaining[..<newline]))
                remaining = remaining[remaining.index(after: newline)...]
                continue
            }
            if remaining.count > width {
                let breakIndex = prefix.lastIndex(of: " ")
                    ?? remaining.firstIndex { $0 == " " || $0 == "\n" }
                if let splitAt = breakIndex {
                    result.append(String(remaining[..<splitAt]))
                    remaining = remaining[remaining.index(after: splitAt)...]
                    continue
                }
            }
            result.append(String(remaining))
            break
        }
        return result
    }

    private static func isArgument(_ kind: ParameterKind) -> Bool {
        if case .argument = kind { return true }
        return false
    }
}
