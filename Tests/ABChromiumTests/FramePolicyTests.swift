import ABCDP
import ABChromium
import ABCore
import ABFixtureServer
import Testing

/// Observe the events used by interception and telemetry, including events discarded by policy.
func framePolicyEvents() async throws {
    let server = try await FixtureServer.start { path, port in
        switch path {
        case "/main":
            FixtureResponse(body: """
                <iframe src="/inner"></iframe>
                <iframe src="http://localhost:\(port)/denied"></iframe>
                """)
        case "/inner": FixtureResponse(body: "<img src='/inside'>")
        default: FixtureResponse(body: "fixture")
        }
    }
    do {
        try await TestBrowser.with { browser in
            let events = await EventLog(browser.connection)
            let page = try await browser.activePage()
            let policy = try PolicyEngine(PolicyConfig(denyDomains: ["localhost"]))
            _ = try await page.addRoute(try RoutePattern(parsing: "*"), action: .continue, policy: policy)
            _ = try await page.open(try PageURL(parsing: server.url("/main")))
            let parent = try await events.first { event in
                event.method == "Fetch.requestPaused"
                    && event.params["request"]?["url"]?.stringValue == server.url("/main")
            }
            let blocked = try await events.first { event in
                event.method == "Fetch.requestPaused"
                    && event.params["request"]?["url"]?.stringValue == server.url("/denied", host: "localhost")
            }
            #expect(blocked.sessionId == parent.sessionId)
            #expect(blocked.params["resourceType"]?.stringValue == "Document")
            let request = try #require(blocked.params["networkId"]?.stringValue)
            let failure = try await events.first { event in
                event.method == "Network.loadingFailed" && event.params["requestId"]?.stringValue == request
            }
            #expect(failure.params["errorText"]?.stringValue?.contains("BLOCKED_BY_CLIENT") == true)
            let image = try await events.first { event in
                event.method == "Network.requestWillBeSent"
                    && event.params["request"]?["url"]?.stringValue == server.url("/inside")
            }
            #expect(image.params["documentURL"]?.stringValue == server.url("/inner"))
        }
    } catch {
        await server.stop()
        throw error
    }
    await server.stop()
}
