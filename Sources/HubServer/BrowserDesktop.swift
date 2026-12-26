import BrowserKit
import Foundation
import HubCore
import MacControl

/// The desktop that the browser calls of one connection share with the Mac area.
///
/// This is the one way to the foreground turn, and without that turn `BrowserSession` lets no real event out. So
/// custom state, which must not reach the desktop of the person, is refused here for both tool lists.
struct BrowserDesktop: Sendable {
    typealias Enter = @Sendable (BrowserTurn, Int, Double, @escaping @Sendable () -> Bool) throws -> BrowserGrant

    let isolated: Bool
    let host: Enter

    init(isolated: Bool, host: @escaping Enter) {
        self.isolated = isolated
        self.host = host
    }

    init(isolated: Bool, client: ClientConnection, macSessionID: String? = nil) {
        self.init(isolated: isolated) { turn, call, seconds, cancelled in
            try HostedMac.enter(turn, client: client, call: call, macSessionID: macSessionID, seconds: seconds,
                                isCancelled: cancelled)
        }
    }

    /// `call` is the number of the running call. Its parts pass each other, and every other call waits for them.
    func enter(_ turn: BrowserTurn, call: Int, seconds: Double,
               cancelled: @escaping @Sendable () -> Bool) throws -> BrowserGrant {
        if isolated, case .foreground = turn {
            throw BrowserError(.refused, "Real input requires production paths.")
        }
        let grant = try Self.translated(cancelled) { try host(turn, call, seconds, cancelled) }
        return BrowserGrant(check: { try Self.translated(cancelled, grant.check) }, release: grant.release,
                            notice: grant.notice)
    }

    /// The Mac area names its reason only in the user info of its error.
    private static func translated<T>(_ cancelled: () -> Bool, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as BrowserError {
            throw error
        } catch {
            if cancelled() { throw BrowserError.connectionEnded }
            let busy = (error as NSError).userInfo["reason"] as? String == "resource_busy"
            throw BrowserError(busy ? .busy : .refused, error.localizedDescription, code: busy ? "resourceBusy" : nil)
        }
    }
}
