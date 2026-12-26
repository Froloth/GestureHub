import Foundation
#if canImport(HubCatalog)
import HubCatalog
#endif

extension MacBrowserAction {
    private static let loaded = Effect(
        proves: """
            ready: a page is complete. done; mac-cu cannot check: the action ran, and nothing is known about the page
            """,
        unproved: """
            whether it is the new page: a page that starts slowly can answer for the one before it. The proof is \
            browser wait with a selector that only the new page has
            """)

    private func moving(_ entry: Entry) -> Entry {
        entry.with { entry in
            entry.effect = Self.loaded
            entry.limits = [Limit("wait for the page", MacLimits.loadSeconds, "s")]
        }
    }

    /// Tabs and history.
    var tabEntry: Entry {
        switch self {
        case .tabs: listEntry
        case .open: moving(openEntry)
        case .navigate: moving(navigateEntry)
        case .selectTab: selectTabEntry
        case .closeTab: closeTabEntry
        case .back, .forward, .reload: moving(historyEntry)
        default: quitEntry
        }
    }

    private static let urlExample = #","url":"https://example.com/""#

    private var listEntry: Entry {
        let used = "* marks the tab that the calls use"
        let shown = "* marks the tab that its window shows; window 1 is the front window"
        return make("List the open tabs with their IDs, titles and addresses", [
            "list", "windows", "which", "id", "title"
        ], engines: Engines(shown, both: used, isScript: false))
    }

    private var openEntry: Entry {
        let unchecked = "Without JavaScript from Apple Events the tab opens and the wait ends unchecked"
        return make("Open an address in a new tab and wait for the page", [
            "new", "url", "address", "website", "site", "link", "visit"
        ], [Self.url], more: Self.urlExample, engines: Engines(unchecked, both: "", isScript: false))
    }

    private var navigateEntry: Entry {
        let unchecked = "Without JavaScript from Apple Events the page loads and the wait ends unchecked"
        return make("Open an address in the same tab and wait for the page", [
            "go", "url", "address", "website", "load", "visit"
        ], [Self.url] + Self.reading, more: Self.urlExample, engines: Engines(unchecked, both: "", isScript: false))
    }

    private var selectTabEntry: Entry {
        let front = "Its window becomes the front window of the browser"
        return make("Show another tab. The next calls work in it", [
            "switch", "activate", "change", "choose", "tab", "focus"
        ], Self.reading, engines: Engines(front, both: "", isScript: false, hasTab: true))
            .with { entry in
                entry.validation = Self.windowTab
                entry.old.append(OldName("browser", "select", on: [.macCU]))
                entry.examples += entry.examples.map { $0.replacingOccurrences(of: "select_tab", with: "select") }
            }
    }

    private var closeTabEntry: Entry {
        let after = "After the tab in use is closed, choose one with select_tab or open"
        return make("Close a tab", [
            "remove", "shut", "tab"
        ], engines: Engines("", both: after, isScript: false, hasTab: true)).with { entry in
            entry.validation = Self.windowTab
            entry.effect = Effect(destroys: "the tab, and what the person typed into its page")
        }
    }

    /// `1.bad.2` or a whole line of the list would reach another tab.
    private static let windowTab = Validation("""
        tab with apple_events is two whole numbers from 1, as in 1.2
        """) { call, _ in
        guard try call.value("engine", as: String.self) == MacBrowserEngine.appleEvents.rawValue,
              let tab = try call.value("tab", as: String.self), !MacBrowserEngine.isWindowTab(tab) else { return }
        throw InputError("tab", "\"\(tab.prefix(60))\" is not window.tab, such as \"1.2\"",
                         help: #"help {"tool":"browser","action":"tabs"}"#)
    }

    private var historyEntry: Entry {
        let (purpose, keywords) = switch self {
        case .back: ("Go back one page in the tab and wait for it", ["previous", "history", "return"])
        case .forward: ("Go forward one page in the tab and wait for it", ["next", "history"])
        default: ("Load the page again and wait for it", ["refresh", "again", "load"])
        }
        let safari = "Safari needs JavaScript from Apple Events for it, a browser of the Chrome family does not"
        return make(purpose, keywords, engines: Engines(safari, both: "", isScript: false))
    }

    private var quitEntry: Entry {
        make("End the separate Chrome of mac-cu. It never ends the browser of the person", [
            "close", "exit", "end", "stop", "terminate"
        ], engines: Engines(nil, nil, "", isScript: false))
            .with { entry in
                entry.effect = Effect(destroys: "its tabs, for every session that uses them. The profile stays")
                entry.distinctions = [Distinction("mac-cu --quit-daemon", "ends all sessions of the Mac tools")]
            }
    }
}
