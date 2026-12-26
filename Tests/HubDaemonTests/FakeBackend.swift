import ABChromium
import ABCore
import ABDaemon
import ABProtocol
import Synchronization

@testable import HubDaemon

struct BrowserChange: Sendable {
    let run: @Sendable (SessionID) -> Void
}

struct PageMoment: Sendable {
    let run: @Sendable (String) -> Void
}

/// A daemon that records what the engine asks and answers CDP commands like a page with one frame.
final class FakeBackend: AutomatedChromeBackend {
    let calls = Mutex<[String]>([])
    let opened = Mutex<[[String: JSONValue]]>([])
    let evaluated = Mutex<[JSONValue]>([])
    let refusal = Mutex<ABError?>(nil)
    let denyFollowUp = Mutex(false)
    let interrupt = Mutex("")
    let navigation = Mutex<Result<JSONValue, ABError>?>(nil)
    let lease = Mutex(LeaseEpoch(human: false, epoch: 0))
    let sessions = Mutex<[JSONValue]>([])
    /// A person takes the session right after this command.
    let takeoverAfter = Mutex("")
    let browserChange = Mutex<BrowserChange?>(nil)
    /// Runs in the middle of a page command, which so can take as long as a test wants.
    let during = Mutex<PageMoment?>(nil)
    let policy: PolicyEngine
    let tabs: JSONValue

    init(tabs: JSONValue = .object(["tabs": .array([])]), policy: PolicyEngine = .permissive) {
        self.policy = policy
        self.tabs = tabs
    }

    func onBrowserChange(_ action: @escaping @Sendable (SessionID) -> Void) {
        browserChange.withLock { $0 = BrowserChange(run: action) }
    }

    private func record(_ call: String) {
        calls.withLock { $0.append(call) }
    }

    func command(_ method: RPCMethod, _ params: [String: JSONValue]) throws(ABError) -> JSONValue {
        if let result = navigation.withLock({ $0 }) { return try result.get() }
        if method == .sessionOpen { opened.withLock { $0.append(params) } }
        let keys = params.keys.sorted().map { "\($0)=\(params[$0]?.stringValue ?? "")" }.joined(separator: " ")
        record("\(method.rawValue) \(keys)")
        switch method {
        case .tabList: return tabs
        case .sessionList: return .object(["sessions": .array(sessions.withLock { $0 })])
        case .controlTakeover, .controlHandback: return handOver(method, params)
        default: return .object([:])
        }
    }

    private func handOver(_ method: RPCMethod, _ params: [String: JSONValue]) -> JSONValue {
        lease.withLock { lease in
            let isHuman = method == .controlTakeover
            let owner = isHuman ? params["owner"]?.stringValue : nil
            lease = LeaseEpoch(human: isHuman, epoch: lease.epoch + 1, owner: owner)
        }
        return .object(["state": .string(method == .controlTakeover ? "humanControl" : "agentControl")])
    }

    func openIfNeeded(session: SessionID, action _: String) -> PageInteraction {
        record("open \(session.rawValue)")
        return PageInteraction(policy: policy)
    }

    func checkAfterInteraction(session: SessionID, mark _: PageInteraction) throws(ABError) {
        record("check \(session.rawValue)")
        try policy.checkNavigation(to: "https://denied.test/")
    }

    func admitPageWrite(session: SessionID) throws(ABError) {
        record("admit \(session.rawValue)")
        if let error = refusal.withLock({ $0 }) { throw error }
    }

    func pauseAtGate(session: SessionID) {
        record("gate \(session.rawValue)")
    }

    func leaseEpoch(session _: SessionID) -> LeaseEpoch { lease.withLock { $0 } }

    func pageCommand(
        session: SessionID, checkingLease: Bool, expectedEpoch: UInt64?, method: String, params: JSONValue
    ) throws(ABError) -> JSONValue {
        if let expectedEpoch, expectedEpoch != lease.withLock({ $0.epoch }) {
            throw ABError(.staleRef, "control changed hands; nothing was sent")
        }
        return try pageCommand(session: session, checkingLease: checkingLease, method: method, params: params)
    }

    func pageCommand(
        session _: SessionID, checkingLease: Bool, method: String, params: JSONValue
    ) throws(ABError) -> JSONValue {
        defer {
            if takeoverAfter.withLock({ $0 }) == method { lease.withLock { $0 = LeaseEpoch(human: true, epoch: 1) } }
        }
        try BrowserPage.validateHostedEngineCommand(method, params: params)
        if denyFollowUp.withLock({ $0 }), calls.withLock({ $0.last == "check default" }) {
            throw ABError(.policyBlocked, "blocked")
        }
        record("cdp \(method)\(checkingLease ? " leased" : "")")
        during.withLock { $0 }?.run(method)
        try interruptInput(method, params: params)
        switch method {
        case "Page.getFrameTree":
            return .object(["frameTree": .object(["frame": .object(["id": .string("F1")])])])
        case "Page.createIsolatedWorld":
            return .object(["executionContextId": .number(7)])
        case "Runtime.evaluate":
            evaluated.withLock { $0.append(params) }
            let expression = params["expression"]?.stringValue ?? ""
            let value = Self.evaluation(expression)
            return .object(["result": .object(["value": value])])
        default:
            return .object([:])
        }
    }

    private func interruptInput(_ method: String, params: JSONValue) throws(ABError) {
        let action = interrupt.withLock { $0 }
        let expression = params["expression"]?.stringValue ?? ""
        if action == "js", expression.contains("secretScript()") {
            throw ABError(.engineError, "execution context destroyed", details: ["sent": "script"])
        }
        if action == "js", method == "Page.getFrameTree",
            calls.withLock({ $0.filter { $0.contains("getFrameTree") }.count > 1 }) {
            throw ABError(.policyBlocked, "blocked after script")
        }
        if action == "hit" && expression.contains("return center();")
            || action == "key" && params["type"] == "keyUp"
            || action == "click" && params["type"] == "mouseReleased"
            || action == "fill" && method == "Input.dispatchKeyEvent" {
            throw ABError(.policyBlocked, "blocked")
        }
    }

    private static func evaluation(_ expression: String) -> JSONValue {
        if expression.contains("__bhWorld = ") { return .number(0) }
        if expression.contains("return center();") {
            return ["x": 4, "y": 7, "documentID": "one", "link": false]
        }
        if expression.contains("el.isContentEditable") { return "field" }
        return .number(42)
    }

    func networkRecords(session _: SessionID) -> [NetworkRecord] {
        var record = NetworkRecord(requestId: "r1", url: "https://example.com/", method: "GET", timestampMs: 0)
        record.status = 200
        record.resourceType = "Document"
        return [record]
    }
}
