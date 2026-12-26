import ABCore
import ABFixtureServer
import Testing

@testable import ABChromium

@Suite struct GateRegionTests {
    private let box = ViewportRect(x: 40, y: 50, width: 80, height: 60)

    @Test func theGridExpandsTheAnchorWithoutIncludingOrdinaryFrames() {
        let evidence = BrowserPage.gateEvidence(from: [
            "frames": [
                "https://example.test/", "https://www.google.com/recaptcha/api2/anchor",
                "https://recaptcha.net/recaptcha/enterprise/bframe", "https://example.test/recaptcha/api2/bframe"
            ],
            "frameRects": [[0, 0, 900, 800], [40, 50, 80, 60], [70, 10, 100, 50], [1, 2, 400, 300]]
        ])
        #expect(GateDetector.region(evidence) == ViewportRect(x: 40, y: 10, width: 130, height: 100))
    }

    @Test(arguments: [
        "https://challenges.cloudflare.com/", "https://hcaptcha.com/", "https://g.alicdn.com/nocaptcha/",
        "https://static.geetest.com/", "https://www.aliexpress.com/_____tmd_____/punish",
        "https://accounts.google.com/ServiceLogin"
    ])
    func markersTakePriorityOverFrames(url: String) {
        var evidence = GateEvidence(frameURLs: [url], markers: ["auth"])
        evidence.frameRects = [box]
        evidence.markerRects = [ViewportRect(x: 0, y: 0, width: 7, height: 15)]
        #expect(GateDetector.region(evidence) == box)
        evidence.markerRects = [box.padded(by: 10)]
        #expect(GateDetector.region(evidence) == box.padded(by: 10))
    }

    @Test func malformedBoundsPreserveIndicesAndMissingBoundsUseTheViewport() {
        let evidence = BrowserPage.gateEvidence(from: [
            "frames": ["https://hcaptcha.com/", "https://ordinary.test/"],
            "frameRects": [[1, 2, "3", 4], [40, 50, 80, 60], [1, 2], .null]
        ])
        #expect(evidence.frameRects == [nil, box, nil, nil])
        #expect(evidence.markerRects.isEmpty)
        #expect(GateDetector.region(evidence) == nil)
        #expect(GateDetector.region(GateEvidence(title: "Just a moment...")) == nil)
    }

    @Test(.enabled(if: TestBrowser.executable != nil, "no Chromium-family browser is installed"))
    func probeMeasuresOnlyVisibleElements() async throws {
        let html = """
            <!doctype html><style>div,iframe {position:fixed;left:40px;top:50px;width:80px;height:60px;border:0}</style>
            <iframe src="about:blank" style="top:-60px"></iframe><iframe src="about:blank"></iframe>
            <div data-ab-gate style="display:none"></div><div data-ab-gate style="width:7px"></div>
            <div data-ab-gate style="left:100vw"></div><div data-ab-gate></div>
            """
        let server = try await FixtureServer.start { _, _ in FixtureResponse(body: html) }
        defer { Task { await server.stop() } }
        try await TestBrowser.with { browser in
            let page = try await browser.activePage()
            _ = try await page.open(try PageURL(parsing: server.url("/bounds")))
            let evidence = try #require(await page.gateEvidence())
            #expect(evidence.frameRects == [nil, box])
            #expect(evidence.markerRects == [nil, nil, nil, box])
            let gate = GateInfo(kind: .captcha, marker: "data-ab-gate", tab: page.tabID)
            #expect(await page.probeGate() == .detected(gate, region: box))
        }
    }
}
