import XCTest
import AppKit
import SwiftUI
import GestureStageKit

final class SimulatorStageUITests: XCTestCase {
    // MARK: - DisplayMapping

    func testDisplayMappingRoundTripAcrossRotations() {
        let rect = CGRect(x: 40, y: 60, width: 400, height: 800)
        let points = [
            NPoint(0.0, 0.0),
            NPoint(1.0, 1.0),
            NPoint(0.25, 0.75),
            NPoint(0.82, 0.19),
            NPoint(0.5, 0.5),
        ]
        for rotation in [0, 90, 180, 270, -90, 450] {
            let mapping = DisplayMapping(rect: rect, rotation: rotation, framebufferAspect: 2.17)
            for p in points {
                let display = mapping.toDisplay(framebuffer: p)
                let roundTripped = mapping.toFramebuffer(display: display)
                XCTAssertEqual(roundTripped.x, p.x, accuracy: 1e-9, "x mismatch at rotation \(rotation)")
                XCTAssertEqual(roundTripped.y, p.y, accuracy: 1e-9, "y mismatch at rotation \(rotation)")

                let viewPt = mapping.viewPoint(framebuffer: p)
                let backDisplay = mapping.displayPoint(view: viewPt)
                let backFB = mapping.toFramebuffer(display: backDisplay)
                XCTAssertEqual(backFB.x, p.x, accuracy: 1e-9, "view round-trip x at rotation \(rotation)")
                XCTAssertEqual(backFB.y, p.y, accuracy: 1e-9, "view round-trip y at rotation \(rotation)")
            }
        }
    }

    func testDisplayMappingPhysicalAspectAndEdges() {
        let portrait = DisplayMapping(rect: CGRect(x: 0, y: 0, width: 300, height: 600), rotation: 0, framebufferAspect: 2.0)
        XCTAssertEqual(portrait.displayAspect, 2.0, accuracy: 1e-9)
        let phys = portrait.physical(NPoint(0.5, 0.5))
        XCTAssertEqual(phys.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(phys.y, 1.0, accuracy: 1e-9)
        XCTAssertEqual(portrait.display(physical: phys), NPoint(0.5, 0.5))

        let landscape = DisplayMapping(rect: CGRect(x: 0, y: 0, width: 600, height: 300), rotation: 90, framebufferAspect: 2.0)
        XCTAssertEqual(landscape.displayAspect, 0.5, accuracy: 1e-9)

        XCTAssertEqual(portrait.edge(forFramebuffer: NPoint(0.5, 0.005)), .top)
        XCTAssertEqual(portrait.edge(forFramebuffer: NPoint(0.5, 0.995)), .bottom)
        XCTAssertEqual(portrait.edge(forFramebuffer: NPoint(0.01, 0.5)), .left)
        XCTAssertEqual(portrait.edge(forFramebuffer: NPoint(0.99, 0.5)), .right)
        XCTAssertNil(portrait.edge(forFramebuffer: NPoint(0.5, 0.5)))
    }

    // MARK: - StageAppearance

    func testStageAppearanceDefaultAndCustomProvider() {
        let original = StageAppearance.currentProvider
        defer { StageAppearance.currentProvider = original }

        let defaults = StageAppearance.current
        XCTAssertNil(defaults.touchMarkColor)
        XCTAssertEqual(defaults.accentNSColor, .controlAccentColor)

        StageAppearance.currentProvider = {
            StageAppearance(
                accentNSColor: .systemOrange,
                touchMarkColor: .systemPink,
                canvasNSColor: .black,
                touchPreviewNSColor: .systemTeal
            )
        }

        let custom = StageAppearance.current
        XCTAssertEqual(custom.accentNSColor, .systemOrange)
        XCTAssertEqual(custom.touchMarkColor, .systemPink)
        XCTAssertEqual(custom.canvasNSColor, .black)
        XCTAssertEqual(custom.touchPreviewNSColor, .systemTeal)
    }

    // MARK: - DeviceChrome, ChromeLayout & ChromeRenderer

    func testDeviceChromeBundleLoadingLayoutAndRendering() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("GestureStageKitTests-\(UUID().uuidString)", isDirectory: true)
        let resources = tempRoot.appendingPathComponent("TestPhone.devicechrome/Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        func writePNG(named name: String, width: Int, height: Int) throws {
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.darkGray.setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            NSGraphicsContext.restoreGraphicsState()
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: resources.appendingPathComponent("\(name).png"))
        }

