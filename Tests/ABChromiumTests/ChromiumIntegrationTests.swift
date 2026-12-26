import ABCDP
import ABChromium
import ABCore
import ABFixtureServer
import ABSystem
import Foundation
import Synchronization
import Testing

/// Shared resources for tests that drive a real browser.
enum TestBrowser {
    static let executable: BrowserExecutable? = try? BrowserLocator.locate(
        explicitPath: nil, environment: ProcessInfo.processInfo.environment
    ) { FileManager.default.isExecutableFile(atPath: $0) }

    /// Chrome can take several seconds to quit when asked right after startup, and the profile is
    /// thrown away anyway, so tests do not wait for a graceful exit for long.
    static let closeGracePeriod: Duration = .seconds(1)

    /// Launches a headless browser on a throwaway profile, runs `body`, then closes and cleans up.
    static func with<T: Sendable>(_ body: (ChromiumBrowser) async throws -> T) async throws -> T {
        await ChromeLaunchLimiter.shared.acquire()
        let located: BrowserExecutable
        let profile = FileManager.default.temporaryDirectory
            .appendingPathComponent("ab-test-\(UUID().uuidString.prefix(8))").path
        let browser: ChromiumBrowser
        do {
            located = try #require(executable)
            browser = try await ChromiumLauncher.launch(
                ChromiumLaunchOptions(
                    executable: located, userDataDirectory: profile,
                    environment: ProcessInfo.processInfo.environment))
        } catch {
            try? FileManager.default.removeItem(atPath: profile)
            await ChromeLaunchLimiter.shared.release()
            throw error
        }
        do {
            let result = try await body(browser)
            await browser.close(gracePeriod: closeGracePeriod)
            try? FileManager.default.removeItem(atPath: profile)
            await ChromeLaunchLimiter.shared.release()
            return result
        } catch {
            await browser.close(gracePeriod: closeGracePeriod)
            try? FileManager.default.removeItem(atPath: profile)
            await ChromeLaunchLimiter.shared.release()
            throw error
        }
    }
}

/// Collects CDP events so a test can wait for one without missing earlier ones.
final class EventLog: Sendable {
    private let events = Mutex<[CDPEvent]>([])

    init(_ connection: CDPConnection) async {
        let stream = await connection.events()
        Task { [self] in
            for await event in stream {
                events.withLock { $0.append(event) }
            }
        }
    }

    /// Number of events seen so far. Take it before an action to wait for events caused by the action.
    var count: Int { events.withLock { $0.count } }

