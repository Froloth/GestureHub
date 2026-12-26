import ABCore
@testable import ABWebKit
import AppKit
import BrowserKit
import Synchronization
import Testing
import WebKit

@MainActor
@Suite(.serialized)
struct MainHopTests {
    private struct Hop {
        let name: String
        var left = false, owed = false
    }

    private final class Trace: Sendable {
        let ran = Mutex<[String]>([]), codes = Mutex<[String: ErrorCode]>([:])
    }

    nonisolated private static func context(cancelled: Bool) -> BrowserContext {
        BrowserContext(
            owner: "connection", list: BrowserContext.standalone.list, policy: .permissive,
            enter: BrowserContext.standalone.enter) { cancelled }
    }

    /// A caller that stays. `asked` runs on the waiting thread each time after it waited, with the number of the time.
    nonisolated private static func context(asked: @escaping @Sendable (Int) -> Void) -> BrowserContext {
        let count = Mutex(0)
        return BrowserContext(
            owner: "connection", list: BrowserContext.standalone.list, policy: .permissive,
            enter: BrowserContext.standalone.enter
        ) {
            if !Thread.isMainThread { asked(count.withLock { $0 += 1; return $0 }) }
            return false
        }
    }

    private func hold(until semaphore: DispatchSemaphore) { semaphore.wait() }
    private func holdMain(for time: TimeInterval) { Thread.sleep(forTimeInterval: time) }

    private func drainMain() async {
        await withCheckedContinuation { drained in DispatchQueue.main.async { drained.resume() } }
    }

    /// Blocks the main thread until every hop gave up, as a busy app does.
    private func holdMain(while hops: [Hop], _ trace: Trace) {
        let answered = DispatchSemaphore(value: 0)
        for hop in hops {
            Thread.detachNewThread {
                BrowserContext.$current.withValue(Self.context(cancelled: hop.left)) {
                    do throws(ABError) {
                        try MainHop.sync(seconds: 0.05, owed: hop.owed) { () in
                            trace.ran.withLock { $0.append(hop.name) }
                        }
                    } catch {
                        trace.codes.withLock { $0[hop.name] = error.code }
                    }
                }
                answered.signal()
            }
        }
        for _ in hops { answered.wait() }
    }

    /// The main thread comes back after the caller left or its time ran out. Only what is owed still runs.
    @Test func workThatComesTooLateNeverBegins() async {
        let trace = Trace()
        let hops = [Hop(name: "late"), Hop(name: "left", left: true), Hop(name: "release", left: true, owed: true)]
        holdMain(while: hops, trace)
        // The main queue is in order, so the work of every hop had its turn before this.
        await drainMain()
        #expect(trace.ran.withLock { $0 } == ["release"])
        #expect(trace.codes.withLock { $0 } == ["late": .timeout, "left": .interrupted, "release": .interrupted])
    }

    /// The time ran out, and the main thread comes back before the waiting thread could say so.
    @Test func theMainThreadAsksTheClockItself() async {
        let trace = Trace(), late = DispatchSemaphore(value: 0), drained = DispatchSemaphore(value: 0)
        let ended = DispatchSemaphore(value: 0)
        let context = Self.context { time in
            guard time == 1 else { return }
            late.signal()
            drained.wait()
        }
        Thread.detachNewThread {
            BrowserContext.$current.withValue(context) {
                do throws(ABError) {
                    try MainHop.sync(seconds: 0) { () in trace.ran.withLock { $0.append("take") } }
                } catch {
                    trace.codes.withLock { $0["take"] = error.code }
                }
            }
            ended.signal()
        }
        hold(until: late)
        await drainMain()
        drained.signal()
        hold(until: ended)
        #expect(trace.ran.withLock { $0 }.isEmpty)
        #expect(trace.codes.withLock { $0 } == ["take": .timeout])
    }

    /// The main thread is late with the end of a press. The turn stays with the call until the view has it.
    @Test func aReleaseKeepsItsTurnUntilItIsDelivered() async {
        let trace = Trace(), late = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        // A call that gave up asks only once, and it signals at its end.
        let context = Self.context { time in if time == 2 { late.signal() } }
        Thread.detachNewThread {
            BrowserContext.$current.withValue(context) {
                do throws(ABError) {
                    try MainHop.run(seconds: 0, delivers: true) { finish in
                        trace.ran.withLock { $0.append("up") }
                        finish(.success(()))
                    }
                } catch {
                    trace.codes.withLock { $0["up"] = error.code }
                }
            }
            trace.ran.withLock { $0.append("turn free") }
            late.signal()
            ended.signal()
        }
        hold(until: late)
        await drainMain()
        hold(until: ended)
        #expect(trace.ran.withLock { $0 } == ["up", "turn free"])
    }