        for corner in ["tl", "tr", "bl", "br"] { try writePNG(named: corner, width: 20, height: 20) }
        for hEdge in ["t", "b"] { try writePNG(named: hEdge, width: 10, height: 16) }
        for vEdge in ["l", "r"] { try writePNG(named: vEdge, width: 16, height: 10) }
        try writePNG(named: "btn_power", width: 4, height: 40)
        try writePNG(named: "btn_vol", width: 4, height: 32)

        let manifest: [String: Any] = [
            "images": [
                "topLeft": "tl", "top": "t", "topRight": "tr",
                "left": "l", "right": "r",
                "bottomLeft": "bl", "bottom": "b", "bottomRight": "br",
                "sizing": ["leftWidth": 16, "rightWidth": 16, "topHeight": 16, "bottomHeight": 16],
            ],
            "paths": [
                "simpleOutsideBorder": ["cornerRadiusX": 42]
            ],
            "inputs": [
                [
                    "name": "power",
                    "type": "button",
                    "usagePage": 12,
                    "usage": 48,
                    "image": "btn_power",
                    "anchor": "right",
                    "align": "leading",
                    "offsets": ["normal": ["x": 0, "y": 140]],
                    "onTop": false,
                ],
                [
                    "name": "volume-up",
                    "type": "button",
                    "usagePage": 12,
                    "usage": 233,
                    "image": "btn_vol",
                    "anchor": "left",
                    "align": "leading",
                    "offsets": ["normal": ["x": 0, "y": 120]],
                    "onTop": false,
                ],
            ],
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: manifest)
        try jsonData.write(to: resources.appendingPathComponent("chrome.json"))

        let originalDirs = DeviceChrome.searchDirectories
        DeviceChrome.searchDirectories = [tempRoot]
        defer { DeviceChrome.searchDirectories = originalDirs }

        let chrome = try XCTUnwrap(DeviceChrome.load(identifier: "com.apple.CoreSimulator.SimDeviceChrome.TestPhone"))
        XCTAssertFalse(chrome.isSynthetic)
        XCTAssertNil(chrome.composite)
        XCTAssertEqual(chrome.left, 16)
        XCTAssertEqual(chrome.outerCornerRadius, 42)
        XCTAssertEqual(chrome.inputs.count, 2)

        let screenSize = CGSize(width: 390, height: 844)
        let layout = ChromeLayout(chrome: chrome, screenSize: screenSize)
        // Left button protrudes 4pt left, right button protrudes 4pt right -> total width = 390 + 32 + 8 = 430
        XCTAssertEqual(layout.canvasSize.width, 430, accuracy: 0.01)
        XCTAssertEqual(layout.canvasSize.height, 876, accuracy: 0.01)
        XCTAssertEqual(layout.screenRect, CGRect(x: 20, y: 16, width: 390, height: 844))
        XCTAssertEqual(layout.inputRects.count, 2)

        // Rotation invariants: 4x 90° brings screenRect back to original
        var rotated = layout.screenRect
        var canvas = layout.canvasSize
        for _ in 0..<4 {
            rotated = ChromeLayout.rotate(rotated, in: canvas, by: 90)
            canvas = CGSize(width: canvas.height, height: canvas.width)
        }
        XCTAssertEqual(rotated.origin.x, layout.screenRect.origin.x, accuracy: 1e-6)
        XCTAssertEqual(rotated.origin.y, layout.screenRect.origin.y, accuracy: 1e-6)
        XCTAssertEqual(rotated.size.width, layout.screenRect.size.width, accuracy: 1e-6)
        XCTAssertEqual(rotated.size.height, layout.screenRect.size.height, accuracy: 1e-6)

