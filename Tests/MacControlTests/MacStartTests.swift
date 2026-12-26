@testable import MacControl
import Testing

/// The words after `mac-cu`. They are read before anything starts, so a wrong one has no effect.
struct MacStartTests {
    private static func text(_ words: [String]) -> String {
        switch MacStart(words) {
        case .serve: "serve"
        case .native: "native"
        case .checkScreenRecording: "check"
        case .control(let command): ([command.word.rawValue] + command.arguments).joined(separator: " ")
        case .help(let page): "help " + (page.split(separator: "\n").first.map(String.init) ?? "")
        case .wrong(let page): "wrong " + (page.split(separator: "\n").first.map(String.init) ?? "")
        }
    }

    /// Words of the program itself, of Chrome and of the update of a running client are no usage error.
    @Test(arguments: [
        ([], "serve"), (["--resume-fd", "5"], "serve"),
        (["chrome-extension://abc/"], "native"), (["chrome-extension://abc/", "--parent-window=0"], "native"),
        (["--daemon"], "--daemon"), (["--approve", "Example", "org.example"], "--approve Example org.example"),
        (["--accessibility-guide"], "--accessibility-guide"),
        (["--screen-recording-guide", "/A.app"], "--screen-recording-guide host"),
        (["--accessibility-guide", "/A.app", "/B.app"], "--accessibility-guide host"),
        (["--approve", "Example"], "--approve Example"),
        (["--permissions"], "--permissions"),
        (["--mode"], "--mode"), (["--mode", "input=auto"], "--mode input=auto"),
        (["--mode", "--help"], "--mode --help"),
        (["--status"], "--status"), (["--status", "--json"], "--status --json"),
        (["--json", "--status"], "--status --json"),
        (["--request-accessibility"], "--request-accessibility"),
        (["--request-screen-recording"], "--request-screen-recording"),
        (["--check-screen-recording"], "check"), (["--quit-daemon"], "--quit-daemon"), (["--update"], "--update")
    ] as [([String], String)]) func known(_ words: [String], _ expected: String) {
        #expect(Self.text(words) == expected)
    }

    @Test("mac-H13 text") func help() {
        for word in ["--help", "-h"] {
            guard case .help(let page) = MacStart([word]) else {
                Issue.record("No help")
                continue
            }
            for option in MacProgram.allCases { #expect(page.contains("mac-cu \(option.rawValue)"), "\(option)") }
        }
        guard case .help(let page) = MacStart(["--status", "--help"]) else {
            Issue.record("No help")
            return
        }
        #expect(page.hasPrefix("mac-cu --status [--json]") && !page.contains("mac-cu --update"))
    }

    /// Only the program gives these words, and it never gives more. Another word behind them ran a second command.
    @Test(arguments: [
        ["--daemon", "--mode", "show=off"], ["--daemon", "bogus"], ["--daemon", ""], ["--permissions", "--quit-daemon"],
        ["--permissions", "bogus"], ["--approve", ""], ["--approve", "A", ""], ["--approve", "A", "B", "extra"],
        ["--approve", "--mode", "show=off"], ["--approve", "A", "--quit-daemon"],
        ["--accessibility-guide", "--quit-daemon"], ["--screen-recording-guide", "/A.app", "/B.app", "/C.app"],
        ["--resume-fd"], ["--resume-fd", "abc"], ["--resume-fd", "2"], ["--resume-fd", "-5"],
        ["--resume-fd", "5", "--quit-daemon"], ["--quit-daemon", "--resume-fd", "5"], ["--as"], ["--as", "--status"]
    ]) func privateWords(_ words: [String]) {
        guard case .wrong(let page) = MacStart(words) else {
            Issue.record("Taken: \(Self.text(words))")
            return
        }
        #expect(page.contains("\n\nmac-cu <command> --help"), "No usage: \(page)")
    }

    /// The usage names no line that the program refuses.
    @Test func eachLineOfTheUsageIsTaken() {
        let start = MacCatalog.catalog.commandOverview(for: .macCUCommand).components(separatedBy: "\n\n")
        let options = start.dropFirst().joined(separator: "\n").split(separator: "\n").filter { $0.hasPrefix("--") }
        #expect(options.count == MacProgram.allCases.count - 1)
        var lines = start[0].components(separatedBy: "\n").compactMap { $0.components(separatedBy: "  ").first }
        #expect(lines == ["mac-cu <command> --help", "mac-cu --help"])
        for option in options.map({ String($0.prefix { $0 != " " }) }) {
            if case .wrong(let page) = MacStart([option]) { Issue.record("\(page)") }
            lines.append("mac-cu \(option) --help")
        }
        for line in lines where !line.contains("<") {
            if case .wrong(let page) = MacStart(Array(line.components(separatedBy: " ").dropFirst())) {
                Issue.record("\(line): \(page)")
            }
        }
    }

    /// mac-R7: two commands would do one thing and leave the other out.
    @Test("mac-s14 error, mac-R7 error", arguments: [
        (["status"], "status: unknown command. Nearest: --status."),
        (["--statsu"], "--statsu: unknown option. Nearest: --status."),
        (["statsu"], "statsu: unknown command. Nearest: --status."), (["--approve"], "--approve: unknown option."),
        (["--status", "--quit-daemon"], "--quit-daemon: cannot be used with --status."),
        (["--quit-daemon", "--status"], "--status: cannot be used with --quit-daemon."),
        (["--update", "now"], "now: "), (["--status", "--mode"], "--mode: cannot be used with --status.")
    ]) func wrong(_ words: [String], _ says: String) {
        guard case .wrong(let page) = MacStart(words) else {
            Issue.record("Taken: \(Self.text(words))")
            return
        }
        #expect(page.hasPrefix(says), "\(page)")
        #expect(page.contains("\n\n") && page.contains("--request-accessibility"), "No usage: \(page)")
    }
}
