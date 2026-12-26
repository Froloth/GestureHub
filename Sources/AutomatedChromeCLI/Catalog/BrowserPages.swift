import BrowserKit
import HubCatalog
import HubCLI

/// The help texts of `browserctl`. The parser keeps its layout and its errors; the catalog gives the words.
extension BrowserHelp {
    /// `[]` is the overview, `["--all"]` has every page. Other words name a command, perhaps with its arguments.
    public static func page(_ words: [String]) -> String {
        if words == ["--all"] {
            return catalog.commandHelp(for: .browserCommand) + "\n\n" + surroundings
        }
        for count in stride(from: words.count, to: 0, by: -1) {
            if let page = catalog.commandPage(for: .browserCommand, words: Array(words.prefix(count))) {
                return page.text
            }
        }
        return catalog.commandOverview(for: .browserCommand) + "\n\n" + surroundings
    }

    private static var surroundings: String {
        [engines, BrowserCatalog.exits + "\n" + BrowserCatalog.environment].joined(separator: "\n\n")
    }

    /// The pages of the actions say what each engine needs and refuses for that action.
    private static let engines = """
        Engines of browserctl browser
          --engine apple_events      The browser of the person: --browser chrome (default), safari and others. The
                                     default without BROWSERHUB_DEFAULT_BACKEND. Real mouse and keyboard input.
          --engine extension         The signed-in Chrome with the BrowserHub extension. --profile selects one of
                                     several connected Chrome profiles.
          --engine devtools          A separate visible Chrome with its own persistent profile.
          --engine automated_chrome  The older form of --backend chromium. A session that it opens is temporary.
          --backend chromium         A pinned Chromium for each --session. The automation commands use the same
                                     sessions.
          --backend webkit           A web view of the service for each --session. No click or fill in an offscreen
                                     session. No network inspection or console.
          A backend session keeps its own persistent profile unless --profile gives a name or private. One that an
          automation command or --engine automated_chrome started without a profile is temporary, also for --backend.
          --presentation is offscreen (default) or visible. Both are fixed when the session opens.

        browser click and fill take the numbers of browserctl browser page. The automation commands take the @eN refs of
        browserctl snapshot. A call that mixes them is refused with the right call.
        Calls go through the service, which starts on demand and queues the writes of different sessions. Results go to
        stdout and errors to stderr, but --batch and an automation command with --json give the error of a call as JSON
        on stdout.
        """

    /// A command as its parser knows it, with the texts of its entry.
    static func described(_ spec: CommandSpec) -> CommandSpec {
        var spec = spec
        spec.subcommands = spec.subcommands.map(described)
        guard let page = catalog.commandPage(for: .browserCommand, words: Array(spec.path.dropFirst())) else {
            return spec
        }
        guard spec.subcommands.isEmpty else {
            // `browserctl daemon` alone is a command too.
            spec.discussion = (["Without a subcommand: " + page.purpose] + page.notes).joined(separator: "\n")
            return spec
        }
        spec.abstract = page.purpose
        spec.discussion = page.notes.joined(separator: "\n")
        spec.parameters = spec.parameters.map { described($0, by: page.parameters) }
        return spec
    }

    private static func described(_ declared: ParameterSpec, by texts: [String: String]) -> ParameterSpec {
        var parameter = declared
        switch declared.kind {
        case let .argument(name, _):
            parameter.help = texts["<\(name)>"] ?? texts["<\(name)>..."] ?? declared.help
        case .option(let option):
            parameter.help = texts["--\(option.longName) <value>"] ?? declared.help
        case .flag(let name):
            parameter.help = texts["--" + name] ?? declared.help
        case .enumerableFlag(let cases):
            parameter.kind = .enumerableFlag(cases: cases.map { item in
                var item = item
                item.help = texts["--" + item.flagName] ?? item.help
                return item
            })
        }
        return parameter
    }
}
