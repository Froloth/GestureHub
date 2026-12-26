import AppKit
import MetalKit
import QuartzCore
import ImageIO
import UniformTypeIdentifiers
import simd

/// The Metal view of the 3D scene. Its mouse, scroll and key handlers only report gestures to the
/// window controller, which changes the camera or the selection. None of them reaches the target app.
final class ViewInspectorSceneView: MTKView {
    var onPick: (SIMD2<Float>) -> Void = { _ in }, onOrbit: (Float, Float) -> Void = { _, _ in }, onZoom: (Float) -> Void = { _ in }
    private var dragged = false
    private static let arrowDeltas: [UInt16: (Float, Float)] = [123: (-0.1, 0), 124: (0.1, 0), 125: (0, 0.1), 126: (0, -0.1)]
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with e: NSEvent) { dragged = false; window?.makeFirstResponder(self) }
    override func mouseDragged(with e: NSEvent) { dragged = true; onOrbit(Float(e.deltaX) * 0.01, Float(e.deltaY) * 0.01) }
    override func mouseUp(with e: NSEvent) { if !dragged { let p = convert(e.locationInWindow, from: nil); onPick(SIMD2(Float(p.x), Float(p.y))) } }
    override func scrollWheel(with e: NSEvent) { onZoom(Float(e.scrollingDeltaY) * 0.01) }
    override func keyDown(with e: NSEvent) { if let (dx, dy) = Self.arrowDeltas[e.keyCode] { onOrbit(dx, dy) } else { super.keyDown(with: e) } }
}

/// Draws the captured views as textured quads, one layer per hierarchy depth. It renders on demand
/// (`needsDisplay`) from an immutable snapshot and never asks for new data.
final class ViewInspectorRenderer: NSObject, MTKViewDelegate {
    struct Vertex { var position: SIMD4<Float>; var uv: SIMD2<Float> }
    private let queue: MTLCommandQueue, pipeline, outline: MTLRenderPipelineState
    private weak var view: MTKView?
    private var textures: [String: MTLTexture] = [:], snapshot: ViewInspectorSnapshot?
    var cachedTextureCount: Int { textures.count }
    private(set) var textureFailures: [String: String] = [:]
    private(set) var camera = ViewInspectorCamera()
    var selection: String?
    private var transitionTimer: Timer?

