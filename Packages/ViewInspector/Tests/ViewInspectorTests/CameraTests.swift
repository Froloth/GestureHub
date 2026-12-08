import XCTest
import MetalKit
import simd
@testable import ViewInspector

/// Camera, projection, clipping and picking math of the 3D scene. Pure functions: no GPU and no window.
final class CameraTests: XCTestCase {
    private let size = SIMD2<Float>(800, 600)
    private func straight() -> ViewInspectorCamera { var camera = ViewInspectorCamera(); camera.yaw = 0; camera.pitch = 0; return camera }
    private func centroid(_ pts: [SIMD2<Float>]) -> SIMD2<Float> {
        var sum = SIMD2<Float>.zero
        for p in pts { sum += p }
        return pts.isEmpty ? .zero : sum / Float(pts.count)
    }
    private func area(_ polygon: [SIMD2<Float>]) -> Float {
        abs(zip(polygon, polygon.dropFirst() + polygon.prefix(1)).reduce(Float(0)) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
    }
    private func layered() throws -> ViewInspectorSnapshot {
        var child = Fixture.node("child"); child["parentID"] = "parent"
        var parent = Fixture.node("parent"); parent["children"] = [child]
        return try ViewInspectorSnapshot.parse(Fixture.envelope([parent]), context: Fixture.context)
    }

    func testProjectionAndPicking() throws {
        let snapshot = try Fixture.snapshot()
        let node = try XCTUnwrap(snapshot.nodes["a"]), camera = straight()
        let matrix = camera.matrix(nodes: [node], aspect: size.x / size.y)
        let polygon = camera.projected(node, matrix: matrix, size: size)
        XCTAssertEqual(polygon.count, 4)
        XCTAssertTrue(polygon.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        XCTAssertTrue(ViewInspectorCamera.contains(SIMD2(400, 300), polygon: polygon), "the scene is centered on the nodes")
        XCTAssertFalse(ViewInspectorCamera.contains(SIMD2(0, 0), polygon: polygon))
        // A 100 × 200 pt view seen straight on keeps its 1:2 proportions on screen.
        let lo = polygon.reduce(polygon[0], simd_min), hi = polygon.reduce(polygon[0], simd_max)
        XCTAssertEqual((hi.y - lo.y) / (hi.x - lo.x), 2, accuracy: 0.01)
        XCTAssertFalse(ViewInspectorCamera.contains(SIMD2(400, 300), polygon: Array(polygon.prefix(2))), "fewer than three points enclose nothing")
    }

    func testOrbitChangesProjectionAndKeepsPickingConsistent() throws {
        let node = try XCTUnwrap(Fixture.snapshot().nodes["a"])
        var camera = straight()
        let front = camera.projected(node, matrix: camera.matrix(nodes: [node], aspect: size.x / size.y), size: size)
        camera.orbit(dx: 0.8, dy: 0.4)
        XCTAssertEqual(camera.yaw, 0.8, accuracy: 1e-6); XCTAssertEqual(camera.pitch, 0.4, accuracy: 1e-6)
        let rotated = camera.projected(node, matrix: camera.matrix(nodes: [node], aspect: size.x / size.y), size: size)
        XCTAssertNotEqual(rotated, front)
        XCTAssertEqual(rotated.count, 4)
        XCTAssertTrue(ViewInspectorCamera.contains(centroid(rotated), polygon: rotated), "the centroid of a rotated quad still hits it")
        XCTAssertLessThan(area(rotated), area(front), "a quad turned away from the viewer covers less of the screen")
    }

    func testZoomScalesTheProjection() throws {
        let node = try XCTUnwrap(Fixture.snapshot().nodes["a"])
        var camera = straight()
        let base = area(camera.projected(node, matrix: camera.matrix(nodes: [node], aspect: size.x / size.y), size: size))
        camera.zoom(by: 1)
        XCTAssertEqual(camera.zoom, 2, accuracy: 1e-6)
        let zoomed = area(camera.projected(node, matrix: camera.matrix(nodes: [node], aspect: size.x / size.y), size: size))
        XCTAssertGreaterThan(zoomed, base * 1.5)
    }

    func testDepthSpacingSeparatesHierarchyLevels() throws {
        let snapshot = try layered()
        let nodes = snapshot.orderedNodes, parent = nodes[0], child = nodes[1]
        XCTAssertEqual([parent.depth, child.depth], [0, 1])
        func offset(_ spacing: Float) -> Float {
            var camera = ViewInspectorCamera(); camera.yaw = 0.8; camera.pitch = 0; camera.setDepthSpacing(spacing)
            let matrix = camera.matrix(nodes: nodes, aspect: size.x / size.y)
            let a = camera.projected(parent, matrix: matrix, size: size), b = camera.projected(child, matrix: matrix, size: size)
            return simd_length(centroid(a) - centroid(b))
        }
        XCTAssertEqual(offset(0), 0, accuracy: 0.01, "without spacing, views with the same frame coincide")
        XCTAssertGreaterThan(offset(40), 1)
        XCTAssertGreaterThan(offset(80), offset(40), "more spacing moves the levels further apart")
    }

    func testDrawOrderIsRearToFrontAndStable() throws {
        let layers = try layered().orderedNodes, camera = straight()
        XCTAssertEqual(camera.ordered(layers, matrix: camera.matrix(nodes: layers, aspect: 1)).map(\.id), ["parent", "child"], "transparent layers draw rear first")
        let flat = try Fixture.snapshot()
        let pair = [try XCTUnwrap(flat.nodes["b"]), try XCTUnwrap(flat.nodes["a"])]
        XCTAssertEqual(camera.ordered(pair, matrix: camera.matrix(nodes: pair, aspect: 1)).map(\.id), ["b", "a"], "equal depth keeps the captured stacking order")
    }

    func testNearPlaneClipping() {
        let behind: [SIMD4<Float>] = [SIMD4(-1, -1, -1, 1), SIMD4(1, -1, -1, 1), SIMD4(1, 1, -1, 1)]
        XCTAssertTrue(ViewInspectorCamera.clipped(behind).isEmpty, "geometry behind the camera cannot be hit")
        let visible: [SIMD4<Float>] = [SIMD4(-1, -1, 0.5, 1), SIMD4(1, -1, 0.5, 1), SIMD4(1, 1, 0.5, 1)]
        XCTAssertEqual(ViewInspectorCamera.clipped(visible).count, 3)
        XCTAssertTrue(ViewInspectorCamera.clipped([]).isEmpty)
    }

    func testCameraLimits() {
        var camera = ViewInspectorCamera()
        camera.orbit(dx: 100, dy: 100)
        XCTAssertEqual(camera.pitch, ViewInspectorCamera.pitchLimit, "pitch is clamped so the scene never flips")
        XCTAssertEqual(camera.yaw, 100.25, accuracy: 1e-3, "yaw is free")
        camera.orbit(dx: 0, dy: -100); XCTAssertEqual(camera.pitch, -ViewInspectorCamera.pitchLimit)
        camera.zoom(by: 100); XCTAssertEqual(camera.zoom, ViewInspectorCamera.zoomRange.upperBound)
        camera.zoom(by: -100); XCTAssertEqual(camera.zoom, ViewInspectorCamera.zoomRange.lowerBound)
        camera.setDepthSpacing(500); XCTAssertEqual(camera.explosion, ViewInspectorCamera.depthSpacingRange.upperBound)
        camera.setDepthSpacing(-5); XCTAssertEqual(camera.explosion, 0)
        XCTAssertEqual(ViewInspectorCamera().explosion, 12)
    }

    func testTransitionEasesAndRespectsReduceMotion() {
        let from = ViewInspectorCamera()
        var to = from; to.orbit(dx: 0.6, dy: 0.3); to.zoom(by: 1); to.setDepthSpacing(40)

        let eased = ViewInspectorCameraTransition(from: from, to: to, reduceMotion: false)
        XCTAssertEqual(eased.duration, ViewInspectorCameraTransition.standardDuration)
        XCTAssertLessThanOrEqual(eased.duration, 0.25, "a camera step is a short move")
        XCTAssertFalse(eased.isInstant)
        XCTAssertEqual(eased.camera(at: 0), from)
        XCTAssertEqual(eased.camera(at: -1), from)
        XCTAssertEqual(eased.camera(at: eased.duration), to)
        XCTAssertEqual(eased.camera(at: 10), to)
        let middle = eased.camera(at: eased.duration / 2)
        XCTAssertEqual(middle.yaw, from.yaw + (to.yaw - from.yaw) * 0.875, accuracy: 1e-4, "ease-out cubic covers 87.5 % of the way at half time")
        var previous = from.yaw
        for step in 1...20 {
            let yaw = eased.camera(at: eased.duration * Double(step) / 20).yaw
            XCTAssertGreaterThanOrEqual(yaw, previous, "the move never reverses")
            previous = yaw
        }

        let reduced = ViewInspectorCameraTransition(from: from, to: to, reduceMotion: true)
        XCTAssertTrue(reduced.isInstant)
        XCTAssertEqual(reduced.duration, 0)
        XCTAssertEqual(reduced.camera(at: 0), to, "with Reduce Motion the camera jumps to the destination")
        XCTAssertTrue(ViewInspectorCameraTransition(from: from, to: from, reduceMotion: false).isInstant)
    }

    func testMetricsFormattingIsFixedWidthFriendly() {
        XCTAssertEqual(ViewInspectorMetricsFormat.points(12), "12.0")
        XCTAssertEqual(ViewInspectorMetricsFormat.points(0.04), "0.0")
        XCTAssertEqual(ViewInspectorMetricsFormat.unit(0.5), "0.50")
        XCTAssertEqual(ViewInspectorMetricsFormat.unit(1), "1.00")
        XCTAssertEqual(ViewInspectorMetricsFormat.degrees(.pi / 2), "90°")
        let bounds = ViewInspectorMetricsFormat.bounds(corners: [SIMD2(10, 20), SIMD2(110, 20), SIMD2(110, 220), SIMD2(10, 220)])
        XCTAssertEqual(bounds?.origin, "10.0, 20.0")
        XCTAssertEqual(bounds?.size, "100.0 × 200.0")
        XCTAssertNil(ViewInspectorMetricsFormat.bounds(corners: []))
    }
}

/// The Metal renderer without any window: texture loading, picking and camera moves.
final class RendererTests: XCTestCase {
    private func renderer() throws -> (ViewInspectorRenderer, MTKView) {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "no Metal device in this session")
        let view = MTKView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertNil(view.window, "the scene view is never put in a window here")
        return (try ViewInspectorRenderer(view: view), view)
    }

    func testTexturesLoadPerCaptureAndAreReleased() throws {
        let (renderer, _) = try renderer()
        var images = Fixture.envelope([Fixture.node("a", asset: "one"), Fixture.node("b")])
        images["assets"] = ["one": Fixture.asset("a")]
        renderer.replace(try ViewInspectorSnapshot.parse(images, context: Fixture.context))
        XCTAssertEqual(renderer.cachedTextureCount, 1)
        XCTAssertTrue(renderer.textureFailures.isEmpty)
        XCTAssertFalse(renderer.candidates(at: SIMD2(400, 300)).isEmpty, "the centered views are under the middle of the scene")
        XCTAssertTrue(renderer.candidates(at: SIMD2(1, 1)).isEmpty)
        renderer.selection = "a"
        renderer.releaseCapture()
        XCTAssertEqual(renderer.cachedTextureCount, 0)
        XCTAssertNil(renderer.selection)
        XCTAssertTrue(renderer.candidates(at: SIMD2(400, 300)).isEmpty, "a released capture cannot be picked")
    }

    func testCameraMovesAreInstantUnderReduceMotionAndEasedOtherwise() throws {
        let (renderer, _) = try renderer()
        var destination = ViewInspectorCamera(); destination.orbit(dx: 0.6, dy: 0.2); destination.zoom(by: 0.5)
        renderer.moveCamera(to: destination, reduceMotion: true)
        XCTAssertEqual(renderer.camera, destination, "no intermediate frames with Reduce Motion")

        let home = ViewInspectorCamera()
        renderer.moveCamera(to: home, reduceMotion: false)
        XCTAssertEqual(renderer.camera, destination, "an eased move has not finished at once")
        waitUntil("eased camera move", timeout: 5) { renderer.camera == home }

        // Direct manipulation cancels a running transition and applies at once.
        renderer.moveCamera(to: destination, reduceMotion: false)
        var dragged = ViewInspectorCamera(); dragged.setDepthSpacing(33)
        renderer.setCamera(dragged)
        RunLoop.main.run(until: Date().addingTimeInterval(ViewInspectorCameraTransition.standardDuration * 2))
        XCTAssertEqual(renderer.camera, dragged, "the cancelled transition does not overwrite the dragged camera")
    }
}
