import ABCore
import CoreGraphics
import Testing

@testable import ABPortal

@Suite struct PortalGeometryTests {
    private let viewport = PortalSize(width: 1280, height: 800)
    private var full: ViewportRect { ViewportRect(x: 0, y: 0, width: 1280, height: 800) }

    private func crop(region: ViewportRect?, explicit: ViewportRect? = nil, forceFull: Bool = false) -> ViewportRect {
        PortalGeometry.effectiveCrop(region: region, viewport: viewport, explicitCrop: explicit, forceFull: forceFull)
    }

    // MARK: - effectiveCrop

    @Test func forcedFullWinsOverEverything() {
        let region = ViewportRect(x: 500, y: 300, width: 300, height: 80)
        #expect(crop(region: region, explicit: region, forceFull: true) == full)
    }

    @Test func anExplicitCropIsClampedToTheViewport() {
        #expect(
            crop(region: nil, explicit: ViewportRect(x: 1200, y: -20, width: 400, height: 120))
                == ViewportRect(x: 1200, y: 0, width: 80, height: 100))
        // Entirely outside: nothing of it is in the viewport, so the whole page is shown.
        #expect(crop(region: nil, explicit: ViewportRect(x: 2000, y: 0, width: 10, height: 10)) == full)
        // It is taken as given: no padding and no minimum size.
        let small = ViewportRect(x: 10, y: 10, width: 50, height: 40)
        #expect(crop(region: ViewportRect(x: 0, y: 0, width: 900, height: 700), explicit: small) == small)
    }

    @Test func aGateRegionIsPadded() {
        let region = ViewportRect(x: 400, y: 200, width: 400, height: 300)
        #expect(crop(region: region) == ViewportRect(x: 376, y: 176, width: 448, height: 348))
    }

    @Test func aSmallGateGrowsAroundItsCentreToTheMinimum() {
        // A 300x65 widget: padded to 348x113, then grown to 360x240 around the same centre.
        let region = ViewportRect(x: 490, y: 360, width: 300, height: 65)
        let shown = crop(region: region)
        #expect(shown == ViewportRect(x: 460, y: 272.5, width: 360, height: 240))
        #expect(shown.x + shown.width / 2 == region.x + region.width / 2)
    }

    @Test func aGateAtTheEdgeStaysInsideTheViewport() {
        #expect(
            crop(region: ViewportRect(x: 0, y: 0, width: 100, height: 50))
                == ViewportRect(x: 0, y: 0, width: 360, height: 240))
        #expect(
            crop(region: ViewportRect(x: 1200, y: 760, width: 80, height: 40))
                == ViewportRect(x: 920, y: 560, width: 360, height: 240))
    }

    @Test func aRegionThatCoversMostOfThePageSnapsToTheWholePage() {
        // Padded to 1200x640, exactly 75% of 1280x800: the whole page. One pixel less: still the region.
        #expect(crop(region: ViewportRect(x: 24, y: 24, width: 1152, height: 592)) == full)
        #expect(
            crop(region: ViewportRect(x: 24, y: 24, width: 1152, height: 591))
                == ViewportRect(x: 0, y: 0, width: 1200, height: 639))
        let justBelow = crop(region: ViewportRect(x: 100, y: 100, width: 900, height: 500))
        #expect(justBelow == ViewportRect(x: 76, y: 76, width: 948, height: 548))
        #expect(justBelow.area / full.area < PortalGeometry.snapToFullRatio)
    }

    @Test func noGateOrAnUnusableRegionShowsTheWholePage() {
        #expect(crop(region: nil) == full)
        #expect(crop(region: ViewportRect(x: 5000, y: 5000, width: 10, height: 10)) == full)
        #expect(crop(region: ViewportRect(x: 0, y: 0, width: .nan, height: 10)) == full)
    }

    @Test func aViewportSmallerThanTheMinimumCropIsShownWhole() {
        let small = PortalSize(width: 300, height: 200)
        let shown = PortalGeometry.effectiveCrop(
            region: ViewportRect(x: 100, y: 80, width: 40, height: 20), viewport: small, explicitCrop: nil,
            forceFull: false)
        #expect(shown == small.full)
    }

    // MARK: - nextCrop

    private func next(
        _ current: ViewportRect?, _ observed: ViewportRect?, navigated: Bool = false, held: Bool = false
    ) -> ViewportRect? {
        PortalGeometry.nextCrop(
            current: current, observed: observed, viewport: viewport, navigated: navigated, isButtonHeld: held)
    }

    @Test func aHeldButtonFreezesTheCrop() {
        let current = ViewportRect(x: 100, y: 100, width: 200, height: 100)
        let other = ViewportRect(x: 600, y: 500, width: 300, height: 200)
        #expect(next(current, other, held: true) == current)
        #expect(next(current, nil, navigated: true, held: true) == current)
        #expect(next(nil, other, navigated: true, held: true) == nil)
    }

    @Test func aNavigationStartsAgainFromWhatIsSeen() {
        let current = ViewportRect(x: 100, y: 100, width: 600, height: 400)
        let small = ViewportRect(x: 300, y: 200, width: 100, height: 50)
        #expect(next(current, small, navigated: true) == small)
        #expect(next(current, nil, navigated: true) == nil)
    }

    @Test func aMissingObservationNeverCollapsesTheCrop() {
        let current = ViewportRect(x: 100, y: 100, width: 200, height: 100)
        #expect(next(current, nil) == current)
        #expect(next(nil, nil) == nil)
        // Seen, but nowhere in the viewport: the same as not seen.
        #expect(next(current, ViewportRect(x: 3000, y: 0, width: 10, height: 10)) == current)
    }

    @Test func theFirstObservationIsAdopted() {
        let seen = ViewportRect(x: 300, y: 200, width: 100, height: 50)
        #expect(next(nil, seen) == seen)
        #expect(next(nil, ViewportRect(x: 1250, y: 780, width: 100, height: 100))
            == ViewportRect(x: 1250, y: 780, width: 30, height: 20))
    }

    @Test func theCropFollowsAGateThatMovesOrGrowsAndNeverShrinks() {
        let current = ViewportRect(x: 100, y: 100, width: 200, height: 100)
        // Shrunk inside: exactly the same value comes back, also with fractions.
        #expect(next(current, ViewportRect(x: 150, y: 120, width: 50, height: 20)) == current)
        let fractional = ViewportRect(x: 0.1, y: 0.1, width: 0.2, height: 0.7)
        #expect(next(fractional, fractional) == fractional)
        // Grown: the crop grows with it.
        #expect(next(current, ViewportRect(x: 100, y: 100, width: 300, height: 250))
            == ViewportRect(x: 100, y: 100, width: 300, height: 250))
        // Moved away: both places stay in view.
        #expect(next(current, ViewportRect(x: 500, y: 400, width: 100, height: 100))
            == ViewportRect(x: 100, y: 100, width: 500, height: 400))
    }

    // MARK: - aspectFit

    @Test func aCropIsCentredWithItsAspectRatio() throws {
        let wide = try #require(
            PortalGeometry.aspectFit(
                crop: ViewportRect(x: 100, y: 50, width: 400, height: 200), in: PortalSize(width: 800, height: 600)))
        #expect(wide.scale == 2)
        #expect(wide.contentRect == CGRect(x: 0, y: 100, width: 800, height: 400))

        let tall = try #require(
            PortalGeometry.aspectFit(
                crop: ViewportRect(x: 0, y: 0, width: 200, height: 400), in: PortalSize(width: 800, height: 600)))
        #expect(tall.scale == 1.5)
        #expect(tall.contentRect == CGRect(x: 250, y: 0, width: 300, height: 600))
    }

    @Test func nothingFitsInAnEmptyViewOrCrop() {
        let crop = ViewportRect(x: 0, y: 0, width: 100, height: 100)
        #expect(PortalGeometry.aspectFit(crop: crop, in: PortalSize(width: 0, height: 600)) == nil)
        #expect(
            PortalGeometry.aspectFit(
                crop: ViewportRect(x: 0, y: 0, width: 0, height: 100), in: PortalSize(width: 800, height: 600)) == nil)
    }

    // MARK: - viewportPoint

    private let bounds = PortalSize(width: 800, height: 600)
    private let gate = ViewportRect(x: 100, y: 50, width: 400, height: 200)

    private func point(_ x: Double, _ y: Double, allowOutside: Bool) -> (x: Double, y: Double)? {
        PortalGeometry.viewportPoint(
            forViewPoint: CGPoint(x: x, y: y), inBounds: bounds, crop: gate, viewport: viewport,
            allowOutside: allowOutside)
    }

    @Test func aPointOfThePictureMapsIntoTheCrop() throws {
        // The picture is at (0, 100) 800x400, two points for one CSS pixel.
        let centre = try #require(point(400, 300, allowOutside: false))
        #expect(centre.x == 300 && centre.y == 150)
        let topLeft = try #require(point(0, 100, allowOutside: false))
        #expect(topLeft.x == 100 && topLeft.y == 50)
        let bottomRight = try #require(point(800, 500, allowOutside: false))
        #expect(bottomRight.x == 500 && bottomRight.y == 250)
    }

    @Test func theMarginsBesideThePictureTakeNoHoverPressOrWheel() {
        #expect(point(400, 99, allowOutside: false) == nil)
        #expect(point(400, 501, allowOutside: false) == nil)
        #expect(point(-1, 300, allowOutside: false) == nil)
        #expect(point(801, 300, allowOutside: false) == nil)
    }

    @Test func aDragGoesOnOutsideThePictureAndStopsAtTheViewport() throws {
        // Above the picture but still on the page: the crop is left behind, not the viewport.
        let above = try #require(point(400, 60, allowOutside: true))
        #expect(above.x == 300 && above.y == 30)
        // Far outside the window: kept at the edges of the viewport.
        let farAway = try #require(point(-5000, -5000, allowOutside: true))
        #expect(farAway.x == 0 && farAway.y == 0)
        let beyond = try #require(point(9000, 9000, allowOutside: true))
        #expect(beyond.x == 1280 && beyond.y == 800)
    }

    @Test func noPointMapsWithoutAUsableViewOrViewport() {
        let empty = PortalSize(width: 0, height: 0)
        #expect(
            PortalGeometry.viewportPoint(
                forViewPoint: .zero, inBounds: empty, crop: gate, viewport: viewport, allowOutside: true) == nil)
        #expect(
            PortalGeometry.viewportPoint(
                forViewPoint: .zero, inBounds: bounds, crop: gate, viewport: empty, allowOutside: true) == nil)
    }

    // MARK: - pixelRect

    @Test func theCropBecomesWholePixelsOfTheFrame() {
        // A 2560x1600 frame of a 1280x800 viewport: two pixels for one CSS pixel.
        #expect(
            PortalGeometry.pixelRect(crop: gate, viewport: viewport, pixelWidth: 2560, pixelHeight: 1600)
                == CGRect(x: 200, y: 100, width: 800, height: 400))
        // A frame scaled down to 640x400.
        #expect(
            PortalGeometry.pixelRect(crop: gate, viewport: viewport, pixelWidth: 640, pixelHeight: 400)
                == CGRect(x: 50, y: 25, width: 200, height: 100))
        #expect(
            PortalGeometry.pixelRect(crop: full, viewport: viewport, pixelWidth: 1280, pixelHeight: 800)
                == CGRect(x: 0, y: 0, width: 1280, height: 800))
    }

    @Test func thePixelsStayInsideTheFrame() {
        let overhanging = ViewportRect(x: 1200, y: 700, width: 400, height: 400)
        #expect(
            PortalGeometry.pixelRect(crop: overhanging, viewport: viewport, pixelWidth: 1280, pixelHeight: 800)
                == CGRect(x: 1200, y: 700, width: 80, height: 100))
        let fractional = ViewportRect(x: 10.4, y: 10.6, width: 100.2, height: 50.1)
        let pixels = PortalGeometry.pixelRect(crop: fractional, viewport: viewport, pixelWidth: 1280, pixelHeight: 800)
        #expect(pixels == CGRect(x: 10, y: 11, width: 101, height: 50))
    }

    @Test func aCropWithoutPixelsGivesNothing() {
        let outside = ViewportRect(x: 2000, y: 0, width: 10, height: 10)
        #expect(PortalGeometry.pixelRect(crop: outside, viewport: viewport, pixelWidth: 1280, pixelHeight: 800) == nil)
        #expect(PortalGeometry.pixelRect(crop: gate, viewport: viewport, pixelWidth: 0, pixelHeight: 800) == nil)
        #expect(
            PortalGeometry.pixelRect(
                crop: gate, viewport: PortalSize(width: 0, height: 0), pixelWidth: 1280, pixelHeight: 800) == nil)
    }

    // MARK: - Wheel and window

    @Test func theWheelTurnsTowardTheEndOfThePage() {
        #expect(PortalGeometry.wheelDelta(scrollingDeltaY: -12.5, isPrecise: true) == 12.5)
        #expect(PortalGeometry.wheelDelta(scrollingDeltaY: 3, isPrecise: true) == -3)
        #expect(PortalGeometry.wheelDelta(scrollingDeltaY: -1, isPrecise: false) == 40)
        #expect(PortalGeometry.wheelDelta(scrollingDeltaY: 0, isPrecise: false) == 0)
        #expect(PortalGeometry.wheelDelta(scrollingDeltaY: .nan, isPrecise: true) == 0)
    }

    @Test func theWindowIsSizedForTheCropWithinItsLimits() {
        // The whole page: as large as the largest window allows, 960x680 with a 36 point strip.
        #expect(PortalGeometry.windowContentSize(crop: full, chromeHeight: 36) == PortalSize(width: 960, height: 600))
        // The smallest crop: enlarged one and a half times.
        let small = ViewportRect(x: 0, y: 0, width: 360, height: 240)
        #expect(PortalGeometry.windowContentSize(crop: small, chromeHeight: 36) == PortalSize(width: 540, height: 360))
        // A sliver: never below the smallest window.
        let sliver = ViewportRect(x: 0, y: 0, width: 100, height: 20)
        #expect(PortalGeometry.windowContentSize(crop: sliver, chromeHeight: 36) == PortalSize(width: 420, height: 284))
        // A tall crop: the height is the limit.
        let tall = ViewportRect(x: 0, y: 0, width: 400, height: 800)
        #expect(PortalGeometry.windowContentSize(crop: tall, chromeHeight: 36) == PortalSize(width: 420, height: 644))
    }
}
