import BrowserKit
import Foundation

/// Submit to this connection's Mac worker before the browser takes a turn. The Mac
/// session owns the consent set. BrowserTool holds its approval host weakly.
final class BrowserApproval: BrowserHost {
    typealias Ask = @Sendable (String, String, @escaping @Sendable () -> Bool) throws -> Void
    private let ask: Ask?
    private let cancelled: @Sendable () -> Bool

    init(ask: Ask?, cancelled: @escaping @Sendable () -> Bool) {
        self.ask = ask
        self.cancelled = cancelled
    }

    func approve(browser: AppleBrowser) throws {
        try request(browser.name, browser.bundleID)
    }

    func approve(engine: String, bundleID: String?) throws {
        switch (engine, bundleID) {
        case ("extension", "com.google.Chrome"): try request("Google Chrome", "com.google.Chrome")
        case ("devtools", "mac-cu.devtools"): try request("Google Chrome (devtools)", "mac-cu.devtools")
        default: throw BrowserError(.refused, "No approval target for this browser.")
        }
    }

    private func request(_ name: String, _ id: String) throws {
        guard let ask else { throw BrowserError(.refused, "The browser approval host disconnected.") }
        guard !cancelled() else { throw BrowserError.connectionEnded }
        do {
            try ask(name, id, cancelled)
        } catch {
            if cancelled() { throw BrowserError.connectionEnded }
            if let failure = error as? BrowserError { throw failure }
            throw Self.failure(error)
        }
        guard !cancelled() else { throw BrowserError.connectionEnded }
    }

    private static func failure(_ error: any Error) -> BrowserError {
        let info = (error as NSError).userInfo
        if info["focusBlocksApproval"] as? Bool == true {
            return BrowserError(.busy, "Desktop focus is held. Try again later.", code: "resource_busy")
        }
        let code = info["reason"] as? String
        if code == "cancelled" {
            return BrowserError(.busy, "not now: Mac control is quitting. Call again.", code: code)
        }
        let kind: BrowserError.Kind = switch code {
        case "resource_busy": .busy
        case "approval_timeout": .timeout
        default: .refused
        }
        return BrowserError(kind, error.localizedDescription, code: code)
    }
}
