import ABCore
@testable import ABPortal
import ABProtocol
import AppKit
@testable import BrowserPanel
import SwiftUI
import Testing

/// Draws the window in one that is never ordered in. With BROWSER_PANEL_PICTURES it also writes the PNG files there.
@MainActor
@Suite(.serialized)
struct BrowserPanelPictureTests {
    private struct Scene {
        let name: String
        let area: BrowserPanelModel.Area
        var place: BrowserPlace?
        var phase = BrowserPageModel.Phase.live
        var control = PortalControl.agent
        var picture: NSImage?
        var showsPage = false
        /// Why the folder of the browser area cannot be read.
        var home: String?
    }

    private static let webPage = NSImage(size: NSSize(width: 1280, height: 800), flipped: true) { rect in
        NSColor.white.setFill()
        rect.fill()
        NSColor.systemIndigo.setFill()
        NSRect(x: 0, y: 0, width: 1280, height: 90).fill()
        NSColor.systemTeal.setFill()
        for column in 0..<3 { NSRect(x: 60 + column * 400, y: 160, width: 360, height: 240).fill() }
        let title = NSAttributedString(string: "example.com", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 40), .foregroundColor: NSColor.white
        ])
        title.draw(at: NSPoint(x: 60, y: 20))
        return true
    }

    private static let brokenSettings =
        "~/Library/Application Support/BrowserHub/browser.json must be an owner-only settings file (chmod 600)"

    private static func busy(
        _ main: BrowserSession.Controller = .agent("Codex · shop"), without gone: BrowserSession.ID? = nil
    ) -> BrowserPanelModel.Area {
        var state = BrowserPanelState()
        state.agents = [.init(label: "Codex · shop", pid: 4101), .init(label: "Claude · docs", pid: 4102)]
        state.sessions = [
            .init(id: .main, detail: "headless · default", controller: main,
                  waiters: ["Claude · docs"]),
            .init(id: .init(backend: .chromium, name: "sign-in"), detail: "headed · work",
                  controller: .person("tui-2207")),
            .init(id: .web, detail: "visible · docs", controller: .nobody)
        ]
        state.sessions.removeAll { $0.id == gone }
        state.uses = [.init(id: "apple_events", holder: "Claude · docs", waiters: ["Codex · shop"])]
        return .running(state)
    }

    private var scenes: [Scene] {
        let signIn = BrowserPlace.session(.init(backend: .chromium, name: "sign-in"))
        return [
            Scene(name: "stopped", area: .stopped),
            Scene(name: "empty", area: .running(BrowserPanelState())),
            Scene(name: "failed", area: .failed(Self.brokenSettings)),
            Scene(name: "watching", area: Self.busy(), place: .session(.main), showsPage: true),
            Scene(name: "requested", area: Self.busy(), place: .session(.main),
                  control: .requested("Please sign in to example.com."), showsPage: true),
            Scene(name: "controlling", area: Self.busy(.person(BrowserSession.person)), place: .session(.main),
                  control: .holder, showsPage: true),
            Scene(name: "other-person", area: Self.busy(), place: signIn, control: .otherPerson, showsPage: true),
            Scene(name: "webkit", area: Self.busy(), place: .session(.web), picture: Self.webPage),
            Scene(name: "ended", area: Self.busy(without: .main), place: .session(.main), phase: .ended),
            Scene(name: "page-failed", area: Self.busy(), place: .session(.main),
                  phase: .failed("The connection to the session ended.")),
            Scene(name: "own-browser", area: .stopped, place: .ownBrowser, home: Self.brokenSettings)
        ]
    }

    private func render(_ scene: Scene, dark: Bool) async throws -> NSBitmapImageRep {
        let size = NSSize(width: 960, height: 600)
        // Some symbols of the system take their color from the app, not from the window.
        NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        defer { NSApplication.shared.appearance = nil }
        let panel = BrowserPanelModel(fixture: scene.area, source: scene.home.map { reason in
            BrowserSource { nil } call: { _ in "" } home: { throw ABError(.invalidArguments, reason) }
        })
        let windows = BrowserWindows(panel: panel) { _, _ in throw CancellationError() }
        if case .session(let id) = scene.place {
            let page = BrowserPageModel(
                fixture: id, panel: panel, phase: scene.phase, control: scene.control, picture: scene.picture)
            if scene.showsPage {
                let image = try #require(Self.webPage.cgImage(forProposedRect: nil, context: nil, hints: nil))
                var result = ScreencastResult(tab: .first, active: true, sequence: 1)
                result.imageBase64 = NSBitmapImageRep(cgImage: image)
                    .representation(using: .png, properties: [:])?.base64EncodedString()
                (result.viewportWidth, result.viewportHeight) = (1280, 800)
                page.page.show(try #require(PortalFrame(result)))
                page.page.apply(FakeSessions.status(scene.control))
            }
            windows.use(page)
        }
        let root = BrowserPanelView(windows: windows, window: UUID(), place: .constant(scene.place),
                                    style: BrowserPanelStyle(success: .green, danger: .red))
        let view = NSHostingView(rootView: root
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        for _ in 0..<5 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        Self.fillSelection(in: view)
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// `cacheDisplay` draws the material of a selected row as plain black. Its color stands in for it.
    private static func fillSelection(in view: NSView) {
        if let row = view as? NSTableRowView, row.isSelected {
            for case let effect as NSVisualEffectView in row.subviews { effect.isHidden = true }
            row.effectiveAppearance.performAsCurrentDrawingAppearance {
                row.layer?.backgroundColor = NSColor.unemphasizedSelectedContentBackgroundColor.cgColor
            }
        }
        view.subviews.forEach(fillSelection)
    }

    @Test func everyStateDraws() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = environment["BROWSER_PANEL_PICTURES"].map { URL(fileURLWithPath: $0) }
        let language = Bundle.main.preferredLocalizations.first ?? "ko"
        for scene in scenes {
            for dark in [false, true] {
                let rep = try await render(scene, dark: dark)
                var colors: Set<String> = []
                for row in stride(from: 10, to: rep.pixelsHigh, by: 6) {
                    for column in stride(from: 10, to: rep.pixelsWide, by: 40) {
                        colors.insert(rep.colorAt(x: column, y: row)?.description ?? "")
                    }
                }
                #expect(colors.count > 3, "\(scene.name) is empty")
                if scene.showsPage {
                    let edge = rep.colorAt(x: rep.pixelsWide - 20, y: rep.pixelsHigh - 20)
                    let brightness = try #require(edge?.usingColorSpace(.deviceRGB)).brightnessComponent
                    #expect((brightness < 0.5) == dark, "the edge of the page has the wrong appearance")
                }
                guard let folder, let data = rep.representation(using: .png, properties: [:]) else { continue }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let name = "browser-\(scene.name)-\(dark ? "dark" : "light")-\(language).png"
                try data.write(to: folder.appendingPathComponent(name))
            }
        }
    }
}
