import ABCore
import ABFixtureServer
import ABProtocol
import ABTUI
import Foundation
import TerminalUI
import Testing

/// End-to-end tests proving complete real-browser login workflows inside `browserctl tui` on a PTY:
/// cross-origin OOPIF iframe input + slider + masked secret + async redirect, OAuth popups, JS dialogs,
/// and zoomed pixel clicks.
@Suite(.enabled(if: CLI.isBrowserAvailable, "no Chromium-family browser is installed"), .serialized)
struct TerminalBrowserLoginEndToEndTests {
    private static let secret = "tui-S3cret-99"

    private static func localhostURL(_ server: FixtureServer, _ path: String) -> String {
        let port = server.url("/").split(separator: ":").last.map { String($0.dropLast()) } ?? "80"
        return "http://localhost:\(port)\(path)"
    }

    /// Sends a mouse drag gesture via SGR-1006 escape sequences with short pacing so each step lands distinctly.
    private static func drag(_ tui: TUITerminal, from: TerminalPoint, to: TerminalPoint, steps: Int = 5) async throws {
        try tui.type("\u{1B}[<0;\(from.x + 1);\(from.y + 1)M")
        for step in 1...steps {
            try? await Task.sleep(for: .milliseconds(35))
            let col = from.x + (to.x - from.x) * step / steps
            let row = from.y + (to.y - from.y) * step / steps
            try tui.type("\u{1B}[<32;\(col + 1);\(row + 1)M")
        }
        try? await Task.sleep(for: .milliseconds(35))
        try tui.type("\u{1B}[<0;\(to.x + 1);\(to.y + 1)m")
    }

    private static func pixelImageOrigin(hasBanner: Bool) -> TerminalPoint {
        TerminalPoint(x: 1, y: hasBanner ? 4 : 3)
    }

    /// Maps top-level viewport points to terminal cells inside the half-block pixel pane.
    private static func cells(
        of points: [ABTUI.ViewportPoint], cli: CLI, hasBanner: Bool, zoom: PixelZoom = PixelZoom()
    ) async throws -> [TerminalPoint] {
        let frame = try await cli.rpc(.pageScreencast, ["session": "default", "action": "frame"])
            .decode(ScreencastResult.self)
        let width = try #require(frame.pixelWidth)
        let height = try #require(frame.pixelHeight)
        let vpW = try #require(frame.viewportWidth)
        let vpH = try #require(frame.viewportHeight)
        let fitted = PixelGeometry.fit(
            pixelSize: TerminalSize(width: width, height: height),
            in: TerminalSize(width: 118, height: hasBanner ? 34 : 35))
        let origin = pixelImageOrigin(hasBanner: hasBanner)
        let crop = zoom.normalizedCrop
        return points.map { point in
            let normX = (point.x / vpW - crop.minX) / crop.span
            let normY = (point.y / vpH - crop.minY) / crop.span
            return TerminalPoint(
                x: origin.x + min(fitted.width - 1, max(0, Int(normX * Double(fitted.width)))),
                y: origin.y + min(fitted.height - 1, max(0, Int(normY * Double(fitted.height)))))
        }
    }

    private static func startOopifServers() async throws -> (child: FixtureServer, parent: FixtureServer) {
        let childServer = try await FixtureServer.start { request in
            if request.path == "/child-login" {
                return FixtureResponse(body: Self.oopifChildHTML)
            }
            if request.path == "/api/verify", request.method == "POST" {
                let ok = request.body.contains("\"code\":\"agent42\"")
                    && request.body.contains("\"pin\":\"\(Self.secret)\"")
                    && request.body.contains("\"slid\":true")
                return FixtureResponse(body: ok ? "{\"ok\":true}" : "{\"ok\":false}")
            }
            return nil
        }
        let parentServer = try await FixtureServer.start { request in
            switch request.path {
            case "/portal":
                return FixtureResponse(body: Self.portalHTML(iframeURL: Self.localhostURL(childServer, "/child-login")))
            case "/authed":
                return FixtureResponse(body: Self.authedHTML)
            default:
                return nil
            }
        }
        return (childServer, parentServer)
    }

