#if canImport(HubCatalog)
import HubCatalog
#endif

/// The options of the program `mac-cu` that a person or an agent uses in a shell.
///
/// The words `--approve`, `--daemon` and the permission guides are only for the program itself.
enum MacProgram: String, CaseIterable, Sendable {
    /// Without any word.
    case serve = ""
    case mode = "--mode"
    case status = "--status"
    case requestAccessibility = "--request-accessibility"
    case requestScreenRecording = "--request-screen-recording"
    case checkScreenRecording = "--check-screen-recording"
    case quitDaemon = "--quit-daemon"
    case update = "--update"

    static let name = "mac-cu"

    /// The option that every one of them has. After `--mode` each word is a setting.
    static let help = Parameter("help", .boolean, "Show this page and do nothing, not after --mode")
        .with { $0.command = [.flag("--help"), .flag("-h")] }

    var entry: Entry {
        switch self {
        case .serve: make("""
            Serve the Mac tools to one MCP client on standard input and output. It ends with the client
            """, ["mcp", "server", "stdio", "tools", "client"])
        case .mode: Self.modeEntry
        case .status: make("Show the sessions, who holds what, who waits, and an active walkthrough", [
            "sessions", "queue", "holder", "waiting", "running", "who", "busy", "version"
        ], [
            Parameter("json", .boolean, """
                Gives JSON with running, sessions, holders and queues, version when the app runs, and tutor when a \
                walkthrough is active
                """).with { $0.command = [.flag("--json")] }
        ], example: ["--json"])
        case .requestAccessibility: make("""
            Ask for the permission Accessibility. When it is missing, System Settings and a panel open for the person
            """, [
            "permission", "allow", "grant", "setup"
        ])
        case .requestScreenRecording: make("""
            Ask for the permission Screen Recording. When it is missing, System Settings and a panel open for the person
            """, [
            "permission", "allow", "grant", "setup", "screenshot"
        ])
        case .checkScreenRecording: make("""
            Check the permission Screen Recording without a question. The exit code is 0 with it and 1 without it; it \
            prints nothing
            """, ["permission", "allowed", "screenshot"])
        case .quitDaemon: make("""
            End all sessions of the Mac tools. A running call gets at most \(MacLimits.quitSeconds) s to end. The next \
            call opens them again
            """, ["stop", "exit", "restart", "kill", "daemon"])
        case .update: make("""
            Say how to update mac-cu: with GestureHub. It can start GestureHub, it installs nothing, and the exit code is 1
            """, ["upgrade", "version", "new", "install"])
        }
    }

    private func make(_ purpose: String, _ keywords: [String], _ shape: Shape = [], example: [String] = []) -> Entry {
        Entry(Self.name, rawValue, purpose, shape, kind: .command).with { entry in
            entry.keywords = ["mac"] + keywords
            entry.phrases = Self.phrases[self] ?? []
            entry.commands = [CommandUse(rawValue, example: example, on: .macCUCommand)]
        }
    }

    /// What a person says for it.
    private static let phrases: [Self: [String]] = Dictionary(uniqueKeysWithValues: allCases.map { command in
        (command, spoken["\(command.rawValue)"] ?? [])
    })

    private static let spoken = [
        "--mode": ["let me work without the agent taking the front", "do not disturb me while I work", "hide the glow around windows"],
        "--status": ["which agents use the Mac right now", "see who else is using it", "is the desktop free"],
        "--request-accessibility": ["the agent cannot click", "allow control of the Mac", "accessibility permission is missing"],
        "--request-screen-recording": ["the picture is black", "allow screenshots of the Mac", "screen recording permission is missing"],
        "--check-screen-recording": ["are screenshots allowed", "is the permission there", "test the permission"],
        "--quit-daemon": ["restart the Mac tools", "stop all Mac sessions", "the Mac tools hang"],
        "--update": ["get the newest version", "upgrade the Mac tools", "is there an update"]
    ]

    private static let settings = modeChoices.flatMap { mode in mode.values.map { Choice("\(mode.name)=\($0)") } }

    private static let defaults = modeChoices.map { "\($0.name)=\($0.values[0])" }.joined(separator: " and ")

    private static let modeEntry = Self.mode.make("""
        Show or change the modes of the Mac tools. They are the choice of the person: nothing checks who changes \
        them, so never do it unasked. input counts only for act. input=auto: actions go to the background, and to the \
        foreground as a second try; input=background: never the foreground; input=foreground: always the foreground. \
        In every mode, input of browser with the engine apple_events brings the browser to the front; the engines \
        extension, devtools and chromium work behind. show=glow: a frame marks the app in use; show=steps: also each action and your goal; \
        show=off: nothing. The screen shows them only \(MacTool.hook)
        """, [
            "input", "background", "foreground", "auto", "glow", "show", "steps", "overlay", "frame", "setting",
            "settings", "off", "hide"
        ], [
            Parameter("settings", .list(of: .choice(settings)), """
                Without one it only shows both modes. The new ones hold for all sessions and stay after a restart. \
                Without a saved mode it is \(defaults)
                """).with { $0.command = [.rest("mode=value")] }
        ], example: ["input=background", "show=steps"])
}
