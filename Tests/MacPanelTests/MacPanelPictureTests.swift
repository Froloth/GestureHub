import AppKit
@testable import MacPanel
import SwiftUI
import Testing

/// Draws the panel in a window that is never ordered in. With MAC_PANEL_PICTURES it also writes the PNG files there.
@MainActor
@Suite(.serialized)
struct MacPanelPictureTests {
    private struct Scene {
        let name: String
        let size: NSSize
        let view: AnyView
    }

    private static let style = MacPanelStyle(success: .green, danger: .red)
    private static let app = URL(filePath: "/Applications/GestureHub.app")

    private func panel(_ name: String, _ height: CGFloat, _ state: MacPanelState?,
                       _ permissions: PermissionsState = .fixture(.allowed, .allowed),
                       picture: MacPanelModel.Picture? = nil) -> Scene {
        let model = MacPanelModel(fixture: state, picture: picture, canCapture: picture != nil)
        return Scene(name: "mac-" + name, size: NSSize(width: 480, height: height), view: AnyView(MacPanelView(
            model: model, permissions: PermissionsModel(fixture: permissions, application: Self.app), style: Self.style
        ) {}))
    }

    private func settings(_ name: String, _ state: PermissionsState, _ problem: PermissionProblem? = nil) -> Scene {
        let model = PermissionsModel(fixture: state, problem: problem, application: Self.app)
        return Scene(name: "settings-" + name, size: NSSize(width: 600, height: 900),
                     view: AnyView(PermissionsView(model: model, style: Self.style)))
    }

    private var permissionScenes: [Scene] {
        var asking = PermissionsState.fixture(.allowed, .needsRestart, [.notAsked, .notRunning, .failed(-1712)])
        asking.asking = ["com.apple.Safari"]
        return [
            settings("missing", .fixture(.missing, .missing, [.notAsked, .notRunning])),
            settings("granted", .fixture(.allowed, .allowed, [.allowed, .allowed])),
            settings("automation", .fixture(
                .allowed, .allowed, [.allowed, .denied, .notAsked, .notRunning, .failed(-1712)]
            )),
            settings("asking", asking, .browserNotOpened("Arc")),
            settings("no-browser", .fixture(.missing, .allowed))
        ]
    }

    private func drawing() throws -> CGImage {
        let image = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }
        return try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    @Test func everyStateDraws() async throws {
        let picture = MacPanelModel.Picture(app: "com.apple.textedit", image: try drawing())
        let scenes = [
            panel("busy", 1380, .busy(), picture: picture),
            panel("idle", 660, .idle),
            panel("permissions", 660, .idle, .fixture(.missing, .needsRestart)),
            panel("stopped", 420, nil)
        ] + permissionScenes
        let folder = ProcessInfo.processInfo.environment["MAC_PANEL_PICTURES"].map { URL(fileURLWithPath: $0) }
        for scene in scenes {
            for dark in [false, true] {
                let rep = try await drawOffscreen(scene.view, size: scene.size, dark: dark)
                var colors: Set<String> = []
                for row in stride(from: 10, to: rep.pixelsHigh, by: 6) {
                    for column in stride(from: 10, to: rep.pixelsWide, by: 40) {
                        colors.insert(rep.colorAt(x: column, y: row)?.description ?? "")
                    }
                }
                #expect(colors.count > 3, "\(scene.name) is empty")
                guard let folder, let data = rep.representation(using: .png, properties: [:]) else { continue }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: folder.appendingPathComponent("\(scene.name)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
