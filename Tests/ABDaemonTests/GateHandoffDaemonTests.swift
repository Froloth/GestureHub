import ABCore
import ABFixtureServer
import ABProtocol
import Foundation
import Testing

@testable import ABDaemon

/// What a gate tells the agent to ask a person for, and the shape of the held-pointer actions of a person
/// in control. No browser starts here: the lease of a session is set directly, and the one test that reads
/// a page attaches to a loopback stand-in.
@Suite(.timeLimit(.minutes(1)))
struct GateHandoffDaemonTests {
    private static let session = SessionID.default

    private static func makeRouter() throws -> Router {
        let paths = try AppPaths.resolve(
            environment: ["BROWSERHUB_HOME": "/nonexistent/froloth-browser-tests"], userHome: "/nonexistent")
        return Router(
            configuration: try DaemonConfiguration(paths: paths, buildID: "test-build", environment: [:]),
            sessions: SessionManager(paths: paths, environment: [:]),
            shutdown: ShutdownRequest())
    }

    /// The error a request ends in, or nil when it succeeds.
    private static func failure(_ router: Router, _ method: String, _ params: JSONValue) async throws -> ABError? {
        var greeted = false
        let hello: JSONValue = ["protocolVersion": .number(Double(ProtocolVersion.current)), "clientBuild": "test"]
        _ = await router.respond(
            to: try RPCCodec.encode(RPCRequest(id: 1, method: "hello", params: hello)), greeted: &greeted)
        let frame = try RPCCodec.encode(RPCRequest(id: 2, method: method, params: params))
        do {
            _ = try await router.respond(to: frame, greeted: &greeted).response.get()
            return nil
        } catch {
            return error
        }
    }

    @Test func aGateNamesBothWaysToTakeOverInsideBrowserHub() throws {
        let work = try SessionID("work")
        for kind in GateKind.allCases {
            let gate = GateInfo(kind: kind, marker: "url:alibaba-punish", tab: .first)
            let paused = GateHandoff.paused(.handoffRequested(.gateDetected(gate)), session: work)
            #expect(paused.code == .humanRequired)
            #expect(paused.message == "a \(kind.rawValue) gate needs a person; the agent is paused")
            let hint = try #require(paused.hint)
            #expect(hint == GateHandoff.hint(session: work))
            #expect(hint.contains("`browserctl tui --session work`"))
            #expect(hint.contains("`browserctl tui --session work --headed`"))
            #expect(hint.contains("`browserctl wait --for human-done`"))
            #expect(paused.details?["gate"] == .string(kind.rawValue))
            #expect(paused.details?["marker"] == "url:alibaba-punish")
            // The hint asks for a person. It never says how to get past the gate without one.
            for word in ["solve", "bypass", "retry", "user agent"] {
                #expect(!hint.lowercased().contains(word), "\(word)")
            }
        }
    }

    @Test func aPersonInControlKeepsTheHintThatWaitsForTheHandback() {
        let held = ControlState.humanControl(owner: .cli, preTakeoverURL: "https://before.test/")
        let paused = GateHandoff.paused(held, session: Self.session)
        let baseHeld = ControlLease.humanRequired(held, session: Self.session)
        #expect(paused.code == baseHeld.code && paused.message == baseHeld.message && paused.hint == baseHeld.hint)
        #expect(paused.hint?.contains("browserctl tui") == false)
        #expect(paused.details?["handoff"] != nil)
        let asked = ControlState.handoffRequested(.agentRequested("please look"))
        let pausedAsked = GateHandoff.paused(asked, session: Self.session)
        let baseAsked = ControlLease.humanRequired(asked, session: Self.session)
        #expect(pausedAsked.code == baseAsked.code && pausedAsked.message == baseAsked.message)
        #expect(pausedAsked.hint == baseAsked.hint)
        #expect(pausedAsked.details?["handoff"] != nil)
    }

    @Test func aPendingGateRefusesAPageActionWithTheHandoffCommands() async throws {
        let router = try Self.makeRouter()
        let gate = GateInfo(kind: .captcha, marker: "frame:alibaba-punish", tab: .first)
        await router.sessions.control.update(Self.session) { lease in _ = lease.request(.gateDetected(gate)) }
        let refused = try await Self.failure(router, "page.click", ["session": "default", "target": "@e1"])
        #expect(refused?.code == .humanRequired)
        #expect(refused?.hint == GateHandoff.hint(session: Self.session))
        #expect(refused?.hint?.contains("`browserctl tui --session default --headed`") == true)
        #expect(refused?.details?["marker"] == "frame:alibaba-punish")
    }

