import Foundation
import simd

/// Orbit camera of the 3D scene. It is display state only: changing it never reaches the device,
/// the target app or the capture helper.
public struct ViewInspectorCamera: Equatable {
    public static let pitchLimit: Float = 1.4, zoomRange: ClosedRange<Float> = 0.1...8, depthSpacingRange: ClosedRange<Float> = 0...80
    public var yaw: Float = 0.25, pitch: Float = -0.12, zoom: Float = 1
    /// Distance in points between consecutive hierarchy depths ("depth spacing").
    public var explosion: Float = 12

    public init() {}

    public mutating func orbit(dx: Float, dy: Float) {
        yaw += dx; pitch = max(-Self.pitchLimit, min(Self.pitchLimit, pitch + dy))
    }
    public mutating func zoom(by delta: Float) {
        zoom = max(Self.zoomRange.lowerBound, min(Self.zoomRange.upperBound, zoom + delta))
    }
    public mutating func setDepthSpacing(_ value: Float) {
        explosion = max(Self.depthSpacingRange.lowerBound, min(Self.depthSpacingRange.upperBound, value))
    }

    /// Projection × view × model for the given nodes. The scene is centered on the nodes' bounds.
    public func matrix(nodes: [ViewNode], aspect: Float) -> simd_float4x4 {
        let pts = nodes.flatMap(\.corners)
        let lo = pts.reduce(SIMD2<Float>(repeating: .greatestFiniteMagnitude), simd_min)
        let hi = pts.reduce(SIMD2<Float>(repeating: -.greatestFiniteMagnitude), simd_max)
        let center = pts.isEmpty ? .zero : (lo + hi) / 2, span = pts.isEmpty ? Float(800) : max(1, max(hi.x - lo.x, hi.y - lo.y))
        let depth = Float(nodes.map(\.depth).max() ?? 0) * explosion, dist = (span + depth) * 1.8 / max(0.1, min(zoom, 8))
        let near: Float = 0.1, far = max(10000, dist + span * 20 + depth * 10), f: Float = 2.41421356
        func trans(_ v: SIMD3<Float>) -> simd_float4x4 { var m = matrix_identity_float4x4; m.columns.3 = SIMD4(v, 1); return m }
        let proj = simd_float4x4(columns: (SIMD4(f / max(0.01, aspect), 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0)))
        let rot = simd_float4x4(simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))) * simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
        return proj * trans(SIMD3(0, 0, -dist)) * rot * trans(SIMD3(-center.x, center.y, -depth / 2))
    }
    /// The node's four corners in clip space. Screen y grows downward, scene y grows upward.
    public func clipCorners(_ node: ViewNode, matrix: simd_float4x4) -> [SIMD4<Float>] {
        node.corners.map { matrix * SIMD4($0.x, -$0.y, Float(node.depth) * explosion, 1) }
    }
    /// Sutherland–Hodgman clipping against the six planes of the Metal clip volume (0 ≤ z ≤ w).
    public static func clipped(_ input: [SIMD4<Float>]) -> [SIMD4<Float>] {
        let planes: [(SIMD4<Float>) -> Float] = [{ $0.x + $0.w }, { $0.w - $0.x }, { $0.y + $0.w }, { $0.w - $0.y }, { $0.z }, { $0.w - $0.z }]
        return planes.reduce(input) { prev, plane in
            guard var a = prev.last else { return [] }
            var out: [SIMD4<Float>] = [], da = plane(a)
            for b in prev {
                let db = plane(b)
                if (da >= 0) != (db >= 0) { out.append(a + (b - a) * (da / (da - db))) }
                if db >= 0 { out.append(b) }
                a = b; da = db
            }
            return out
        }
    }
    /// The visible part of the node as a polygon in view points (origin top-left).
    public func projected(_ node: ViewNode, matrix: simd_float4x4, size: SIMD2<Float>) -> [SIMD2<Float>] {
        Self.clipped(clipCorners(node, matrix: matrix)).compactMap { p in p.w > 0 ? SIMD2((p.x / p.w + 1) * size.x / 2, (1 - p.y / p.w) * size.y / 2) : nil }
    }
    public static func contains(_ point: SIMD2<Float>, polygon: [SIMD2<Float>]) -> Bool {
        guard polygon.count >= 3, var a = polygon.last else { return false }
        var inside = false
        for b in polygon {
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            a = b
        }
        return inside
    }
    /// Painter's order: farthest first. Equal depths keep the captured stacking order.
    public func ordered(_ nodes: [ViewNode], matrix: simd_float4x4) -> [ViewNode] {
        let depths = nodes.map { n -> Float in
            let p = clipCorners(n, matrix: matrix)
            return p.isEmpty ? 0 : p.reduce(0) { $0 + $1.z / max(0.0001, $1.w) } / Float(p.count)
        }
        return nodes.indices.sorted { depths[$0] == depths[$1] ? $0 < $1 : depths[$0] > depths[$1] }.map { nodes[$0] }
    }
}

/// A short eased move between two camera poses, used by the step buttons and the camera reset.
/// With Reduce Motion on, the duration is zero and the camera jumps to the destination.
/// Dragging and scrolling are direct manipulation and never go through a transition.
public struct ViewInspectorCameraTransition: Equatable {
    public static let standardDuration: TimeInterval = 0.18
    public let from, to: ViewInspectorCamera
    public let duration: TimeInterval

    public init(from: ViewInspectorCamera, to: ViewInspectorCamera, reduceMotion: Bool) {
        self.from = from; self.to = to
        duration = reduceMotion || from == to ? 0 : Self.standardDuration
    }
    public var isInstant: Bool { duration <= 0 }

    /// The camera `elapsed` seconds into the transition. It is exactly `to` at and after the end.
    public func camera(at elapsed: TimeInterval) -> ViewInspectorCamera {
        guard duration > 0, elapsed < duration else { return to }
        let t = Float(max(0, elapsed) / duration), eased = 1 - (1 - t) * (1 - t) * (1 - t)
        func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * eased }
        var camera = to
        camera.yaw = mix(from.yaw, to.yaw); camera.pitch = mix(from.pitch, to.pitch)
        camera.zoom = mix(from.zoom, to.zoom); camera.explosion = mix(from.explosion, to.explosion)
        return camera
    }
}
