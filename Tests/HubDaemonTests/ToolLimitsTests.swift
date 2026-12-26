import ABCore
import ABProtocol
import BrowserKit
import Foundation
import HubCatalog
import HubCore
import Testing

@testable import ABDaemon
@testable import HubDaemon

private final class LimitsBundleToken {}

/// What failed on the thread of the browser calls. An expectation there would belong to no test, and the report of the
/// run would call its test passed.
private final class Failures {
    private(set) var found: [String] = []
    func check(_ isTrue: Bool, _ what: @autoclosure () -> String = "", line: Int = #line) {
        if !isTrue { found.append("line \(line) \(what())") }
    }
}

/// The limits of a client on sessions of the fake browser. The tool's page work fails there, because the fake has no
/// page. The rule is decided before that.
struct ToolLimitsTests {
    @Test("browser-R17 error") func aToolCallOpensAndReusesASessionByTheLimitsOfItsClient() async throws {
        #expect(try await Self.failures(Self.limits).isEmpty)
    }

    /// Ending a laxer session is an operation like any other. The control of a person is none.
    private static func checkEnds(
        _ open: [String: Any], _ test: Failures, _ code: ([String: Any], _ limited: Bool) -> String?
    ) {
        let quit = open.merging(["action": "quit"]) { $1 }
        test.check(code(quit, true) == "policy_blocked")
        if open["backend"] != nil {
            for op in ["take", "status", "release"] {
                var control = open.merging(["action": "control", "op": op, "_interface": "terminal"]) { $1 }
                if op != "status" { control["owner"] = "person" }
                test.check(code(control, true) == nil, "\(op)")
            }
        }
        test.check(code(quit, false) == nil, "it was still open")
    }

    /// A sign-in that is made in a session which `tabs` opened stays: the browser has the profile and the window of
    /// the call.
    @Test("browser-R2 result: daemon") func tabsStartsTheBrowserWithTheProfileOfTheCall() async throws {
        #expect(try await Self.failures(Self.openedByTabs).isEmpty)
    }

    private static func openedByTabs(_ area: BrowserArea, _ daemon: HostedDaemon, _ test: Failures) throws {
        let context = BrowserContext(
            owner: UUID().uuidString, list: .new, policy: .permissive,
            enter: { _, _ in BrowserGrant(check: {}, release: {}) }, cancelled: { false })
        let agent = SessionIdentity.detect(environment: ["CODEX_THREAD_ID": "tabs"])
        let caller = area.makeSession(identity: agent, context: context)
        let own = ProfileChoice.sessionDefault("own").name
        let calls: [([String: String], profile: String?)] = [
            (["session": "own"], own), (["session": "gone", "profile": "private"], nil),
            (["session": "shop", "profile": "named", "presentation": "visible"], "named")
        ]
        for (call, profile) in calls {
            let reply = caller.call(call.merging(["action": "tabs", "engine": "chromium"]) { $1 })
            let session = try SessionID(#require(call["session"]))
            let info = waitFor { await daemon.sessions.sessions[session]?.info }
            test.check(info != nil && info?.profile?.rawValue == profile, "\(session): \(reply)")
            test.check(info?.browser.headless == (call["presentation"] == nil), "\(session)")
        }
    }

    /// Runs `body` on a thread of its own with the browser area of a real daemon that starts the fake browser.
    private static func failures(
        _ body: @escaping @Sendable (BrowserArea, HostedDaemon, Failures) throws -> Void
    ) async throws -> [String] {
        try await withCheckedThrowingContinuation { result in
            Thread.detachNewThread {
                result.resume(with: Result {
                    let test = Failures()
                    try withArea { try body($0, $1, test) }
                    return test.found
                })
            }
        }
    }

    private static func withArea(_ body: (BrowserArea, HostedDaemon) throws -> Void) throws {
        let url = URL(fileURLWithPath: "/tmp/limits-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = Bundle(for: LimitsBundleToken.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("ab-fake-browser").path
        try #require(FileManager.default.isExecutableFile(atPath: fake))
        let paths = try AppPaths.resolve(environment: ["BROWSERHUB_HOME": url.path], userHome: url.path)
        let service = AutomatedChromeExtension(
            configuration: try DaemonConfiguration(
                paths: paths, buildID: "fixture", environment: ["BROWSERHUB_AUTOMATED_CHROME": fake]))
        let area = try BrowserArea(home: BrowserHome(folder: url), service: service)
        defer { area.stop() }
        let engine = try #require(service.hostedEngines["automated_chrome"] as? AutomatedChromeEngine)
        try body(area, #require(try engine.currentBackend() as? HostedDaemon))
    }

    private static func limits(_ area: BrowserArea, _ daemon: HostedDaemon, _ test: Failures) throws {
        func code(_ target: [String: Any], _ policy: PolicyConfig) -> String? {
            let context = BrowserContext(
                owner: UUID().uuidString, list: .browserHub, policy: policy,
                enter: { _, _ in BrowserGrant(check: {}, release: {}) }, cancelled: { false })
            let agent = SessionIdentity.detect(environment: ["CODEX_THREAD_ID": "limits"])
            let caller = area.makeSession(identity: agent, context: context)
            let reply = caller.call(["action": "page"].merging(target) { $1 })
            return (reply["structuredContent"] as? [String: Any])?["code"] as? String
        }
        func policy(_ session: SessionID) -> PolicyConfig? {
            waitFor { await daemon.sessions.sessions[session]?.policy.config }
        }

        let limits = PolicyConfig(allowDomains: ["a.test", "b.test"], denyDomains: ["ads.test"], allowEval: false)
        let same = PolicyConfig(allowDomains: ["b.test", "a.test", "a.test"], denyDomains: ["ads.test"])
        let stricter = PolicyConfig(allowDomains: ["a.test"])
        for (name, choice) in [("old", ["engine": "automated_chrome"]), ("new", ["backend": "chromium"])] {
            let target = choice.merging(["session": name]) { $1 }, session = try SessionID(name)
            test.check(code(target, limits) != "policy_blocked")
            test.check(policy(session) == limits, "a missing session opens with the limits of its client")
            test.check(code(target, same) != "policy_blocked")
            test.check(code(target, .permissive) != "policy_blocked")
            test.check(code(target, stricter) == "policy_blocked")
            test.check(policy(session) == limits)

            // The raw commands keep their own rule: a session opened without a policy stays open for them.
            let raw = try SessionID(name + "-raw")
            let opened: Bool = waitFor { (try? await daemon.sessions.open(raw)) != nil }
            test.check(opened)
            let open = target.merging(["session": raw.rawValue]) { $1 }
            test.check(code(open, limits) == "policy_blocked")
            test.check(code(open, .permissive) != "policy_blocked")

            checkEnds(open, test) { code($0, $1 ? limits : .permissive) }
        }
    }
}
