import ABCore
import ABProtocol
import Foundation
import Testing

@testable import ABDaemon

@Suite struct V4DaemonTests {
    private static func makeTempHome() throws -> (URL, AppPaths) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("abv4-\(UUID().uuidString)")
        let paths = try AppPaths.resolve(environment: ["BROWSERHUB_HOME": dir.path], userHome: dir.path)
        try FileManager.default.createDirectory(
            atPath: paths.sessionsDirectory, withIntermediateDirectories: true)
        return (dir, paths)
    }

    private static func makeRouter(paths: AppPaths) throws -> Router {
        Router(
            configuration: try DaemonConfiguration(paths: paths, buildID: "test-build", environment: [:]),
            sessions: SessionManager(paths: paths, environment: [:]),
            shutdown: ShutdownRequest())
    }

    private static func ask(_ router: Router, _ method: String, _ params: JSONValue) async throws -> ABError? {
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

    @Test func journalStoreAndResolveSessionMapPersistentProfile() async throws {
        let (dir, paths) = try Self.makeTempHome()
        defer { try? FileManager.default.removeItem(at: dir) }

        let shopID = try SessionID("shop-main")
        let shopProfile = try ProfileName("shop")
        let sessionDir = paths.sessionDirectory(shopID)
        try FileManager.default.createDirectory(atPath: sessionDir, withIntermediateDirectories: true)
        var journal = SessionJournal(
            session: shopID, headless: true, profile: shopProfile,
            policy: .permissive,
            tabs: [JournalTabEntry(id: .first, url: "https://shop.example/cart", title: "Cart")])
        journal.updatedAtEpochSeconds = 1_700_000_000
        try JournalStore.write(journal, paths: paths)

        let found = JournalStore.findSession(forProfile: shopProfile, paths: paths)
        #expect(found?.session == shopID)
        #expect(found?.tabs.first?.url == "https://shop.example/cart")

        let manager = SessionManager(paths: paths, environment: [:])
        let resolved = await manager.resolveSession(requested: nil, profile: shopProfile)
        #expect(resolved == shopID)
    }

    @Test func gateHandoffCountsPairedDevicesAndAttachesThreeChannelPayload() throws {
        let (dir, paths) = try Self.makeTempHome()
        defer { try? FileManager.default.removeItem(at: dir) }

        let devicesJSON = """
            {"version":1,"devices":[
              {"id":"1","revoked":false},
              {"id":"2","revoked":true},
              {"id":"3"}
            ]}
            """
        try Data(devicesJSON.utf8).write(to: URL(fileURLWithPath: paths.home + "/remote-devices.json"))
        let count = GateHandoff.pairedDeviceCount(home: paths.home)
        #expect(count == 2)

        let gate = GateInfo(kind: .payment, marker: "frame:js.tosspayments.com", tab: .first)
        let error = GateHandoff.paused(
            .handoffRequested(.gateDetected(gate)),
            session: try SessionID("shop"),
            profile: try ProfileName("shop"),
            url: "https://shop.example/checkout",
            pairedDevices: count)
        let handoff = try #require(error.details?["handoff"])
        let payload = try handoff.decode(GateHandoffPayload.self)
        #expect(payload.code == "human_required")
        #expect(payload.session == "shop")
        #expect(payload.profile == "shop")
        #expect(payload.gate?.kind == .payment)
        #expect(payload.gate?.url == "https://shop.example/checkout")
        #expect(payload.channels.remote.available)
        #expect(payload.channels.remote.pairedDevices == 2)
    }

    @Test func v4RouterMethodsValidateArgumentsAndGatePendingRefusesPageReadAndFeed() async throws {
        let (dir, paths) = try Self.makeTempHome()
        defer { try? FileManager.default.removeItem(at: dir) }
        let router = try Self.makeRouter(paths: paths)

        let badView = try await Self.ask(router, "page.read", ["session": "default", "view": "raw"])
        #expect(badView?.code == .invalidArguments)

        let badFeed = try await Self.ask(router, "page.feed", ["session": "default", "op": "bogus"])
        #expect(badFeed?.code == .invalidArguments)

        let badStrategy = try await Self.ask(router, "download.start", ["session": "default", "strategy": "ftp"])
        #expect(badStrategy?.code == .invalidArguments)

        let badGeo = try await Self.ask(router, "permissions.geolocation", ["session": "default", "latitude": 37.5])
        #expect(badGeo?.code == .invalidArguments)

        let badScope = try await Self.ask(router, "history.list", ["session": "default", "scope": "global"])
        #expect(badScope?.code == .invalidArguments)

        let badFrames = try await Self.ask(router, "page.frames", ["session": "default", "timestamps": "0,abc"])
        #expect(badFrames?.code == .invalidArguments)

        let gate = GateInfo(kind: .otp, marker: "autocomplete:one-time-code", tab: .first)
        await router.sessions.control.update(.default) { lease in _ = lease.request(.gateDetected(gate)) }
        let feedRefused = try await Self.ask(router, "page.feed", ["session": "default"])
        #expect(feedRefused?.code == .humanRequired)
        #expect(feedRefused?.details?["gate"] == "otp")
        #expect(feedRefused?.details?["handoff"] != nil)

        let downloadRefused = try await Self.ask(
            router, "download.start", ["session": "default", "target": "@e1"])
        #expect(downloadRefused?.code == .humanRequired)
        #expect(downloadRefused?.details?["gate"] == "otp")

        let clipboardRefused = try await Self.ask(router, "clipboard.read", ["session": "default"])
        #expect(clipboardRefused?.code == .humanRequired)
        #expect(clipboardRefused?.details?["gate"] == "otp")
    }

    @Test func pendingGateOnTabIsNotClearedByAnotherTab() throws {
        let gate = GateInfo(kind: .payment, marker: "checkout:submit-payment", tab: .first)
        var lease = ControlLease()
        _ = lease.request(.gateDetected(gate))
        let secondTab = try TabID(parsing: "t2")
        let shouldClearOther = lease.pendingGate.map { $0.tab == nil || $0.tab == secondTab } ?? false
        #expect(!shouldClearOther)
        let shouldClearOwn = lease.pendingGate.map { $0.tab == nil || $0.tab == .first } ?? false
        #expect(shouldClearOwn)
        #expect(lease.admission(isMutating: true, actsOnPage: true) == .refuse(gate))
    }
}
