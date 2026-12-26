import AppKit
@testable import SimulatorPanel
import SwiftUI
import Testing

struct ThemedWindowTests {
    /// The Mac and the browser window paint no background. If they are clear, their text stands on the desktop.
    @Test func onlyAWindowThatPaintsItselfIsClearBehindTheSidebar() {
        #expect(ThemedWindow.paintsItself.isClear(translucency: 0, sidebar: 0.45))
        #expect(!ThemedWindow.plain.isClear(translucency: 0, sidebar: 0.45))
        for kind in [ThemedWindow.paintsItself, .plain] {
            #expect(kind.isClear(translucency: 0.3, sidebar: 0.3))
            #expect(!kind.isClear(translucency: 0, sidebar: 0))
        }
    }

    /// SwiftUI makes the color of a window with a container background clear, so the backdrop itself has to cover it.
    @MainActor
    @Test func thePlainBackdropCoversTheDesktop() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            #expect(try alpha(.plain, isVibrant: false, isClear: false, name) == 1)
            // The theme asks for translucency, or the window paints itself: no color may stand behind the material.
            // The material itself is left out, because it draws opaque in a window that is not on the screen.
            #expect(try alpha(.plain, isVibrant: false, isClear: true, name) == 0)
            #expect(try alpha(.paintsItself, isVibrant: false, isClear: true, name) == 0)
        }
    }

    /// The lowest alpha of the backdrop, drawn in a window that is never ordered in.
    @MainActor
    private func alpha(_ kind: ThemedWindow, isVibrant: Bool, isClear: Bool, _ name: NSAppearance.Name) throws -> CGFloat {
        let size = NSSize(width: 60, height: 40)
        let view = NSHostingView(rootView: WindowBackdrop(window: kind, isVibrant: isVibrant, isClear: isClear))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: name)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try [(1, 1), (rep.pixelsWide / 2, rep.pixelsHigh / 2), (rep.pixelsWide - 2, rep.pixelsHigh - 2)]
            .map { try #require(rep.colorAt(x: $0.0, y: $0.1)).alphaComponent }.min() ?? 0
    }
}
