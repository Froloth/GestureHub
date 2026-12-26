import ABCore
import Foundation
import HubCatalog
import HubCore

/// A single browser caller. The agent's printed session stays in SessionIdentity.
public struct BrowserContext: Sendable {
    public let owner: String?
    public let list: ToolList
    public let policy: PolicyConfig
    public let enter: @Sendable (BrowserTurn, Double) throws -> BrowserGrant
    public let cancelled: @Sendable () -> Bool

    public init(owner: String?, list: ToolList, policy: PolicyConfig,
                enter: @escaping @Sendable (BrowserTurn, Double) throws -> BrowserGrant,
                cancelled: @escaping @Sendable () -> Bool) {
        self.owner = owner
        self.list = list
        self.policy = policy
        self.enter = enter
        self.cancelled = cancelled
    }

    public static let standalone = BrowserContext(
        owner: nil, list: .browserHub, policy: .permissive,
        enter: { _, _ in BrowserGrant(check: {}, release: {}) }, cancelled: { false })
}

extension BrowserContext {
    /// The caller of the `browser` call that runs on this thread. A call is synchronous from here to its last send, so
    /// every place that blocks or sends can ask whether the caller is still there.
    @TaskLocal public static var current = BrowserContext.standalone

    public func checkConnected() throws {
        if cancelled() { throw BrowserError.connectionEnded }
    }

    /// Takes a turn or a section that the Mac area shares. The engines know only `BrowserError`.
    func take(_ turn: BrowserTurn, seconds: Double) throws -> BrowserGrant {
        let grant = try Self.translated { try enter(turn, seconds) }
        return BrowserGrant(check: { try Self.translated(grant.check) }, release: grant.release, notice: grant.notice)
    }

    private static func translated<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch let error as BrowserError { throw error }
        catch is CancellationError { throw BrowserError.connectionEnded }
        catch { throw BrowserError(.refused, "\(error)") }
    }

    /// Lifts what the call already pressed. A caller that left must not leave a button or a key down.
    func releasing<T>(_ body: () throws -> T) rethrows -> T {
        let still = BrowserContext(owner: owner, list: list, policy: policy, enter: enter, cancelled: { false })
        return try BrowserContext.$current.withValue(still) { try body() }
    }
}

/// The right to post desktop input. It ends when the person takes the Mac back or the caller leaves.
enum DesktopInput {
    @TaskLocal static var check: @Sendable () throws -> Void = {}

    static func confirm() throws {
        try BrowserContext.current.checkConnected()
        try check()
    }
}

/// How long a call waits for a section. A section lasts as long as one running call, whatever `wait` says.
let sectionWait = 35.0

/// The shared turns of a call in their order. The arguments decide it before any wait, so no call waits for the
/// desktop while it holds a browser. Only an Apple Events call has a `browser`.
func desktopTurns(_ action: String, _ args: [String: Any], browser: AppleBrowser?) -> [BrowserTurn] {
    guard let browser, !browserReadActions.contains(action) else { return [] }
    // A menu option is chosen by script.
    let physical = action == "click" || action == "key" || (action == "fill" && args.str("option") == nil)
    return (physical ? [.foreground] : []) + [.app(browser.bundleID)]
}

/// A lock whose wait can end early.
protocol TimedLock: NSLocking {
    func lock(before limit: Date) -> Bool
}
extension NSLock: TimedLock {}
extension NSRecursiveLock: TimedLock {}

/// Waits for a section in short steps, so the end of the connection is seen while another call holds it. A private
/// section has the same bound as a shared one.
func enterSection(_ section: any TimedLock, seconds: Double = sectionWait) throws {
    let caller = BrowserContext.current, limit = Date(timeIntervalSinceNow: seconds)
    while true {
        try caller.checkConnected()
        if section.lock(before: Date(timeIntervalSinceNow: 0.025)) { break }
        guard Date() < limit else {
            throw BrowserError(.busy, "Another browser call is still running. Nothing was sent.", code: "resourceBusy")
        }
    }
    guard caller.cancelled() else { return }
    section.unlock()
    throw BrowserError.connectionEnded
}
