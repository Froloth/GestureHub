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
            "Where are the page element numbers?": "browser read",
            "Choose a menu option by element number": "browser select",
            "Can I clear a text field?": "browser fill",
            "Who controls the browser session?": "browser control",
            "How do I read a network response body?": "browser response_body",
            "Can I save a full page image?": "browser screenshot",
            "How do I attach files?": "browser upload",
            "Wait until a target is hidden": "browser wait",
            "How do I pick a dropdown option?": "browser select",
            "Hover over a button": "browser hover",
            "How do I mock a response?": "browser route",
            "Can I emulate a mobile screen size?": "browser emulate",
            "Where are the Chromium console logs?": "browser console",
            "How do I pair my phone?": "browserctl remote pair",
            "Open a captcha window": "browserctl portal",
            "Can I read the signed-in browser console?": "browser signed_in_console",
            "Can I change the browser timezone?": "browser timezone",
            "Can I fake a browser GPS location?": "browser permissions",
            "How do I record video of a browser tab?": "browser video",
            "Can I press F12 in Chromium?": "browser press",
            "How do I await a Promise in WebKit?": "browser await_promise",
            "How do I read HttpOnly cookies through Apple Events?": "browser apple_events_httponly",
            "Can I read page globals through js?": "browser js",
            "Open an incognito window": "browser session_open",
            "How do I keep my sign-in?": "browser session_open",
            "Open a session with a persistent profile": "browser session_open",
            "Can I read localStorage?": "browser storage",
            "How do I fill a password?": "browser fill",
            "How do I drag and drop?": "browser drag",
            "Request human help with a captcha": "browser request_human",
            "How do I tick a checkbox?": "browser click",
            "Read the accessibility tree": "browser read",
            "Inspect shadow DOM": "browser read",
            "Install pinned Chromium": "browserctl install",
            "Throttle the browser network": "browser network_settings",
            "Grant browser permissions": "browser permissions",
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
            let names = matches.prefix(3).map(\.entry.name)
            #expect(names.contains(expected), "\(question): \(names)")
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
        for (query, expected) in Self.questions {
            let names = results(query)
            #expect(names.contains(expected) || results("browser " + query).contains(expected), "\(query): \(names)")
        }
    }
}
