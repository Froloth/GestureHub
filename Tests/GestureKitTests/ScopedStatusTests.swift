import Foundation
import Testing
@testable import GestureAutomationServer

@Test func scopedStatusDoesNotRevealFullURLs() async throws {
    let store = connectionStore(), hub = GestureWebHub(store: store)
    hub.controllerFactory = connectionController
    let status = try hub.start(port: 0, token: "private-hub-key")
    defer { hub.stopAndWait(); try? FileManager.default.removeItem(at: store.directory) }
    let other = try hub.createScopedLink(allowControl: true)
    let lease = try store.acquire(.init(udid: "SIM-A", owner: "holder"))
    for control in [false, true] {
        let link = try hub.createScopedLink(allowControl: control)
        for path in ["", "api/status", "missing"] {
            let url = try #require(URL(string: "http://127.0.0.1:\(status.port)/\(path)?token=\(link.token)"))
            let (data, response) = try await URLSession.shared.data(from: url)
            let http = try #require(response as? HTTPURLResponse)
            #expect(http.statusCode == (path == "missing" ? 404 : 200))
            #expect(http.value(forHTTPHeaderField: "Referrer-Policy") == "no-referrer")
            let reply = String(decoding: data, as: UTF8.self) + String(describing: http.allHeaderFields)
            for secret in ["private-hub-key", other.token, lease.token] { #expect(!reply.contains(secret)) }
            if path == "api/status" { #expect(!reply.contains("localURL") && !reply.contains("lanURL")) }
        }
    }
}