    /// The call that stays after its deadline looks 40 times a second, not all the time.
    @Test func aCallThatStaysRestsBetweenItsLooks() async {
        let looks = Atomic(0), ended = DispatchSemaphore(value: 0), start = ContinuousClock.now
        let context = Self.context { time in looks.store(time, ordering: .relaxed) }
        Thread.detachNewThread {
            BrowserContext.$current.withValue(context) {
                do throws(ABError) { try MainHop.run(seconds: 0, delivers: true) { $0(.success(())) } } catch {}
            }
            ended.signal()
        }
        holdMain(for: 0.3)
        let count = looks.load(ordering: .relaxed), held = ContinuousClock.now - start
        await drainMain()
        hold(until: ended)
        #expect(count > 0)
        #expect(count <= Int(held / .milliseconds(25)) + 1)
    }

    private func key(_ type: String, _ host: WebKitHost, commands: [String] = []) -> Bool {
        let dispatch = ActionDispatch()
        var params: [String: Any] = ["type": type, "key": "a", "code": "KeyA", "modifiers": 0]
        if !commands.isEmpty { params["commands"] = commands }
        let encoded = (try? JSONSerialization.data(withJSONObject: params)) ?? Data()
        WebKitCommands.run(
            "Input.dispatchKeyEvent", encoded, target: (host, "keys"), admission: (nil, dispatch)) { _ in }
        return dispatch.expire()
    }

    /// A release names the editing command of its press. It never runs one, and without a press it does nothing.
    @Test func aReleaseEndsOnlyThePressOfItsView() throws {
        let host = WebKitHost(home: "")
        let session = try host.open("keys", presentation: .offscreen, profile: .privateContext)
        defer { host.closeAll() }
        #expect(!key("keyUp", host, commands: ["selectAll"]))
        #expect(key("rawKeyDown", host, commands: ["selectAll"]))
        #expect(!key("keyUp", host, commands: ["selectAll"]), "the command ran as a menu command, no key is down")
        let pressed = try session.view()
        #expect(key("keyDown", host))
        #expect(session.keyDown === pressed)
        session.select(session.addTab().id)
        #expect(try session.view() !== pressed)
        #expect(key("keyUp", host), "it goes to the view where the key is down")
        #expect(session.keyDown == nil)
        #expect(!key("keyUp", host))
    }

    /// A person takes the session while the button of an agent is down. The button still goes up, once, in the page
    /// where it went down.
    @Test("browser-R15 result: webkit") func aButtonGoesUpAfterATakeover() async throws {
        let host = WebKitHost(home: "")
        let session = try host.open("keys", presentation: .offscreen, profile: .privateContext)
        defer { host.closeAll() }
        func mouse(_ type: String) -> Bool {
            let dispatch = ActionDispatch(), params: [String: Any] = ["type": type, "x": 5, "y": 5, "clickCount": 1]
            let encoded = (try? JSONSerialization.data(withJSONObject: params)) ?? Data()
            WebKitCommands.run(
                "Input.dispatchMouseEvent", encoded, target: (host, "keys"),
                admission: (session.control.generation, dispatch)) { _ in }
            return dispatch.expire()
        }
        let pressed = try session.view()
        let page = "addEventListener('mouseup', () => { document.title += 'up' }); document.title = ''; 0"
        _ = try await pressed.evaluateJavaScript(page)
        #expect(!mouse("mouseReleased"), "no button is down")
        #expect(mouse("mousePressed"))
        #expect(session.buttonDown === pressed)
        try session.control.take(owner: "person")
        #expect(!mouse("mousePressed"), "the person has the session")
        #expect(mouse("mouseReleased"))
        #expect(session.buttonDown == nil)
        #expect(!mouse("mouseReleased"))
        var title = ""
        for _ in 0..<100 where title.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            title = try await pressed.evaluateJavaScript("document.title") as? String ?? ""
        }
        #expect(title == "up")
    }
}