    @Test func theHeldPointerActionsCheckTheirShapeAndThenLookForTheSession() async throws {
        let router = try Self.makeRouter()
        let refusals: [(JSONValue, String)] = [
            (["session": "default", "owner": "cli", "action": "mouseDown", "x": 1],
             "the human action mouseDown requires y"),
            (["session": "default", "owner": "cli", "action": "mouseDragMove", "x": 1, "y": -2],
             "the human action mouseDragMove needs y of 0 or more"),
            (["session": "default", "owner": "cli", "action": "mouseUp", "x": 1, "y": 2, "button": "left"],
             "the human action mouseUp takes no button"),
            (["session": "default", "owner": "cli", "action": "mouseDown", "x": 1, "y": 2, "clickCount": 2],
             "the human action mouseDown takes no clickCount")
        ]
        for (params, message) in refusals {
            let error = try await Self.failure(router, "control.humanInput", params)
            #expect(error?.code == .invalidArguments, "\(message)")
            #expect(error?.message == message)
        }
        for action in ["mouseDown", "mouseDragMove", "mouseUp"] {
            let params: JSONValue = ["session": "default", "owner": "cli", "action": .string(action), "x": 5, "y": 6]
            #expect(try await Self.failure(router, "control.humanInput", params)?.code == .sessionNotFound, "\(action)")
        }
    }

    /// `liveGate` is nil both for a page without a gate and for a page that cannot be read. The holder of
    /// the lease is told which: a page that was not read has not cleared.
    @Test func controlStatusTellsAPageItCouldNotReadFromOneItRead() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("abgate-\(UUID().uuidString.prefix(8))")
        let paths = try AppPaths.resolve(environment: ["BROWSERHUB_HOME": home.path], userHome: home.path)
        let manager = SessionManager(paths: paths, environment: [:])
        let endpoint = try await FakeDevToolsServer.start()
        let work = try SessionID("ext")
        let outcome: Result<Void, any Error>
        do {
            _ = try await manager.connect(work, endpoint: endpoint.browserURL)
            _ = try await manager.takeOver(work, owner: .cli, headed: false)
            // No tab is attached yet, so the page cannot be read.
            let unread = try await manager.controlStatus(of: work, owner: .cli)
            #expect(unread.held == true && unread.liveGate == nil && unread.liveGateChecked == false)

            let router = Router(
                configuration: try DaemonConfiguration(paths: paths, buildID: "test", environment: [:]),
                sessions: manager, shutdown: ShutdownRequest())
            var move = HumanInputParams(session: work, owner: .cli, action: .mouseMove)
            (move.x, move.y) = (10, 10)
            _ = try await router.humanInput(move)
            let read = try await manager.controlStatus(of: work, owner: .cli)
            #expect(read.liveGateChecked == true)
            #expect(read.liveGate == GateInfo(kind: .auth, marker: "url:login.taobao.com", tab: .first))

            // Whoever does not hold the lease has no gate looked for, and is told nothing about it.
            let anonymous = try await manager.controlStatus(of: work, owner: nil)
            let other = try await manager.controlStatus(of: work, owner: ControlOwner("other"))
            #expect(anonymous.liveGateChecked == nil && other.liveGateChecked == nil)
            #expect(try JSONValue(encoding: anonymous)["liveGateChecked"] == nil)
            outcome = .success(())
        } catch {
            outcome = .failure(error)
        }
        await manager.closeAll()
        await endpoint.stop()
        try? FileManager.default.removeItem(at: home)
        try outcome.get()
    }

    @Test func hoverEventWindowIsPerSessionAndResetsOnOtherInput() throws {
        let router = try Self.makeRouter()
        let other = try SessionID("other")
        let now = ContinuousClock.now
        let later = now + .milliseconds(500)
        #expect(router.shouldPublishInput(.mouseMove, session: Self.session, now: now))
        #expect(router.shouldPublishInput(.mouseMove, session: other, now: now))
        #expect(!router.shouldPublishInput(.mouseMove, session: other, now: now + .milliseconds(499)))
        #expect(router.shouldPublishInput(.mouseMove, session: other, now: later))
        #expect(!router.shouldPublishInput(.mouseDragMove, session: other, now: later))
        #expect(router.shouldPublishInput(.mouseMove, session: other, now: later))
        #expect(router.shouldPublishInput(.mouseDown, session: other, now: later))
        #expect(router.shouldPublishInput(.mouseMove, session: other, now: later))
    }

    /// The press and the release of a drag are broadcast; the summary of each names no point.
    @Test func theSummariesOfAHeldPointerNameNoPoint() {
        var down = HumanInputParams(session: Self.session, owner: .cli, action: .mouseDown)
        (down.x, down.y) = (417, 233)
        var up = down
        up.action = .mouseUp
        #expect(CommandEvents.humanInput(down).text == "human pressed viewport")
        #expect(CommandEvents.humanInput(up).text == "human released viewport")
        for event in [CommandEvents.humanInput(down), CommandEvents.humanInput(up)] {
            #expect(event.kind == .humanInput)
            #expect(event.text?.contains("417") == false && event.text?.contains("233") == false)
        }
    }
}
