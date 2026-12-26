import AppKit
import GestureKit
import SimBridge
@testable import SimulatorStageUI
import Testing

/// A scroll on the 3D screen holds a finger on the device. Work that starts meanwhile must not leave it there.
@MainActor
struct HeldScrollTests {
    private final class NoDevice: GHDeviceSession, @unchecked Sendable {
        override var udid: String { "held-scroll" }
        override var name: String { "Fake" }
        override var productFamily: String { "iPhone" }
        override var modelIdentifier: String { "" }
        override var screenPixelSize: CGSize { CGSize(width: 1206, height: 2622) }
        override var screenScale: Double { 3 }
        override var isBooted: Bool { true }
        override func interfaceOrientation() -> Int { 1 }
        override var rawDevice: Any { NSObject() }
        override var dataPath: String? { nil }
        override func integratedDisplays() -> [GHDisplayInfo] { [] }
        override func currentScreenID() -> UInt32 { 1 }
        override func currentDisplayUniqueID() -> String? { nil }
    }

    final class Host: SimulatorStageHost {
        let controller: DeviceController? = DeviceController(session: NoDevice(), developerDir: "", sink: nil)
        var isRunning = false
        var trackpadModeRawValue = "off"
        func exitTrackpadFocus() { trackpadModeRawValue = "seamless" }
        var touches: [TouchPhase] = []
        let live = LiveState()
        let ax = AXInspectorModel()
        var pointerMode = PointerMode.touch
        var pins: [NPoint] = []
        var directFingers = 1
        var displayRotation = 0
        var showFrame = true
        var showTouches = true
        var showTrails = true
        var screenHasKeyboardFocus = false
        var spec = GestureSpec(kind: .tap)
        var fold3DMode = Fold3DInteractionMode.touch
        var fold3DLandscapeTilt = false
        var fold3DResetToken = UUID()
        var is3DCameraDisplaced = false

        func directTouch(_ sample: TouchSample) { touches.append(sample.phase) }
        func releaseActiveTouch() {}
        func runGesture(_: GestureSpec?) {}
        func run(_: StepAction) {}
        func sendHID(page _: UInt32, usage _: UInt32, down _: Bool) {}
        func crownStep(_: Double) {}
        func setHinge(_: Double) {}
        func reset3DFoldView() {}
        func resetDeviceToDefaultState() {}
        func forwardMacKey(_: NSEvent) -> Bool { false }
        func visionHover(_: NPoint) {}
        func visionPinch(_: TouchPhase, at _: NPoint, twoHanded _: Bool) -> Bool { false }
        func visionTwoHand(_: VisionTwoHandChange) {}
        func visionBeginCameraDrag() -> VisionCamera? { nil }
        func visionCameraDrag(from _: VisionCamera, dx _: Double, dy _: Double, pan _: Bool) {}
    }

    private func scroll() throws -> NSEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 4, wheel2: 0, wheel3: 0))
        return try #require(NSEvent(cgEvent: event))
    }

    @Test func theEndReachesTheDeviceWhileWorkRuns() {
        let host = Host()
        host.isRunning = true
        for phase in [TouchPhase.began, .moved, .ended] { host.submit3DTouch(phase: phase, point: NPoint(0.5, 0.5), edge: nil) }
        #expect(host.touches == [.ended])
        for phase in [TouchPhase.began, .moved, .ended] {
            host.submitTrackpadTouch(TouchSample(t: 0, phase: phase, points: [NPoint(0.5, 0.5)]))
        }
        #expect(host.touches == [.ended, .ended])
    }

    @Test func aScrollLetsGoWhenWorkStarts() throws {
        let host = Host()
        let view = Foldable3DSceneView(frame: NSRect(x: 0, y: 0, width: 800, height: 700))
        view.configure(model: host)
        view.scrollScreenHit = .init(screenID: nil, visual: NPoint(0.5, 0.5), framebuffer: NPoint(0.5, 0.5), nativeRotation: 0)
        host.isRunning = true
        view.scrollWheel(with: try scroll())
        #expect(host.touches == [.ended] && view.scrollScreenHit == nil)
    }
}
