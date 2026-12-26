internal import ABCore
internal import CoreGraphics

/// A width and a height: the page viewport in CSS pixels, or a view in points.
struct PortalSize: Equatable, Sendable {
    var width: Double
    var height: Double

    var isValid: Bool { width.isFinite && height.isFinite && width > 0 && height > 0 }
    /// The whole area as a rectangle at the origin.
    var full: ViewportRect { ViewportRect(x: 0, y: 0, width: width, height: height) }
}

/// Where a crop is drawn inside a view: the picture's rectangle and how many points one CSS pixel takes.
struct PortalFit: Equatable, Sendable {
    var contentRect: CGRect
    var scale: Double
}

/// The geometry of the portal: which part of the viewport is shown, where it is drawn and how a point of
/// the view maps back to the page. Pure values, so every rule is tested without a window.
enum PortalGeometry {
    /// CSS pixels shown around a gate.
    static let padding = 24.0
    /// The smallest crop, so a small gate still comes with enough of the page to recognise it.
    static let minCropSize = PortalSize(width: 360, height: 240)
    /// A crop that covers this share of the viewport or more is shown as the whole viewport.
    static let snapToFullRatio = 0.75
    static let minWindowSize = PortalSize(width: 420, height: 320)
    static let maxWindowSize = PortalSize(width: 960, height: 680)
    /// A small crop is enlarged at most this far when the window is sized.
    static let maxWindowUpscale = 1.5

    // MARK: - Crop

    /// The viewport rectangle to show: the whole viewport when forced, the explicit crop when given, else
    /// the gate region with padding, or the whole viewport without a gate.
    static func effectiveCrop(
        region: ViewportRect?, viewport: PortalSize, explicitCrop: ViewportRect?, forceFull: Bool
    ) -> ViewportRect {
        let full = viewport.full
        if forceFull { return full }
        if let explicitCrop {
            return explicitCrop.clamped(toWidth: viewport.width, height: viewport.height) ?? full
        }
        guard let region,
            let padded = region.padded(by: padding).clamped(toWidth: viewport.width, height: viewport.height)
        else { return full }
        let crop = expanded(padded, toAtLeast: minCropSize, in: viewport)
        return crop.area >= snapToFullRatio * full.area ? full : crop
    }

    /// The gate region the crop follows after a new observation.
    ///
    /// Nothing changes while the left button is held. A navigation starts again from what was observed.
    /// Otherwise the region only grows: a missing observation keeps it, and one that moved or grew outside
    /// it is joined to it, so the picture never shrinks or jumps away under the pointer.
    static func nextCrop(
        current: ViewportRect?, observed: ViewportRect?, viewport: PortalSize, navigated: Bool, isButtonHeld: Bool
    ) -> ViewportRect? {
        if isButtonHeld { return current }
        let seen = observed.flatMap { $0.clamped(toWidth: viewport.width, height: viewport.height) }
        if navigated { return seen }
        guard let seen else { return current }
        guard let current else { return seen }
        if contains(current, seen) { return current }
        return ViewportRect.union([current, seen])
    }

    private static func contains(_ outer: ViewportRect, _ inner: ViewportRect) -> Bool {
        inner.x >= outer.x && inner.y >= outer.y && inner.maxX <= outer.maxX && inner.maxY <= outer.maxY
    }

    /// `rect` grown around its centre to at least `minimum`, kept inside the viewport.
    private static func expanded(_ rect: ViewportRect, toAtLeast minimum: PortalSize, in viewport: PortalSize)
        -> ViewportRect {
        let width = min(max(rect.width, minimum.width), viewport.width)
        let height = min(max(rect.height, minimum.height), viewport.height)
        let x = clamp(rect.x + (rect.width - width) / 2, 0, viewport.width - width)
        let y = clamp(rect.y + (rect.height - height) / 2, 0, viewport.height - height)
        return ViewportRect(x: x, y: y, width: width, height: height)
    }

    // MARK: - Drawing

