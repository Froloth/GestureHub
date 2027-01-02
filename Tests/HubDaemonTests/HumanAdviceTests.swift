import ABCore
import ABDaemon
import BrowserKit
import HubCatalog
import Synchronization
import Testing

@testable import HubDaemon

@Suite struct HumanAdviceTests {
    /// `browser command` has only chromium, so no other engine may name it. The old names know no such command.
    @Test func eachEngineNamesWhatWaitsThere() {
        let held = ABError(.humanRequired, "a person controls session work", hint: "wait for the person")
        let backend = FakeBackend()
        backend.lease.withLock { $0 = LeaseEpoch(human: true, epoch: 1) }
        let route = ChromiumBackendRoute(
            chrome: AutomatedChromeEngine(backend: backend),
            environment: ["BROWSERHUB_AUTOMATED_CHROME": "/usr/bin/true"], home: "/nonexistent")
        for list in [ToolList.new, .browserHub] {
            let caller = BrowserContext(
                owner: nil, list: list, policy: .permissive, enter: BrowserContext.standalone.enter) { false }
            BrowserContext.$current.withValue(caller) {
                let web = browserError(held, of: .webkit).message
                #expect(!web.contains("browser command"), "\(web)")
                #expect(web.contains("Return Control") == (list == .new) && web.contains("hint: ") == (list != .new))
                #expect(browserError(held).message.contains("browser wait_human_done") == (list == .new))
                for action in ["page", "click"] {
                    let refusal = #expect(throws: BrowserError.self) {
                        _ = try route.engine(action: action, args: ["session": "work"])
                    }
                    #expect(refusal?.code == "human_required")
                    #expect(refusal?.message.contains("browser wait_human_done") == (list == .new))
                }
            }
        }
    }
}
