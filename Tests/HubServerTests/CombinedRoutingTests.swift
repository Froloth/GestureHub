import Foundation
import HubList
import HubMCP
@testable import HubServer
import Testing

struct CombinedRoutingTests {
    private let router: JoinedRouter

    init() throws {
        let list = try HostedList.make(areas: Set(CombinedList.Area.allCases), appVersion: "5")
        var client = Versions(app: "4")
        client.catalog = "old"
        router = JoinedRouter(list: list, server: Versions(app: "5"), client: client)
    }

    private func route(_ name: String, _ input: [String: Any]) -> JoinedRouter.Decision {
        router.route(["id": 17, "method": "tools/call",
                      "params": ["name": name, "arguments": input], "mac-cu": "hello"])
    }

    @Test func onlyTheSelectedWorkerReceivesTheCall() throws {
        func check(_ name: String, _ input: [String: Any], _ expected: CombinedList.Area) throws {
            guard case let .call(area, data) = route(name, input) else {
                Issue.record("Did not route \(name)")
                return
            }
            #expect(area == expected)
            let frame = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(frame["id"] as? Int == 17)
            #expect(frame["mac-cu"] == nil)
        }
        try check("device", ["action": "list"], .simulator)
        try check("browser", ["action": "tabs", "engine": "webkit"], .browser)
        try check("get_app_state", ["app": "A"], .mac)
        try check("act", [:], .mac)
        try check("tutor", ["action": "status"], .mac)
    }

    @Test func nullIsAnEmptyObject() throws {
        let request: [String: Any] = ["id": 1, "method": "tools/call",
                                      "params": ["name": "act", "arguments": NSNull()] as [String: Any]]
        guard case .call(.mac, let data) = router.route(request) else { Issue.record("Rejected null"); return }
        let frame = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let params = try #require(frame["params"] as? [String: Any])
        #expect((params["arguments"] as? [String: Any])?.isEmpty == true)
    }

    @Test func matchingCatalogsOmitVersionAdvice() throws {
        let versions = Versions(app: "5")
        let local = try JoinedRouter(list: HostedList.make(appVersion: "5"), server: versions, client: versions)
        let message: [String: Any] = ["id": 1, "method": "tools/call", "params": ["name": "missing"]]
        guard case .reply(let reply) = local.route(message) else { Issue.record("Unknown tool routed"); return }
        let text = try #require(String(data: reply.response, encoding: .utf8))
        #expect(text.contains("isError") && !text.contains("Client GestureHub"))
    }

    @Test func badCallsStayOffTheWorkers() throws {
        for decision in [route("brower", [:]), route("browser", ["action": "tabs"]),
                         route("browser", ["action": "missing"]), route("device", ["action": "missing"]),
                         route("help", ["wrong": 1])] {
            guard case .reply(let reply) = decision else { Issue.record("Dispatched invalid call"); continue }
            let text = try #require(String(data: reply.response, encoding: .utf8))
            #expect(text.contains("Client GestureHub 4") && text.contains("Server GestureHub 5"))
            #expect(text.contains("isError"))
        }
        for method in ["browserctl/control", "mac-cu/control"] {
            guard case .reply(let reply) = router.route(["method": method, "id": 1]) else {
                Issue.record("Dispatched \(method)")
                continue
            }
            #expect(String(data: reply.response, encoding: .utf8)?.contains("-32601") == true)
        }
    }
}
