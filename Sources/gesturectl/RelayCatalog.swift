import ABCore
import Foundation
import HubCatalog
import HubList
import HubMCP

/// Availability changes help, never the set advertised by a packaged relay.
struct RelayCatalog {
    let identity: String
    let askHost: Bool

    init(_ hello: Hello, _ welcome: Welcome?) {
        let version = welcome?.versions.catalog ?? hello.versions.catalog
        identity = (hello.list == .new ? "all/" : "simulator/") + version
        askHost = welcome != nil && (hello.list == .new || version != hello.versions.catalog)
    }

    /// Use only before dispatch or for metadata. Never replay a lost tool call.
    static func offline(_ call: RelayCall, hello: Hello, host: AppHost, failure: Error? = nil) throws -> Data? {
        guard hello.list == .new, call.metadata || call.method == "tools/call" else { return nil }
        let state = host.fallback.state(host, client: hello.versions, failure: failure)
        let list = try HostedList.make(appVersion: hello.versions.app, browserHelp: { _ in state },
                                       macHelp: { _ in state })
        let router = JoinedRouter(list: list, server: hello.versions, client: hello.versions)
        switch router.route(call.message) {
        case .ignore, .call(.simulator, _): return nil
        case .reply(let reply): return reply.response
        case .call:
            let result: [String: Any] = ["isError": true, "content": [["type": "text", "text": state.text]],
                                         "structuredContent": ProgramContract.error("unavailable", state.text)]
            return try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": call.id, "result": result])
        }
    }

    /// Keep a bad browser option local until a browser call. No other area acquires its limits.
    static func configure(_ hello: inout Hello, environment: [String: String]) -> String? {
        guard hello.list == .new else {
            hello.browserHome = nil
            return nil
        }
        var browser = Hello.Browser(starts: nil)
        if let pin = environment["BROWSERHUB_AUTOMATED_CHROME"], !pin.isEmpty {
            browser.pin = URL(fileURLWithPath: pin).path
        }
        do {
            let policy = try PolicyConfig.fromEnvironment(environment)
            browser.allow = policy.allowDomains
            browser.deny = policy.denyDomains
            browser.noEval = !policy.allowEval
            hello.browser = browser
            return nil
        } catch { return error.message }
    }
}
