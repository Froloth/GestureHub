import Foundation
#if canImport(HubCatalog)
import HubCatalog
#endif

/// What the program `mac-cu` does for the words after its name. All of them are read before anything starts.
public enum MacStart {
    /// Serve one client on standard input and output.
    case serve
    /// Serve the extension of a browser.
    case native
    case control(MacCommand)
    case checkScreenRecording
    case help(String)
    /// A word that nothing knows. The text has the error and the usage.
    case wrong(String)

    /// Words that only the program itself gives, and how many may follow each one. No page names them.
    private static let privateWords: [String: ClosedRange<Int>] = [
        "--daemon": 0...0, "--permissions": 0...0,
        // The name of an app, and its bundle ID.
        "--approve": 1...2,
        // The app that the guide points at, and the one whose icon it shows.
        "--accessibility-guide": 0...2, "--screen-recording-guide": 0...2
    ]

    public init(_ words: [String]) {
        let first = words.first ?? ""
        if first.hasPrefix("chrome-extension://") {
            self = .native
        } else if words.isEmpty || Self.isResumed(words) {
            self = .serve
        } else if first == MacProgram.mode.rawValue || Self.isPrivate(words), let command = MacCommand(words) {
            // Each word after --mode is a setting, and the answer to a wrong one is that of the setting.
            self = .control(command)
        } else {
            self = Self.checked(words)
        }
    }

    /// The update of a running client starts the new program with this and nothing else.
    private static func isResumed(_ words: [String]) -> Bool {
        words.count == 2 && words[0] == "--resume-fd" && Int32(words[1]).map { $0 > STDERR_FILENO } == true
    }

    /// Another option behind it is a second command, and that one would run in place of the first.
    private static func isPrivate(_ words: [String]) -> Bool {
        guard let first = words.first, let count = privateWords[first] else { return false }
        let rest = words.dropFirst()
        return count.contains(rest.count) && rest.allSatisfy { !$0.isEmpty && !$0.hasPrefix("--") }
    }

    private static func checked(_ words: [String]) -> Self {
        let list = ToolList.macCUCommand, catalog = MacCatalog.catalog
        do {
            let call = try catalog.command(words, on: list)
            if try call.common.value("help", as: Bool.self) == true {
                return .help(catalog.commandHelp(for: list, startingWith: call.words.first))
            }
            if call.entry.action == MacProgram.checkScreenRecording.rawValue { return .checkScreenRecording }
            return MacCommand(words).map(Self.control) ?? .serve
        } catch {
            return .wrong("\(error.localizedDescription)\n\n\(catalog.commandOverview(for: list))")
        }
    }
}
