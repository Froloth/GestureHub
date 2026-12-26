@testable import BrowserKit
import Foundation
import HubCatalog
import Synchronization
import Testing

/// What `help` says about now. It knows, or it says what the first use decides.
struct BrowserStateTests {
    /// Everything that a probe can see is there.
    private static var complete: BrowserProbe {
        var probe = BrowserProbe()
        probe.sessions = { [] }
        probe.extensions = { [.init(id: "one", compatible: true)] }
        probe.hasChrome = { true }
        probe.automation = { 0 }
        probe.hasAccessibility = { true }
        probe.hasScreen = { true }
        return probe
    }

    private static func text(_ engine: String, _ needs: [Requirement], old: Bool = true,
                             _ change: (inout BrowserProbe) -> Void = { _ in }) -> String {
        var probe = complete
        change(&probe)
        return BrowserState(probe, on: old ? .browserHub : .new) { _ in .available }
            .live([.engine([engine])] + needs).text
    }

    /// Each need of each action has a state, and what nobody knows is not guessed.
    @Test func everyNeedIsKnown() {
        for operation in BrowserOperation.all {
            for engine in operation.engines {
                for old in [true, false] where old || engine != "automated_chrome" {
                    let needs = operation.requirements(engine, old: old)
                    let found = Self.text(engine, needs, old: old)
                    #expect(found != LiveState.unknown.text, "\(operation.action) \(engine)")
                    let blind = BrowserState(BrowserProbe(), on: old ? .browserHub : .new).live([.engine([engine])] + needs)
                    if engine == "apple_events" { #expect(blind != .available, "\(operation.action)") }
                }
            }
        }
        #expect(Self.text("chromium", [.state("something new")]) == LiveState.unknown.text)
        #expect(BrowserState(Self.complete, on: .new).live([BrowserNeed.chromium]) == .unknown)
    }

    @Test func aMissingBrowserNamesItsCure() {
        let refusal = BrowserProbe.Refusal("no browser", cure: "The person runs browserctl install")
        let missing = Self.text("chromium", [BrowserNeed.chromium]) { $0.start { .failure(refusal) } }
        #expect(missing == "not now: no browser. The person runs browserctl install")
        let installed = Self.text("chromium", [BrowserNeed.chromium]) {
            $0.start { .success(.init("/Applications/X.app", isPinned: false)) }
        }
        #expect(installed.hasPrefix("not now: no pinned Chromium is installed, and /Applications/X.app"))
        let any = Self.text("automated_chrome", [BrowserNeed.anyChrome]) {
            $0.start { .success(.init("/Applications/X.app", isPinned: false)) }
        }
        #expect(any == "available")
        #expect(Self.text("devtools", [BrowserNeed.chrome]) { $0.hasChrome = { false } }
            .hasPrefix("not now: Google Chrome is not installed"))
    }