    @Test func oopifIframeSliderMaskedSecretAndAsyncRedirectWorkInPixelTUI() async throws {
        let (childServer, parentServer) = try await Self.startOopifServers()
        defer {
            Task {
                await childServer.stop()
                await parentServer.stop()
            }
        }

        let cli = CLI(browser: .real)
        defer { cli.cleanUp() }
        #expect(try cli.run("open", parentServer.url("/portal")).status == 0)
        #expect(try cli.run("emulate", "viewport", "480", "360").status == 0)
        #expect(try cli.run("eval", "String(navigator.webdriver)").stdout == "false\n")

        let rectOut = try cli.run(
            "eval", "const r = document.querySelector('iframe').getBoundingClientRect(); r.left + ',' + r.top")
        let parts = rectOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",")
        let frameX = try #require(Double(parts.first ?? ""))
        let frameY = try #require(Double(parts.last ?? ""))

        let tui = try TUITerminal(cli: cli, arguments: ["--takeover", "--mode", "pixel", "--graphics", "half-block"])
        defer { if tui.process.isRunning { tui.process.terminate() } }
        tui.secrets = [Self.secret]
        let drawn = try await tui.waitFor("▀")
        #expect(drawn.contains("HUMAN CONTROL: you drive this session"))

        let pts = try await Self.cells(of: [
            ABTUI.ViewportPoint(x: frameX + 110, y: frameY + 26),
            ABTUI.ViewportPoint(x: frameX + 110, y: frameY + 66),
            ABTUI.ViewportPoint(x: frameX + 38, y: frameY + 110),
            ABTUI.ViewportPoint(x: frameX + 225, y: frameY + 110),
            ABTUI.ViewportPoint(x: frameX + 80, y: frameY + 156)
        ], cli: cli, hasBanner: true)

        try tui.click(column: pts[0].x, row: pts[0].y)
        try await tui.waitFor("human clicked viewport")
        try tui.type("iagent49\u{7F}2\u{1B}")
        try await tui.waitFor("left pixel insert mode")

        try tui.click(column: pts[1].x, row: pts[1].y)
        try await tui.waitFor("human clicked viewport")
        try tui.type("P" + Self.secret + "\r")
        try await tui.waitFor("sending text to page [redacted]")

        try await Self.drag(tui, from: pts[2], to: pts[3])
        try await tui.waitFor("human released viewport")
        try tui.click(column: pts[4].x, row: pts[4].y)

        let finished = try await tui.waitFor("/authed")
        try tui.type("q")
        try await tui.waitFor(nil)
        #expect(tui.process.terminationStatus == 0)
        #expect(try cli.run("get", "text", "css=#signed-in").stdout == "OOPIF_AUTH_OK\n")

