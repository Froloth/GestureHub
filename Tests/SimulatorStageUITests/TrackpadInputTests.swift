import XCTest
import GestureStageKit
@testable import SimulatorStageUI

final class TrackpadInputTests: XCTestCase {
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