    init(view: MTKView) throws {
        guard let dev = MTLCreateSystemDefaultDevice(), let queue = dev.makeCommandQueue() else { throw ViewInspectorError("3D unavailable: Metal device/queue") }
        self.queue = queue; self.view = view; view.device = dev; view.colorPixelFormat = .bgra8Unorm
        let src = """
        #include <metal_stdlib>
        using namespace metal;
        struct V { float4 p; float2 uv; }; struct O { float4 p [[position]]; float2 uv; };
        vertex O vertex_main(uint i [[vertex_id]], const device V *v [[buffer(0)]]) { return { v[i].p, v[i].uv }; }
        fragment float4 fragment_main(O in [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear); return t.sample(s, in.uv); }
        fragment float4 outline_main(O in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }
        """
        let lib = try dev.makeLibrary(source: src, options: nil), desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = lib.makeFunction(name: "vertex_main"); desc.fragmentFunction = lib.makeFunction(name: "fragment_main")
        if let a = desc.colorAttachments[0] {
            a.pixelFormat = .bgra8Unorm; a.isBlendingEnabled = true
            a.sourceRGBBlendFactor = .one; a.sourceAlphaBlendFactor = .one
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha; a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        desc.fragmentFunction = lib.makeFunction(name: "outline_main")
        outline = try dev.makeRenderPipelineState(descriptor: desc)
        super.init()
        view.isPaused = true; view.enableSetNeedsDisplay = true; view.delegate = self
        view.clearColor = MTLClearColorMake(0.08, 0.09, 0.11, 1)
        view.setAccessibilityLabel(String(localized: "뷰 3D 장면. 방향키 회전, 트랙패드 확대"))
    }
    /// Direct manipulation (drag, scroll, slider): applies at once and cancels a running transition.
    func setCamera(_ camera: ViewInspectorCamera) {
        transitionTimer?.invalidate(); transitionTimer = nil
        self.camera = camera; view?.needsDisplay = true
    }
    /// Discrete moves (step buttons, reset): a short eased transition that a newer move retargets
    /// from the current pose. With Reduce Motion on, the camera jumps to the destination.
    func moveCamera(to destination: ViewInspectorCamera,
                    reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        transitionTimer?.invalidate(); transitionTimer = nil
        let transition = ViewInspectorCameraTransition(from: camera, to: destination, reduceMotion: reduceMotion)
        guard !transition.isInstant else { setCamera(destination); return }
        let start = CACurrentMediaTime()
        transitionTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let elapsed = CACurrentMediaTime() - start
            self.camera = transition.camera(at: elapsed); self.view?.needsDisplay = true
            if elapsed >= transition.duration { timer.invalidate(); self.transitionTimer = nil }
        }
    }
    deinit { transitionTimer?.invalidate() }
    func releaseCapture() { snapshot = nil; textures.removeAll(); textureFailures.removeAll(); selection = nil; view?.needsDisplay = true }
    func replace(_ snapshot: ViewInspectorSnapshot) {
        releaseCapture(); self.snapshot = snapshot
        guard let dev = view?.device else { return }
        for a in snapshot.assets.values where snapshot.paintsTexture(a.nodeID) {
            do { textures[a.id] = try Self.texture(a, device: dev) } catch { textureFailures[a.id] = error.localizedDescription }
        }
        view?.needsDisplay = true
    }
    private static func texture(_ a: ViewTextureAsset, device: MTLDevice) throws -> MTLTexture {
        guard let src = CGImageSourceCreateWithData(a.data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) == 1, CGImageSourceGetType(src) as String? == UTType.png.identifier,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              props[kCGImagePropertyPixelWidth] as? Int == a.width, props[kCGImagePropertyPixelHeight] as? Int == a.height,
              let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              img.width == a.width, img.height == a.height else { throw ViewInspectorError("PNG decode/dimension mismatch") }
        var px = [UInt8](repeating: 0, count: a.width * a.height * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: a.width, height: a.height, bitsPerComponent: 8,
                                      bytesPerRow: a.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: a.width, height: a.height)); return true
        }
        guard ok else { throw ViewInspectorError("RGBA allocation failed") }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: a.width, height: a.height, mipmapped: false)
        desc.usage = .shaderRead; desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { throw ViewInspectorError("GPU texture allocation failed") }
        px.withUnsafeBytes { tex.replace(region: MTLRegionMake2D(0, 0, a.width, a.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: a.width * 4) }
        return tex
    }
    func candidates(at point: SIMD2<Float>) -> [String] {
        guard let view, let s = snapshot, view.bounds.width > 0, view.bounds.height > 0 else { return [] }
        let sz = SIMD2(Float(view.bounds.width), Float(view.bounds.height)), nodes = s.orderedNodes, m = camera.matrix(nodes: nodes, aspect: sz.x / sz.y)
        return camera.ordered(nodes, matrix: m).reversed().filter { ViewInspectorCamera.contains(point, polygon: camera.projected($0, matrix: m, size: sz)) }.map(\.id)
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.needsDisplay = true }
    func draw(in view: MTKView) {
        guard view.drawableSize.width > 0, view.drawableSize.height > 0, let drw = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor, let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        encodeFrame(in: enc, pixelSize: view.drawableSize); enc.endEncoding(); cmd.present(drw); cmd.commit()
    }
    /// Same frame path for the displayed drawable and bounded offscreen GPU verification.
    func encodeFrame(in enc: MTLRenderCommandEncoder, pixelSize: CGSize) {
        guard pixelSize.width > 0, pixelSize.height > 0 else { return }
        let nodes = snapshot?.orderedNodes ?? [], m = camera.matrix(nodes: nodes, aspect: Float(pixelSize.width / pixelSize.height))
        let uv: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        func draw(_ c: [SIMD4<Float>], _ ord: [Int], _ type: MTLPrimitiveType) {
            let v = ord.map { Vertex(position: c[$0], uv: uv[$0]) }
            v.withUnsafeBytes { enc.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
            enc.drawPrimitives(type: type, vertexStart: 0, vertexCount: v.count)
        }
        enc.setCullMode(.none)
        for n in camera.ordered(nodes, matrix: m) where n.corners.count == 4 {
            let c = camera.clipCorners(n, matrix: m), paints = snapshot?.paintsTexture(n.id) == true, tex = n.assetID.flatMap { textures[$0] }
            if paints, let tex { enc.setRenderPipelineState(pipeline); enc.setFragmentTexture(tex, index: 0); draw(c, [0, 1, 2, 0, 2, 3], .triangle) }
            if n.id == selection || (paints && tex == nil) {
                var col = n.id == selection ? SIMD4<Float>(1, 0.8, 0.2, 1) : SIMD4<Float>(0.6, 0.65, 0.75, 1)
                enc.setRenderPipelineState(outline); enc.setFragmentBytes(&col, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                draw(c, [0, 1, 2, 3, 0], .lineStrip)
            }
        }
    }
}