        let events = try cli.run("events").stdout
        let written = try #require(String(bytes: tui.output, encoding: .utf8))
        for surface in [written, events, finished] {
            #expect(!surface.contains("tui-S3cret") && !surface.contains("S3cret-99"))
        }
    }

    @Test func oauthPopupAutoSwitchesAndReturnsToOpenerInPixelMode() async throws {
        let server = try await FixtureServer.start { request in
            switch request.path {
            case "/oauth-app": return FixtureResponse(body: Self.oauthAppHTML)
            case "/oauth-popup": return FixtureResponse(body: Self.oauthPopupHTML)
            case "/oauth-done":
                return FixtureResponse(body: "<!doctype html><title>Done</title><p id=\"oauth-status\">OAUTH_OK</p>")
            default: return nil
            }
        }
        defer { Task { await server.stop() } }

        let cli = CLI(browser: .real)
        defer { cli.cleanUp() }
        #expect(try cli.run("open", server.url("/oauth-app")).status == 0)
        #expect(try cli.run("emulate", "viewport", "480", "360").status == 0)

        let tui = try TUITerminal(
            cli: cli, arguments: ["--takeover", "--mode", "pixel", "--graphics", "half-block"])
        defer { if tui.process.isRunning { tui.process.terminate() } }
        try await tui.waitFor("▀")

        let openPts = try await Self.cells(
            of: [ABTUI.ViewportPoint(x: 110, y: 40)], cli: cli, hasBanner: true)
        try tui.click(column: openPts[0].x, row: openPts[0].y)
        try await tui.waitFor("switched to popup t2")
        try await tui.waitFor("/oauth-popup")

        // Click Authorize button on t2 (top-left at 110, 40); popup posts message to opener and closes itself.
        let authPts = try await Self.cells(
            of: [ABTUI.ViewportPoint(x: 110, y: 40)], cli: cli, hasBanner: true)
        try tui.click(column: authPts[0].x, row: authPts[0].y)
        try await tui.waitFor("/oauth-done")
        try tui.type("q")
        try await tui.waitFor(nil)
        #expect(tui.process.terminationStatus == 0)
        #expect(try cli.run("get", "text", "css=#oauth-status").stdout == "OAUTH_OK\n")
    }

    @Test func jsPromptDialogUnblocksAndCompletesLoginInTUI() async throws {
        let server = try await FixtureServer.start { request in
            switch request.path {
            case "/dialog-login": return FixtureResponse(body: Self.dialogLoginHTML)
            case "/dialog-done":
                return FixtureResponse(body: "<!doctype html><title>Dialog Done</title><p id=\"ok\">OK</p>")
            default: return nil
            }
        }
        defer { Task { await server.stop() } }

        let cli = CLI(browser: .real)
        defer { cli.cleanUp() }
        #expect(try cli.run("open", server.url("/dialog-login")).status == 0)

        let tui = try TUITerminal(cli: cli, arguments: ["--takeover", "--mode", "semantic"])
        defer { if tui.process.isRunning { tui.process.terminate() } }
        try await tui.waitFor("[e1] button \"Ask OTP\"")
        try tui.type("j\r")
        try await tui.waitFor("DIALOG prompt: \"Enter OTP\"")
        try tui.type("y\u{7F}\u{7F}\u{7F}\u{7F}7331\r")
        try await tui.waitFor("/dialog-done")
        try tui.type("q")
        try await tui.waitFor(nil)
        #expect(tui.process.terminationStatus == 0)
        #expect(try cli.run("get", "text", "css=#ok").stdout == "OK\n")
    }

    @Test func zoomedPixelClickHitsExactSmallTarget() async throws {
        let server = try await FixtureServer.start { request in
            if request.path == "/zoom-hit" { return FixtureResponse(body: Self.zoomHitHTML) }
            if request.path == "/zoom-done" {
                return FixtureResponse(body: "<!doctype html><title>Zoomed</title><p id=\"zh\">ZOOM_HIT_OK</p>")
            }
            return nil
        }
        defer { Task { await server.stop() } }

        let cli = CLI(browser: .real)
        defer { cli.cleanUp() }
        #expect(try cli.run("open", server.url("/zoom-hit")).status == 0)
        #expect(try cli.run("emulate", "viewport", "480", "360").status == 0)

        let tui = try TUITerminal(
            cli: cli, arguments: ["--takeover", "--mode", "pixel", "--graphics", "half-block"])
        defer { if tui.process.isRunning { tui.process.terminate() } }
        try await tui.waitFor("▀")

        // Zoom twice to 2x center crop, then click center target at (240, 180).
        try tui.type("++")
        try await tui.waitFor("Page (pixel · 2×")
        let zoom = PixelZoom(scale: 2.0)
        let hitPts = try await Self.cells(
            of: [ABTUI.ViewportPoint(x: 240, y: 180)], cli: cli, hasBanner: true, zoom: zoom)
        try tui.click(column: hitPts[0].x, row: hitPts[0].y)
        try await tui.waitFor("/zoom-done")
        try tui.type("q")
        try await tui.waitFor(nil)
        #expect(tui.process.terminationStatus == 0)
        #expect(try cli.run("get", "text", "css=#zh").stdout == "ZOOM_HIT_OK\n")
    }
}

// MARK: - Fixtures