    /// Where `crop` is drawn in a flipped view of size `bounds`, keeping its aspect ratio and centred.
    static func aspectFit(crop: ViewportRect, in bounds: PortalSize) -> PortalFit? {
        guard crop.isValid, bounds.isValid else { return nil }
        let scale = min(bounds.width / crop.width, bounds.height / crop.height)
        let width = crop.width * scale
        let height = crop.height * scale
        let rect = CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
        return PortalFit(contentRect: rect, scale: scale)
    }

    /// The pixels of a frame that show `crop`, with the origin at the top left as `CGImage.cropping(to:)`
    /// takes it. Nil when the crop has no pixel inside the frame.
    static func pixelRect(crop: ViewportRect, viewport: PortalSize, pixelWidth: Int, pixelHeight: Int) -> CGRect? {
        guard crop.isValid, viewport.isValid, pixelWidth > 0, pixelHeight > 0 else { return nil }
        let scaleX = Double(pixelWidth) / viewport.width
        let scaleY = Double(pixelHeight) / viewport.height
        let left = clamp((crop.x * scaleX).rounded(), 0, Double(pixelWidth))
        let top = clamp((crop.y * scaleY).rounded(), 0, Double(pixelHeight))
        let right = clamp((crop.maxX * scaleX).rounded(), 0, Double(pixelWidth))
        let bottom = clamp((crop.maxY * scaleY).rounded(), 0, Double(pixelHeight))
        guard right > left, bottom > top else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    // MARK: - Pointer

    /// The viewport point under a point of the view.
    ///
    /// A hover, a press and the wheel act only on the picture: with `allowOutside` false a point in the
    /// margins beside it gives nil. A drag goes on outside the picture and the window, so with
    /// `allowOutside` true the point is kept inside the viewport instead.
    static func viewportPoint(
        forViewPoint point: CGPoint, inBounds bounds: PortalSize, crop: ViewportRect, viewport: PortalSize,
        allowOutside: Bool
    ) -> (x: Double, y: Double)? {
        guard viewport.isValid, let fit = aspectFit(crop: crop, in: bounds) else { return nil }
        let content = fit.contentRect
        let isInside =
            point.x >= content.minX && point.x <= content.maxX && point.y >= content.minY && point.y <= content.maxY
        guard allowOutside || isInside else { return nil }
        let x = crop.x + (point.x - content.minX) / fit.scale
        let y = crop.y + (point.y - content.minY) / fit.scale
        guard x.isFinite, y.isFinite else { return nil }
        return (clamp(x, 0, viewport.width), clamp(y, 0, viewport.height))
    }

    /// CSS pixels for one line of a wheel that reports lines, not points.
    static let wheelLinePixels = 40.0

    /// The wheel distance for the page from the scrolling delta of a macOS event. Positive scrolls toward
    /// the end of the page, so the sign turns around; a trackpad reports points, a wheel reports lines.
    static func wheelDelta(scrollingDeltaY: Double, isPrecise: Bool) -> Double {
        guard scrollingDeltaY.isFinite else { return 0 }
        return -scrollingDeltaY * (isPrecise ? 1 : wheelLinePixels)
    }

    // MARK: - Window

    /// The size of the picture area of the window for `crop`: the crop's aspect ratio, enlarged at most
    /// `maxWindowUpscale`, no larger than the largest window without its `chromeHeight`. The window itself is
    /// never smaller than `minWindowSize`; a picture smaller than that is centred in it.
    static func windowContentSize(crop: ViewportRect, chromeHeight: Double) -> PortalSize {
        let maxCanvas = PortalSize(width: maxWindowSize.width, height: maxWindowSize.height - chromeHeight)
        let minCanvas = PortalSize(width: minWindowSize.width, height: minWindowSize.height - chromeHeight)
        guard crop.isValid else { return minCanvas }
        let scale = min(maxCanvas.width / crop.width, maxCanvas.height / crop.height, maxWindowUpscale)
        return PortalSize(
            width: max(minCanvas.width, (crop.width * scale).rounded()),
            height: max(minCanvas.height, (crop.height * scale).rounded()))
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), max(lower, upper))
    }
}
