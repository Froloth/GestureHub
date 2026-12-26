@testable import BrowserKit
import Testing

/// `browserctl` words to the `browser` tool or the automated Chrome commands (BH-7.4b, option A).
@Suite struct CommandLineRouteTests {
    @Test func bareWordsOfTheHubKeepTheirMeaning() {
        #expect(CommandLineRoute.resolve([]) == .help)
        #expect(CommandLineRoute.resolve(["--help"]) == .help)
        #expect(CommandLineRoute.resolve(["daemon"]) == .daemon)
        #expect(CommandLineRoute.resolve(["status"]) == .status)
        #expect(CommandLineRoute.resolve(["mcp"]) == .mcp)
        #expect(CommandLineRoute.resolve(["daemon", "status"]) == .automatedChrome(["daemon", "status"]))
        #expect(CommandLineRoute.resolve(["help", "snapshot"]) == .automatedChrome(["help", "snapshot"]))
    }

    /// The calls of `scripts/apple-events-live-check.py`, `compare-mac-cu.py` and `agent-registration-check.py`.
    @Test func scriptFormsStayOnTheBrowserTool() {
        let batch = ["--engine", "apple_events", "--browser", "com.google.Chrome", "--batch"]
        #expect(CommandLineRoute.resolve(batch) == .browser(batch))
        #expect(CommandLineRoute.resolve(["--engine", "devtools", "--batch"]) == .browser(["--engine", "devtools", "--batch"]))
        #expect(CommandLineRoute.resolve(["--batch"]) == .browser(["--batch"]))
        #expect(CommandLineRoute.resolve(["--engine", "devtools", "quit"]) == .browser(["--engine", "devtools", "quit"]))
    }

    @Test func browserActionsGoUnderBrowser() {
        #expect(CommandLineRoute.resolve(["browser", "click", "3"]) == .browser(["click", "3"]))
        #expect(CommandLineRoute.resolve(["browser", "--engine", "automated_chrome", "tabs"])
            == .browser(["--engine", "automated_chrome", "tabs"]))
        #expect(CommandLineRoute.resolve(["browser"]) == .help)
        #expect(CommandLineRoute.resolve(["browser", "--help"]) == .help)
    }

    /// Each command of the hub has a page, and the words of the automation commands stay with their own parser.
    @Test func helpNamesTheCommandOfItsPage() {
        let pages: [([String], [String])] = [
            (["browser", "page", "--help"], ["browser", "page"]),
            (["browser", "--backend", "webkit", "click", "3", "-h"], ["browser", "click", "3"]),
            (["--engine", "devtools", "--batch", "--help"], ["--batch"]), (["mcp", "--help"], ["mcp"]),
            (["--native-host", "--help"], ["--native-host"]), (["remote", "pair", "--help"], ["remote", "pair"]),
            (["help", "browser", "key"], ["browser", "key"]), (["help", "portal"], ["portal"]),
            (["--help", "--all"], ["--all"]), (["help", "--all"], ["--all"])
        ]
        for (words, page) in pages { #expect(CommandLineRoute.resolve(words) == .page(page), "\(words)") }
        for words in [["open", "--help"], ["help", "open"], ["help", "help"], ["daemon", "--help"]] {
            #expect(CommandLineRoute.resolve(words) == .automatedChrome(words), "\(words)")
        }
    }

    @Test func otherWordsAreAutomatedChromeCommands() {
        for words in [["open", "https://example.com"], ["click", "@e3"], ["fill", "css=#q", "7"], ["tui"],
                      ["snapshot", "--json"], ["click", "--session", "work", "@e1"], ["no-such-command"]] {
            #expect(CommandLineRoute.resolve(words) == .automatedChrome(words), "\(words)")
        }
    }

    @Test func mixedFormsAreRefusedWithTheRightCall() {
        for action in CommandLineRoute.browserOnlyActions {
            guard case let .usage(message, status) = CommandLineRoute.resolve([action]) else {
                Issue.record("\(action) was not refused"); continue
            }
            #expect(status == 2 && message.contains("browserctl browser \(action)"), "\(action)")
        }
        guard case let .usage(number, numberStatus) = CommandLineRoute.resolve(["click", "--json", "3"]) else {
            Issue.record("click 3 was not refused"); return
        }
        #expect(numberStatus == 2 && number.contains("`browserctl browser click 3`") && number.contains("@eN"))
        guard case let .usage(ref, refStatus) = CommandLineRoute.resolve(["browser", "fill", "@e2", "hi"]) else {
            Issue.record("browser fill @e2 was not refused"); return
        }
        #expect(refStatus == 64 && ref.contains("`browserctl fill @e2 hi`"))
        // The engine can stand before the action. The automation command has no such option.
        for words in [["--backend", "chromium", "click", "@e1"], ["browser", "--backend", "chromium", "click", "@e1"],
                      ["browser", "click", "--engine", "devtools", "@e1"]] {
            guard case let .usage(text, 64) = CommandLineRoute.resolve(words) else {
                Issue.record("\(words) was not refused"); continue
            }
            #expect(text.contains("run `browserctl click @e1`"), "\(text)")
        }
    }

    /// Whoever asks for help gets a page, whatever else stands there.
    @Test func aQuestionForHelpGetsNoHint() {
        for words in [["click", "--help", "1"], ["click", "1", "--help"], ["fill", "-h", "2", "x"], ["click", "1", "-h"]] {
            #expect(CommandLineRoute.resolve(words) == .automatedChrome(words), "\(words)")
        }
        #expect(CommandLineRoute.resolve(["browser", "click", "--help", "@e1"]) == .page(["browser", "click", "@e1"]))
    }

    @Test func aLeadingBackendRunsTheBrowserTool() {
        #expect(CommandLineRoute.resolve(["--backend", "webkit", "--batch"]) == .browser(["--backend", "webkit", "--batch"]))
        #expect(CommandLineRoute.resolve(["browser", "--backend", "chromium", "tabs"]) == .browser(["--backend", "chromium", "tabs"]))
    }
}