        let rendered = ChromeRenderer.image(chrome: chrome, layout: layout, pressed: ["power"])
        XCTAssertEqual(rendered.size, layout.canvasSize)
        XCTAssertNotNil(rendered.tiffRepresentation)
    }

    // MARK: - 3D Foldable Coordinate Transforms & Views

    @MainActor
    func testFoldable3DVisualFramebufferRoundTrip() {
        for rot in [0, 90, 180, 270] {
            let vis = NPoint(0.22, 0.68)
            let fb = Foldable3DSceneView.mapVisualToFramebuffer(dx: vis.x, dy: vis.y, nativeRotation: rot)
            let back = Foldable3DSceneView.mapFramebufferToVisual(fb: fb, nativeRotation: rot)
            XCTAssertEqual(back.x, vis.x, accuracy: 1e-9, "nativeRotation=\(rot)")
            XCTAssertEqual(back.y, vis.y, accuracy: 1e-9, "nativeRotation=\(rot)")
        }
    }

    @MainActor
    func testStandaloneStageHostAndViewsOffscreen() {
        let host = StandaloneStageHost()
        XCTAssertNil(host.controller)
        XCTAssertEqual(host.pointerMode, .touch)
        XCTAssertEqual(host.fold3DMode, .touch)
        XCTAssertEqual(host.directFingers, 1)
        XCTAssertFalse(host.canOpenViewInspector)

        host.pins = [NPoint(0.3, 0.4), NPoint(0.7, 0.6)]
        host.directFingers = 3
        host.pointerMode = .pin
        host.fold3DMode = .orbit
        host.is3DCameraDisplaced = true

        let oldToken = host.fold3DResetToken
        host.resetDeviceToDefaultState()
        XCTAssertTrue(host.pins.isEmpty)
        XCTAssertEqual(host.directFingers, 1)
        XCTAssertEqual(host.pointerMode, .touch)
        XCTAssertEqual(host.fold3DMode, .touch)
        XCTAssertFalse(host.is3DCameraDisplaced)
        XCTAssertNotEqual(host.fold3DResetToken, oldToken)

        var toastReceived: (String, Bool)?
        host.onToast = { toastReceived = ($0, $1) }
        host.showToast("Ready", error: false)
        XCTAssertEqual(toastReceived?.0, "Ready")
        XCTAssertEqual(toastReceived?.1, false)

        // Instantiate 2D ScreenNSView directly (same path used by InteractionSelfTest & TapSelfTest)
        let screenNSView = ScreenNSView(frame: NSRect(x: 0, y: 0, width: 600, height: 900))
        screenNSView.model = host
        screenNSView.updateGeometry()
        XCTAssertGreaterThan(screenNSView.mapping.rect.width, 100)
        XCTAssertGreaterThan(screenNSView.mapping.rect.height, 200)

        // Instantiate 3D Foldable3DSceneView directly
        let foldSceneView = Foldable3DSceneView(frame: NSRect(x: 0, y: 0, width: 800, height: 700))
        foldSceneView.configure(model: host)
        foldSceneView.animateCameraToFront()
        XCTAssertNotNil(foldSceneView.scene)

        // Host SwiftUI stage views + FoldControls + GesturePreviewThumbnail offscreen
        let preview = GesturePreviewThumbnail(sequence: host.preview, aspect: host.geometry.aspect)
        XCTAssertGreaterThan(preview.fittedSize.width, 0)
        XCTAssertGreaterThan(preview.fittedSize.height, 0)

        let combined = VStack {
            ScreenView(model: host).frame(width: 300, height: 500)
            Foldable3DStageView(model: host).frame(width: 300, height: 300)
            HStack { FoldControls(model: host) }
            preview
        }
        let hosting = NSHostingView(rootView: combined)
        hosting.frame = NSRect(x: 0, y: 0, width: 340, height: 960)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertEqual(hosting.bounds.width, 340)
    }

    // MARK: - AXInspectorModel & ViewInspector Re-export

    @MainActor
    func testAXInspectorModelLifecycleAndUmbrellaExports() {
        let ax = AXInspectorModel()
        XCTAssertEqual(ax.state, .idle)
        XCTAssertFalse(ax.isLoading)
        XCTAssertTrue(ax.elements.isEmpty)
        XCTAssertNil(ax.selected)
        XCTAssertFalse(ax.canRestore)

        ax.filter = "button"
        ax.picking = true
        ax.showGuides = true
        ax.showGrid = true
        ax.reset()
        XCTAssertEqual(ax.state, .idle)
        XCTAssertFalse(ax.picking)

        XCTAssertFalse(SimulatorAXAction.press.title.isEmpty)
        XCTAssertEqual(SimulatorAXAction.press.symbol, "hand.tap")

        // Verify ViewInspector types are re-exported through GestureStageKit umbrella
        let err = ViewInspectorError("test")
        XCTAssertEqual(err.errorDescription, "test")
    }
}
