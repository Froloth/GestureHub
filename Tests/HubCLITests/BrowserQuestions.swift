@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
import GestureAutomationServer
@testable import HubCatalog
import HubList
import HubMCP
import Testing

extension BrowserCatalogTests {
    private static var questions: [String: String] {
        [
            "How do I list browser tabs?": "browser tabs",
            "Where are the page element numbers?": "browser page",
            "Choose a menu option by element number": "browser fill",
            "Can I clear a text field?": "browser fill",
            "How do I switch tabs in Safari?": "browser select_tab",
            "Who controls the browser session?": "browser control",
            "How do I read a network response body?": "browser response_body",
            "Can I save a full page image?": "browserctl screenshot",
            "How do I attach files?": "browserctl upload",
            "Wait until a target is hidden": "browserctl wait",
            "How do I pick a dropdown option?": "browserctl select",
            "Hover over a button": "browserctl hover",
            "How do I mock a response?": "browserctl route add",
            "Can I emulate a mobile screen size?": "browserctl emulate viewport",
            "Where are the Chromium console logs?": "browserctl console list",
            "How do I pair my phone?": "browserctl remote pair",
            "Open a captcha window": "browserctl portal",
            "Can I read the signed-in browser console?": "browser signed_in_console",
            "Can I change the browser timezone?": "browser timezone",
            "Can I fake a browser GPS location?": "browser geolocation",
            "How do I record video of a browser tab?": "browser video",
            "Can I press F12 in Chromium?": "browser cdp_function_keys",
            "How do I await a Promise in WebKit?": "browser await_promise",
            "How do I read HttpOnly cookies through Apple Events?": "browser apple_events_httponly",
            "Can I read page globals through js?": "browser page_globals",
            "Open an incognito window": "browser open",
            "How do I keep my sign-in?": "browser open",
            "Open a session with a persistent profile": "browserctl session open",
            "Can I read localStorage?": "browserctl storage get",
            "How do I fill a password?": "browserctl fill",
            "How do I drag and drop?": "browserctl drag",
            "Request human help with a captcha": "browserctl request-human",
            "How do I tick a checkbox?": "browserctl click",
            "Read the accessibility tree": "browserctl snapshot",
            "Inspect shadow DOM": "browserctl snapshot",
            "Install pinned Chromium": "browserctl install",
            "Throttle the browser network": "browser network_settings",
            "Grant browser permissions": "browser permissions_media",
            "Ignore certificate errors": "browser certificates_cache",
            "Pinch zoom": "browser touch",
            "Can I use async JavaScript in Safari?": "browser await_promise"
        ]
    }

    /// These vocabulary fixtures mix MCP actions and terminal commands. Give both the
    /// same standing on browserctl, as before served entries gained priority in help.
    private func commandSearch(_ entries: [Entry]) -> Search {
        let peers = entries.map { entry in
            entry.with { if $0.lists.contains(.new) || $0.kind == .command { $0.lists.insert(.browserCommand) } }
        }
        return Search(peers, on: .browserCommand)
    }

    @Test func hostedBrowserQuestions() throws {
        let catalog = try HostedList.make(appVersion: "test").served.catalog
        let search = Search(catalog.entries, on: .new)
        for (query, expected) in Self.questions {
            guard case let .hits(matches) = search.find(query) else {
                Issue.record("No hit for \(query)")
                continue
            }
            let names = matches.prefix(3).map(\.entry.name)
            // A document or an explicit limit can be the right answer even without a tool name.
            let afterCommand = matches.drop { !$0.entry.name.hasPrefix("browserctl ") }
            // The entries of another place stand behind all those of the browser.
            let served = afterCommand.filter { $0.entry.tool == "browser" && !$0.entry.names(on: .new).isEmpty }
            #expect(served.isEmpty, "\(query) \(served.map(\.entry.name))")
            if expected.hasPrefix("browserctl ") {
                #expect(matches.contains { $0.entry.name == expected }, "\(query) \(names)")
            } else {
                #expect(names.contains(expected), "\(query) \(names)")
            }
        }
    }

    @Test func browserQuestions() {
        let search = commandSearch(BrowserCatalog.entries)
        for (question, expected) in Self.questions {
            guard case let .hits(matches) = search.find(question) else {
                Issue.record("No hit for \(question)")
                continue
            }
            #expect(matches.first?.entry.name == expected, "\(question)")
        }
    }

    /// Keep the simulator's questions in one place until the areas share a routed catalog.
    private static func simulatorQuestions() throws -> [(String, String)] {
        let data = try fixture("Tests/GestureKitTests/SimulatorCatalogTests.swift")
        let source = try #require(String(data: data, encoding: .utf8))
        let before = try #require(source.components(separatedBy: "func findsTheEntry(").first)
        let rows = try #require(before.components(separatedBy: "@Test(arguments: [").last)
        let pairs = rows.matches(of: #/\("([^"]+)", "([^"]+)"\)/#)
        #expect(pairs.count >= 33)
        return pairs.map { (String($0.1), String($0.2)) }
    }

    @Test func questionsAcrossAreas() throws {
        let search = commandSearch(SimulatorCatalog.entries + BrowserCatalog.entries)
        func results(_ query: String) -> [String] {
            guard case let .hits(matches) = search.find(query) else { return [] }
            return matches.prefix(3).map(\.entry.name)
        }
        for (query, expected) in try Self.simulatorQuestions() {
            #expect(results(query).first == expected, "\(query)")
        }
        // These words also describe a simulator gesture or network mock. Help prints three full pages.
        let shared = ["How do I drag and drop?", "Pinch zoom", "How do I mock a response?", "Hover over a button",
                      "Can I read localStorage?", "Read the accessibility tree"]
        for (query, expected) in Self.questions {
            let names = results(query)
            if shared.contains(query) {
                #expect(names.contains(expected), "\(query)")
                #expect(results("browser " + query).first == expected, "\(query)")
            } else {
                #expect(names.first == expected, "\(query)")
            }
        }
    }
}
