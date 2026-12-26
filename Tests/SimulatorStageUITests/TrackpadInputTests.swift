import AppKit
import XCTest
import GestureStageKit
@testable import SimulatorStageUI

final class TrackpadInputTests: XCTestCase {
    @MainActor
    func testEscapeReleasesFocusBeforeClearingPins() throws {
        let host = HeldScrollTests.Host()
        let view = ScreenNSView(frame: .zero)
        view.model = host
        let foldable = Foldable3DSceneView(frame: NSRect(x: 0, y: 0, width: 800, height: 700))
        foldable.configure(model: host)
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        for stage in [view, foldable] as [NSView] {
            host.pins = [NPoint(0.5, 0.5)]
            host.trackpadModeRawValue = "focus"
            stage.keyDown(with: escape)
            XCTAssertEqual(host.trackpadModeRawValue, "seamless")
            XCTAssertEqual(host.pins.count, 1)
            stage.keyDown(with: escape)
            XCTAssertTrue(host.pins.isEmpty)
        }
    }

    @MainActor
    func testDeactivationCancelsFocusBeforeTheNextViewUpdate() {
        let host = HeldScrollTests.Host()
        let view = ScreenNSView(frame: .zero)
        view.model = host
        for name in [NSApplication.willResignActiveNotification, NSApplication.didResignActiveNotification] {
            host.trackpadModeRawValue = "focus"
            NotificationCenter.default.post(name: name, object: nil)
            XCTAssertEqual(host.trackpadModeRawValue, "seamless")
        }
    }

    @MainActor
    func testOnlyTheStageWindowResigningKeyCancelsFocus() {
        _ = NSApplication.shared
        let host = HeldScrollTests.Host()
        let view = ScreenNSView(frame: .zero)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 500),
                              styleMask: .titled, backing: .buffered, defer: true)
        window.contentView = view
        view.model = host
        host.trackpadModeRawValue = "focus"
        let otherWindow = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: otherWindow)
        XCTAssertEqual(host.trackpadModeRawValue, "focus")
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertEqual(host.trackpadModeRawValue, "seamless")
    }

    func testFocusMapsWholePadAndUsesCurrentDisplayRotation() {
        let padTopLeft = NPoint(0, 1)
        let padBottomRight = NPoint(1, 0)
        let portrait = TrackpadMapping(display: DisplayMapping(rect: .zero, rotation: 0, framebufferAspect: 2.17))
        let landscape = TrackpadMapping(display: DisplayMapping(rect: .zero, rotation: 90, framebufferAspect: 2.17))
        let foldable = TrackpadMapping(display: DisplayMapping(rect: .zero, rotation: 270, framebufferAspect: 0.7))

        XCTAssertEqual(portrait.framebuffer(padTopLeft), NPoint(0, 0))
        XCTAssertEqual(portrait.framebuffer(padBottomRight), NPoint(1, 1))
        XCTAssertEqual(landscape.framebuffer(padTopLeft), NPoint(0, 1))
        XCTAssertEqual(foldable.framebuffer(padTopLeft), NPoint(1, 0))
        XCTAssertEqual(portrait.edge(for: NPoint(0.5, 0)), .bottom)
        XCTAssertEqual(landscape.edge(for: NPoint(0.5, 0)), .right)
    }

    func testFocusPreservesPhysicalSpacingAndReachesEdgesAcrossRotations() {
        for rotation in [0, 90, 180, 270] {
            let display = DisplayMapping(rect: .zero, rotation: rotation, framebufferAspect: 2.17)
            let mapping = TrackpadMapping(display: display, focusPadAspect: 1.5)
            let center = display.physical(display.toDisplay(framebuffer: mapping.framebuffer(NPoint(0.5, 0.5))))
            let right = display.physical(display.toDisplay(framebuffer: mapping.framebuffer(NPoint(0.6, 0.5))))
            let down = display.physical(display.toDisplay(framebuffer: mapping.framebuffer(NPoint(0.5, 0.35))))
            XCTAssertEqual(right.x - center.x, down.y - center.y, accuracy: 1e-9)
            XCTAssertEqual(display.toDisplay(framebuffer: mapping.framebuffer(NPoint(0, 1))), NPoint(0, 0))
            XCTAssertEqual(display.toDisplay(framebuffer: mapping.framebuffer(NPoint(1, 0))), NPoint(1, 1))
        }
    }

    func testSeamlessAnchorsCentroidAndPreservesPhysicalSpacing() {
        let display = DisplayMapping(rect: .zero, rotation: 0, framebufferAspect: 2.0)
        let mapping = TrackpadMapping(display: display, relative: .init(
            displayAnchor: NPoint(0.4, 0.6), padAnchor: NPoint(0.5, 0.5), padAspect: 2.0
        ))
        let center = mapping.framebuffer(NPoint(0.5, 0.5))
        let right = display.physical(mapping.framebuffer(NPoint(0.6, 0.5)))
        let down = display.physical(mapping.framebuffer(NPoint(0.5, 0.3)))
        let centerPhysical = display.physical(center)

        XCTAssertEqual(center, NPoint(0.4, 0.6))
        XCTAssertEqual(right.x - centerPhysical.x, down.y - centerPhysical.y, accuracy: 1e-9)
    }

    func testContactOrderIsStableWhenTheFingersCross() {
        var stream = TrackpadContactStream()
        let a = contact(1, 0.2)
        let b = contact(2, 0.8)
        XCTAssertEqual(stream.update(active: [a, b]).map(\.phase), [.began])
        let moved = stream.update(active: [contact(2, 0.1), contact(1, 0.9)])
        XCTAssertEqual(moved.map(\.phase), [.moved])
        XCTAssertEqual(moved.first?.points, [NPoint(0.9, 0.5), NPoint(0.1, 0.5)])
    }

    func testMembershipChangeEndsOldSlotsBeforeBeginningNewSlots() {
        var stream = TrackpadContactStream()
        _ = stream.update(active: [contact(1, 0.2), contact(2, 0.8)], edge: .left)
        let frames = stream.update(active: [contact(2, 0.75), contact(3, 0.9)], ended: [contact(1, 0.25)])

        XCTAssertEqual(frames.map(\.phase), [.ended, .began])
        XCTAssertEqual(frames.first?.points, [NPoint(0.25, 0.5), NPoint(0.75, 0.5)])
        XCTAssertEqual(frames.first?.edge, .left)
        XCTAssertEqual(frames.last?.points, [NPoint(0.75, 0.5), NPoint(0.9, 0.5)])
        XCTAssertNil(frames.last?.edge)
    }

    func testCancelEndsSequenceOnceAndAllowsANewSequence() {
        var stream = TrackpadContactStream()
        _ = stream.update(active: [contact(1, 0.2)], edge: .left)

        XCTAssertEqual(stream.cancel()?.phase, .ended)
        XCTAssertNil(stream.cancel())
        XCTAssertEqual(stream.update(active: [contact(2, 0.8)]).map(\.phase), [.began])
    }

    private func contact(_ id: Int, _ x: Double) -> TrackpadContact {
        TrackpadContact(id: id, point: NPoint(x, 0.5))
    }
}