    @Test func sessionsAndTheirPersonAreNamed() {
        let rows = [
            BackendSessionRow(backend: "chromium", session: "shop", detail: "headless · private", person: "terminal"),
            BackendSessionRow(backend: "webkit", session: "news", detail: "offscreen · a", person: nil)
        ]
        #expect(Self.text("chromium", [BrowserNeed.session]).hasPrefix("not now: no chromium session is open"))
        #expect(Self.text("chromium", [BrowserNeed.session]) { $0.sessions = { rows } }
            == "available in part: only for an open session: shop")
        #expect(Self.text("automated_chrome", [BrowserNeed.control]) { $0.sessions = { rows } }
            .hasPrefix("available in part: a person controls session shop"))
        #expect(Self.text("webkit", [BrowserNeed.control]) { $0.sessions = { rows } } == "available")
        #expect(Self.text("webkit", [BrowserNeed.visible]) { $0.sessions = { rows } }
            .hasPrefix("available in part: session news is offscreen and refuses it"))
        #expect(Self.text("webkit", [BrowserNeed.visible]).hasPrefix("unknown until first use: a new session needs"))
        #expect(Self.text("chromium", [BrowserNeed.control]) { $0.sessions = { nil } }
            == "unknown until first use: the browser service did not say which sessions are open")
        let looks = Mutex(0)
        _ = Self.text("chromium", [BrowserNeed.session, BrowserNeed.control]) {
            $0.sessions = { looks.withLock { $0 += 1 }; return rows }
        }
        #expect(looks.withLock { $0 } == 1)
    }

    /// The pinned route refuses each call of a session whose browser crashed, until its quit. Only the new list has
    /// that quit under the same engine.
    @Test func aCrashedSessionNeedsItsQuitFirst() {
        let dead = BackendSessionRow(backend: "chromium", session: "shop", detail: "headless · a", person: "terminal",
                                     isCrashed: true)
        func state(_ action: String, _ engine: String = "chromium", old: Bool = false) -> String {
            let operation = BrowserOperation.all.first { $0.action == action }!
            return Self.text(engine, operation.requirements(engine, old: old).filter {
                if case .approval = $0 { false } else { true }
            }, old: old) { $0.sessions = { [dead] } }
        }
        #expect(state("quit") == "available in part: only for an open session: shop")
        let first = "available in part: the browser of session shop crashed, so there the call is refused until browser "
            + "quit with engine "
        for action in ["tabs", "open", "page", "click"] { #expect(state(action) == first + "chromium", "\(action)") }
        #expect(state("control") == "available in part: only for an open session: shop")
        #expect(state("tabs", old: true) == first + "automated_chrome")
        #expect(state("quit", old: true).contains("so there the call is refused until browser quit with engine automated"))
        // That engine starts a new browser in it.
        #expect(state("page", "automated_chrome", old: true) == "available")
    }

    /// `control` and `capabilities` start no Chromium. Only the pin of a client stops them.
    @Test func twoActionsNeedNoChromium() {
        for action in ["control", "capabilities"] {
            let operation = BrowserOperation.all.first { $0.action == action }!
            for old in [true, false] {
                func state(_ change: @escaping (inout BrowserProbe) -> Void) -> String {
                    Self.text("chromium", operation.requirements("chromium", old: old), old: old) {
                        $0.sessions = { [BackendSessionRow(backend: "chromium", session: "a", detail: "", person: nil)] }
                        $0.start { .success(.init("/Applications/X.app", isPinned: false)) }
                        change(&$0)
                    }
                }
                #expect(!state { _ in }.hasPrefix("not now"), "\(action)")
                #expect(state { $0.pin = { .init("another pin", cure: "Use the same") } }
                    == "not now: another pin. Use the same", "\(action)")
            }
        }
    }

    @Test func theExtensionOfAnotherInstallationIsNoneOfOurs() {
        func state(_ all: [BrowserProbe.Extension]?, old: Bool = true) -> String {
            Self.text("extension", [BrowserNeed.connected], old: old) { $0.extensions = { all } }
        }
        let own = BrowserProbe.Extension(id: "one", compatible: true)
        let second = BrowserProbe.Extension(id: "two", compatible: true)
        let foreign = BrowserProbe.Extension(id: "far", compatible: false)
        #expect(state([own]) == "available")
        #expect(state([]).hasPrefix("not now: no BrowserHub extension is connected"))
        #expect(state([foreign]).hasPrefix("not now: the connected extension belongs to another installation"))
        #expect(state([own, second]) == "available in part: only with profile, one of one, two")
        #expect(state([own, second], old: false) == "available in part: only with extension_profile, one of one, two")
        #expect(state(nil) == "unknown until first use: the extension did not answer in time")
    }

    @Test func permissionsAreReadAndNeverGuessed() {
        func automation(_ status: Int32?) -> String {
            Self.text("apple_events", [BrowserNeed.automation]) { $0.automation = { status } }
        }
        #expect(automation(0) == "available")
        #expect(automation(-1743).hasPrefix("not now: the person did not allow GestureHub to control Google Chrome"))
        #expect(automation(-1744) == "unknown until first use: macOS asks the person once for Google Chrome, the default browser")
        #expect(automation(-600).contains("is not open. macOS can ask the person for it once"))
        for other: Int32 in [-1712, -1, 5] {
            #expect(automation(other) == "unknown until first use: only a call shows whether macOS lets GestureHub control "
                + "Google Chrome, the default browser")
        }
        #expect(automation(nil).hasPrefix("unknown until first use: only the running browser service knows"))
        for (value, start) in [(true, "available"), (false, "not now: the permission Accessibility is missing"),
                               (nil, "unknown until first use: only the running browser service knows")] as [(Bool?, String)] {
            #expect(Self.text("apple_events", [BrowserNeed.accessibility]) { $0.hasAccessibility = { value } }.hasPrefix(start))
        }
        // The new list can choose a menu option by script, so there the rest of fill still works.
        #expect(Self.text("apple_events", [BrowserNeed.typing], old: false) { $0.hasAccessibility = { false } }
            .hasPrefix("available in part: only with option, because the permission Accessibility is missing"))
        #expect(Self.text("apple_events", [BrowserNeed.uncovered]) { $0.input = .init("no real input", cure: "Reopen") }
            == "not now: no real input. Reopen")
    }

    /// The person is asked on the new list only, and the service stands before every engine.
    @Test func approvalAndServiceCount() {
        let need = BrowserNeed.approvals["devtools"]!
        let state = BrowserState(Self.complete, on: .new) { _ in .open("the person is asked") }
        #expect(state.live([.engine(["devtools"]), need]) == .open("the person is asked"))
        #expect(state.live([.engine(["devtools"]), .approval("another question")]) == .unknown)
        #expect(Self.text("chromium", []) { $0.service = { .unavailable(reason: "no app", cure: "Open it") } }
            == "not now: no app. Open it")
        #expect(Self.text("chromium", []) { $0.service = { .open("the call opens GestureHub") } }
            == "unknown until first use: the call opens GestureHub")
    }

    /// Two connections ask the same at once. Each gets its own answer, one after the other.
    @Test func aQuestionWaitsForItsTurn() async {
        let patience = Patience(limit: .seconds(30)), running = Mutex(0), most = Mutex(0)
        let answers = await withTaskGroup(of: Int?.self) { group in
            for number in 0..<3 {
                group.addTask {
                    await withCheckedContinuation { result in
                        Thread.detachNewThread {
                            result.resume(returning: patience.ask("same") {
                                let now = running.withLock { $0 += 1; return $0 }
                                most.withLock { $0 = max($0, now) }
                                usleep(20_000)
                                running.withLock { $0 -= 1 }
                                return number
                            })
                        }
                    }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(Set(answers) == [0, 1, 2] && most.withLock { $0 } == 1)
    }

    /// A question that hangs costs its limit once. Nobody asks it again, and the other questions go on.
    @Test func aQuestionHasThreeTenthsOfASecond() {
        let patience = Patience(), release = DispatchSemaphore(value: 0), asked = Mutex(0), clock = ContinuousClock()
        let first = clock.measure {
            #expect(patience.ask("slow") { () -> Int? in asked.withLock { $0 += 1 }; release.wait(); return 1 } == nil)
        }
        #expect(first >= .milliseconds(290) && first < .seconds(2))
        let second = clock.measure { #expect(patience.ask("slow") { () -> Int? in asked.withLock { $0 += 1 }; return 2 } == nil) }
        #expect(second < .milliseconds(200))
        #expect(asked.withLock { $0 } == 1)
        #expect(patience.ask("other") { 3 } == 3)
        release.signal()
        var answer: Int?
        for _ in 0..<100 where answer == nil {
            answer = patience.ask("slow") { 4 }
            if answer == nil { usleep(10_000) }
        }
        #expect(answer == 4)
    }
}
