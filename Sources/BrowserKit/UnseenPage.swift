/// Why a page that nobody can see takes no input, or no screenshot. The old lists keep the words of 2.3.1.
enum UnseenPage {
    /// For a browser whose tabs an agent can select. Only the person can show a window that is minimized or covered.
    static let tab = "The tab is not shown, so it takes no input. " + selection
    static let capture = "The tab is not shown, so it has no screenshot. " + selection
    private static let selection = "Use select_tab. If its window is minimized or covered, ask the user to show it."
    /// WebKit works only in the selected tab of its session, so select_tab changes nothing.
    static let webKit = "The window of this WebKit session is covered or in another Space, so its page takes no input. Ask the user to show it."

    static let earlierClick = "The tab is not shown, so it takes no mouse events. Select it with select_tab and show its window."
    static let earlierViewport = "The tab is not shown. Select it with select_tab and show its window."
}

/// The page has no place on screen. `pages` has the number of web pages that macOS accessibility shows in each window
/// that is not minimized.
struct PageNotFound: Error {
    let url: String
    let pages: [Int]

    /// `action` is nil on the old lists.
    func error(in browser: AppleBrowser, action: String?) -> BrowserError {
        guard let action else {
            return BrowserError(.refused, "BrowserHub cannot find this page on screen (\(url.prefix(80))). Show its window; a minimized or hidden window takes no input.")
        }
        let reason = if pages.isEmpty {
            "\(browser.name) has no window that is not minimized. Ask the user to show it."
        } else if !browser.safari, pages.allSatisfy({ $0 == 0 }) {
            // Chrome builds this tree only when an assistive app or the person turns it on.
            "\(browser.name) shows macOS accessibility no web page, so its place on screen is unknown. "
                + "Use engine extension or devtools, or ask the user to turn on Native accessibility API support and "
                + "Web accessibility in chrome://accessibility."
        } else {
            "No window of \(browser.name) shows this page (\(url.prefix(80))). Read the page again."
        }
        return BrowserError(.refused, action == "screenshot" ? reason : reason + " Nothing was sent.")
    }
}