    /// Returns the first matching event at or after position `start`, waiting for it if needed.
    func first(
        after start: Int = 0,
        where predicate: @escaping @Sendable (CDPEvent) -> Bool
    ) async throws -> CDPEvent {
        try await withDeadline(.seconds(20), clock: ContinuousClock(), what: "CDP event") { [self] in
            while true {
                if let match = events.withLock({ $0.dropFirst(start).first(where: predicate) }) { return match }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }
}

/// The accessible name and DOM identity of one node of `Accessibility.getFullAXTree`.
struct AXButton: Equatable {
    var name: String
    var hasBackendNodeID: Bool
}

func buttons(in tree: JSONValue) -> [AXButton] {
    (tree["nodes"]?.arrayValue ?? []).compactMap { node in
        guard node["role"]?["value"]?.stringValue == "button" else { return nil }
        return AXButton(
            name: node["name"]?["value"]?.stringValue ?? "",
            hasBackendNodeID: node["backendDOMNodeId"]?.intValue != nil)
    }
}

@Suite(.enabled(if: TestBrowser.executable != nil, "no Chromium-family browser is installed"), .serialized)
struct ChromiumIntegrationTests {
    @Test func headlessEnvironmentOnSignalsPage() async throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/signals.html")
        let html = try String(contentsOf: fixture, encoding: .utf8)
        let server = try await FixtureServer.start { path, _ in
            path == "/signals.html" ? FixtureResponse(body: html) : nil
        }
        defer { Task { await server.stop() } }

        try await TestBrowser.with { browser in
            let page = try await browser.activePage()
            _ = try await page.open(try PageURL(parsing: server.url("/signals.html")))
            let webdriver = try await page.eval(expression: "navigator.webdriver", world: .main)
            #expect(webdriver.value == .bool(false))
            try await Task.sleep(for: .milliseconds(300))
            let report = try await page.eval(
                expression: "document.getElementById('signals').textContent", world: .main)
            let text = report.value.stringValue ?? ""
            #expect(text.contains("SIGNALS 0"), "unexpected signals: \(text)")
            #expect(text.contains("webdriver 0"))
            #expect(text.contains("navigator.webdriver false"))
            #expect(text.contains("headlessUA 0"))
            #expect(text.contains("screenSmallerThanWindow 0"))
            let fits = try await page.eval(
                expression: "screen.width >= outerWidth && screen.height >= outerHeight", world: .main)
            #expect(fits.value == .bool(true))
            try await Self.verifyClientHints(page, product: browser.version.product)
        }
    }

    private static func verifyClientHints(_ page: BrowserPage, product: String) async throws {
        let readAgent = """
            async () => ({
              ua: navigator.userAgent,
              hints: await navigator.userAgentData.getHighEntropyValues(
                ['architecture', 'fullVersionList', 'platformVersion'])
            })
            """
        let agent = try await page.eval(expression: "(\(readAgent))()", world: .main).value
        let ua = try #require(agent["ua"]?.stringValue)
        #expect(!ua.contains("HeadlessChrome"))
        #expect(ua.contains("Chrome/"))
        let hints = try #require(agent["hints"])
        #if arch(arm64)
        #expect(hints["architecture"] == .string("arm"))
        #else
        #expect(hints["architecture"] == .string("x86"))
        #endif
        let versions = try #require(hints["fullVersionList"]?.arrayValue)
        let full = try #require(product.split(separator: "/").last)
        #expect(versions.contains { $0["brand"] == "Chromium" && $0["version"] == .string(String(full)) })
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #expect(hints["platformVersion"] == .string("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"))
        let worker = """
            new Promise((resolve, reject) => {
              const source = `(\(readAgent))().then(value => postMessage(value))`;
              const url = URL.createObjectURL(new Blob([source], {type: 'text/javascript'}));
              const worker = new Worker(url);
              URL.revokeObjectURL(url);
              worker.onmessage = event => { worker.terminate(); resolve(event.data); };
              worker.onerror = event => { worker.terminate(); reject(new Error(event.message)); };
            })
            """
        #expect(try await page.eval(expression: worker, world: .main).value == agent)
        _ = try await page.emulateUserAgent("BrowserHubTest/1.0")
        _ = try await page.resetEmulation()
        #expect(try await page.eval(expression: "(\(readAgent))()", world: .main).value == agent)
    }

    /// Read a fresh target over raw CDP, before BrowserPage can apply per-session emulation.
    @Test func browserWideUserAgentPrecedesPageEmulation() async throws {
        try await TestBrowser.with { browser in
            let session = try await Self.attachPage(browser.connection)
            let result = try await browser.connection.send(
                "Runtime.evaluate", params: ["expression": "navigator.userAgent"], sessionID: session)
            let ua = try #require(result["result"]?["value"]?.stringValue)
            #expect(ua.contains("Chrome/"))
            #expect(!ua.contains("HeadlessChrome"))
        }
    }

    @Test func launchAnswersOverThePipeAndClosesCleanly() async throws {
        let (product, status) = try await TestBrowser.with { browser in
            let version = try await browser.connection.send("Browser.getVersion")
            #expect(version["product"]?.stringValue == browser.version.product)
            #expect(!browser.isExternal)
            let process = try #require(browser.process)
            #expect(process.exitStatus == nil)
            return (browser.version.product, process)
        }
        #expect(product.contains("/"))
        // `close()` returned, so the process has been reaped.
        #expect(status.exitStatus != nil)
    }

    @Test func accessibilityTreeCoversShadowRootsAndCrossSiteFrames() async throws {
        let server = try await FixtureServer.start()
        defer { Task { await server.stop() } }

        try await TestBrowser.with { browser in
            let cdp = browser.connection
            let log = await EventLog(cdp)
            let page = try await Self.attachPage(cdp)
            try await Self.verifyShadowRoots(cdp, log: log, page: page, server: server)
            try await Self.verifyFrames(cdp, log: log, page: page, server: server)
        }
    }

    /// Opens a blank target and returns the flat session that drives it.
    private static func attachPage(_ cdp: CDPConnection) async throws -> String {
        let target = try await cdp.send("Target.createTarget", params: ["url": "about:blank"])
        let targetID = try #require(target["targetId"]?.stringValue)
        let attached = try await cdp.send(
            "Target.attachToTarget", params: ["targetId": .string(targetID), "flatten": true])
        let page = try #require(attached["sessionId"]?.stringValue)
        _ = try await cdp.send("Page.enable", sessionID: page)
        _ = try await cdp.send(
            "Target.setAutoAttach",
            params: ["autoAttach": true, "waitForDebuggerOnStart": false, "flatten": true], sessionID: page)
        return page
    }

    private static func navigate(
        _ cdp: CDPConnection,
        log: EventLog,
        page: String,
        to url: String
    ) async throws {
        let mark = log.count
        _ = try await cdp.send("Page.navigate", params: ["url": .string(url)], sessionID: page)
        _ = try await log.first(after: mark) { $0.method == "Page.loadEventFired" && $0.sessionId == page }
    }

    /// Shadow DOM: open and closed roots are both in the tree, with DOM node ids.
    private static func verifyShadowRoots(
        _ cdp: CDPConnection,
        log: EventLog,
        page: String,
        server: FixtureServer
    ) async throws {
        try await navigate(cdp, log: log, page: page, to: server.url("/shadow.html"))
        let shadowTree = try await cdp.send("Accessibility.getFullAXTree", sessionID: page)
        let shadowButtons = buttons(in: shadowTree)
        for name in ["Light action", "Open shadow action", "Closed shadow action"] {
            #expect(shadowButtons.contains(AXButton(name: name, hasBackendNodeID: true)), "missing \(name)")
        }
    }

    /// Frames: the cross-site frame is a separate target reached through its own session.
    private static func verifyFrames(
        _ cdp: CDPConnection,
        log: EventLog,
        page: String,
        server: FixtureServer
    ) async throws {
        try await navigate(cdp, log: log, page: page, to: server.url("/frames.html"))

        let topButtons = buttons(in: try await cdp.send("Accessibility.getFullAXTree", sessionID: page))
        // The tree of the top frame stops at frame boundaries: each frame is fetched on its own.
        #expect(topButtons == [AXButton(name: "Top action", hasBackendNodeID: true)])

        let frameTree = try await cdp.send("Page.getFrameTree", sessionID: page)
        let childFrames = frameTree["frameTree"]?["childFrames"]?.arrayValue ?? []
        // The page session lists only the same-site frame. The cross-site frame is a separate target.
        #expect(childFrames.compactMap { $0["frame"]?["url"]?.stringValue } == [server.url("/inner.html")])
        let sameSite = try #require(
            childFrames.first { $0["frame"]?["url"]?.stringValue?.contains("127.0.0.1") == true })
        let sameSiteFrameID = try #require(sameSite["frame"]?["id"]?.stringValue)
        let sameSiteButtons = buttons(
            in: try await cdp.send(
                "Accessibility.getFullAXTree", params: ["frameId": .string(sameSiteFrameID)], sessionID: page))
        #expect(sameSiteButtons.contains(AXButton(name: "Inner action", hasBackendNodeID: true)))

        let iframeAttached = try await log.first { event in
            event.method == "Target.attachedToTarget" && event.sessionId == page
                && event.params["targetInfo"]?["type"]?.stringValue == "iframe"
        }
        let iframeSession = try #require(iframeAttached.params["sessionId"]?.stringValue)
        let crossSiteButtons = buttons(
            in: try await cdp.send("Accessibility.getFullAXTree", sessionID: iframeSession))
        #expect(crossSiteButtons.contains(AXButton(name: "Inner action", hasBackendNodeID: true)))
    }
}