extension TerminalBrowserLoginEndToEndTests {
    private static func portalHTML(iframeURL: String) -> String {
        """
        <!doctype html>
        <meta charset="utf-8">
        <title>Portal</title>
        <style>
        body{margin:0;background:#fff}
        iframe{position:absolute;left:20px;top:20px;width:360px;height:240px;border:1px solid #888}
        </style>
        <iframe src="\(iframeURL)"></iframe>
        <script>
        window.addEventListener('message', (e) => {
          if (e.data === 'child-authed') { location.href = '/authed'; }
        });
        </script>
        """
    }

    private static let oopifChildHTML = #"""
        <!doctype html>
        <meta charset="utf-8">
        <title>Child</title>
        <style>
        body { margin:0; font:14px sans-serif; background:#f8f9fa; }
        #code, #pin { position:absolute; left:20px; width:180px; height:28px; box-sizing:border-box; }
        #code { top:12px; } #pin { top:52px; }
        #track { position:absolute; left:20px; top:96px; width:240px; height:28px; background:#ddd; }
        #knob { position:absolute; left:0; top:0; width:36px; height:28px; background:#2563eb; }
        #go { position:absolute; left:20px; top:140px; width:120px; height:32px; }
        </style>
        <input id="code" type="text">
        <input id="pin" type="password">
        <div id="track"><div id="knob"></div></div>
        <button id="go" type="button">Sign in</button>
        <script>
        let down = false, moves = 0, slid = false;
        const knob = document.getElementById('knob');
        knob.addEventListener('mousedown', (e) => { if (e.isTrusted) down = true; });
        window.addEventListener('mousemove', (e) => {
          if (!down || !e.isTrusted) return;
          moves++;
          knob.style.left = Math.min(204, Math.max(0, e.clientX - 38)) + 'px';
          if (e.clientX >= 180 && moves >= 2) slid = true;
        });
        window.addEventListener('mouseup', () => { down = false; });
        document.getElementById('go').addEventListener('click', () => {
          const payload = {
            code: document.getElementById('code').value,
            pin: document.getElementById('pin').value,
            slid
          };
          setTimeout(async () => {
            const res = await fetch('/api/verify', { method: 'POST', body: JSON.stringify(payload) });
            const json = await res.json();
            if (json.ok) { window.parent.postMessage('child-authed', '*'); }
          }, 250);
        });
        </script>
        """#

    private static let authedHTML = """
        <!doctype html>
        <title>Authed</title>
        <p id="signed-in">OOPIF_AUTH_OK</p>
        """

    private static let oauthAppHTML = """
        <!doctype html>
        <meta charset="utf-8">
        <title>OAuth App</title>
        <style>body{margin:0} #btn{position:absolute;left:20px;top:20px;width:180px;height:40px}</style>
        <button id="btn" type="button">OAuth Login</button>
        <script>
        document.getElementById('btn').onclick = () => window.open('/oauth-popup', 'oauth');
        window.addEventListener('message', (e) => {
          if (e.data === 'oauth-ok') { location.href = '/oauth-done'; }
        });
        </script>
        """

    private static let oauthPopupHTML = """
        <!doctype html>
        <meta charset="utf-8">
        <title>Authorize Popup</title>
        <style>
        body{margin:0;background:#eef}
        #auth{position:absolute;left:20px;top:20px;width:180px;height:40px}
        </style>
        <button id="auth" type="button">Authorize</button>
        <script>
        document.getElementById('auth').onclick = () => {
          if (window.opener) { window.opener.postMessage('oauth-ok', '*'); }
          window.close();
        };
        </script>
        """

    private static let dialogLoginHTML = """
        <!doctype html>
        <meta charset="utf-8">
        <title>Dialog Login</title>
        <button id="ask" type="button">Ask OTP</button>
        <script>
        document.getElementById('ask').onclick = () => {
          if (prompt('Enter OTP', '0000') === '7331') { location.href = '/dialog-done'; }
        };
        </script>
        """

    private static let zoomHitHTML = """
        <!doctype html>
        <meta charset="utf-8">
        <title>Zoom Hit</title>
        <style>
        body{margin:0}
        #target{position:absolute;left:220px;top:164px;width:40px;height:32px;background:#16a34a}
        </style>
        <button id="target" type="button" onclick="location.href='/zoom-done'">Go</button>
        """
}
