public import TerminalUI

/// Normalized crop window inside a pixel frame: top-left `(minX, minY)` and width/height `span` in `0...1`.
public struct NormalizedCrop: Sendable, Equatable {
    public var minX: Double
    public var minY: Double
    public var span: Double

    public init(minX: Double, minY: Double, span: Double) {
        self.minX = minX
        self.minY = minY
        self.span = span
    }
}

/// Software zoom and pan window over a screencast frame in the pixel view.
///
/// Works identically for Kitty graphics (`.rgba32` crops) and half-block rendering without needing
/// browser-side page zoom that could break responsive site layouts or trigger CAPTCHA reloads.
public struct PixelZoom: Sendable, Equatable {
    public static let steps: [Double] = [1.0, 1.5, 2.0, 2.5, 3.0, 4.0]
    public static let defaultPanStep = 0.2

    public var scale: Double
    public var centerX: Double
    public var centerY: Double

    public init(scale: Double = 1.0, centerX: Double = 0.5, centerY: Double = 0.5) {
        self.scale = scale
        self.centerX = centerX
        self.centerY = centerY
        clampCenter()
    }

    public var isZoomed: Bool { scale > 1.001 }

    public var label: String {
        let tenths = Int((scale * 10).rounded())
        return tenths.isMultiple(of: 10) ? "\(tenths / 10)×" : "\(tenths / 10).\(tenths % 10)×"
    }

    public var normalizedCrop: NormalizedCrop {
        let span = 1.0 / max(1.0, scale)
        let half = span / 2
        let minX = min(max(0, centerX - half), 1.0 - span)
        let minY = min(max(0, centerY - half), 1.0 - span)
        return NormalizedCrop(minX: minX, minY: minY, span: span)
    }

    public mutating func zoomIn() {
        if let next = Self.steps.first(where: { $0 > scale + 0.05 }) {
            setScale(next)
        }
    }

    public mutating func zoomOut() {
        if let previous = Self.steps.last(where: { $0 < scale - 0.05 }) {
            setScale(previous)
        }
    }

    public mutating func setScale(_ target: Double) {
        let clamped = min(max(target, Self.steps.first ?? 1.0), Self.steps.last ?? 4.0)
        scale = clamped
        if !isZoomed {
            centerX = 0.5
            centerY = 0.5
        } else {
            clampCenter()
        }
    }

    public mutating func reset() {
        scale = 1.0
        centerX = 0.5
        centerY = 0.5
    }

    /// Pans the zoomed window by fractions of the visible crop width/height.
    public mutating func pan(dx: Double, dy: Double) {
        guard isZoomed else { return }
        let span = 1.0 / max(1.0, scale)
        centerX += dx * span
        centerY += dy * span
        clampCenter()
    }

    private mutating func clampCenter() {
        let half = 0.5 / max(1.0, scale)
        centerX = min(max(half, centerX), 1.0 - half)
        centerY = min(max(half, centerY), 1.0 - half)
    }

    /// Maps a terminal cell inside `imageRect` to the viewport point under its center, accounting for zoom.
    public func viewportPoint(
        cell: TerminalPoint, imageRect: TerminalRect, frame: PixelFrame
    ) -> ViewportPoint? {
        guard isZoomed else {
            return PixelGeometry.viewportPoint(cell: cell, imageRect: imageRect, frame: frame)
        }
        guard !imageRect.isEmpty, imageRect.contains(cell) else { return nil }
        let normalizedX = (Double(cell.x - imageRect.minX) + 0.5) / Double(imageRect.width)
        let normalizedY = (Double(cell.y - imageRect.minY) + 0.5) / Double(imageRect.height)
        let crop = normalizedCrop
        return ViewportPoint(
            x: (crop.minX + normalizedX * crop.span) * frame.viewportWidth,
            y: (crop.minY + normalizedY * crop.span) * frame.viewportHeight)
    }

    /// Maps a terminal cell to the nearest edge inside the currently visible crop while a button is held.
    public func clampedViewportPoint(
        cell: TerminalPoint, imageRect: TerminalRect, frame: PixelFrame
    ) -> ViewportPoint? {
        guard !imageRect.isEmpty else { return nil }
        let inside = TerminalPoint(
            x: min(max(cell.x, imageRect.minX), imageRect.maxX - 1),
            y: min(max(cell.y, imageRect.minY), imageRect.maxY - 1))
        return viewportPoint(cell: inside, imageRect: imageRect, frame: frame)
    }

    /// Extracts the cropped RGBA region matching `normalizedCrop`.
    public func crop(rgba image: RGBAImage) -> RGBAImage {
        guard isZoomed else { return image }
        let crop = normalizedCrop
        let sourceWidth = image.pixelSize.width
        let sourceHeight = image.pixelSize.height
        let cropWidth = max(1, min(sourceWidth, Int((Double(sourceWidth) * crop.span).rounded())))
        let cropHeight = max(1, min(sourceHeight, Int((Double(sourceHeight) * crop.span).rounded())))
        let originX = min(max(0, Int((crop.minX * Double(sourceWidth)).rounded())), sourceWidth - cropWidth)
        let originY = min(max(0, Int((crop.minY * Double(sourceHeight)).rounded())), sourceHeight - cropHeight)
        let rowBytes = cropWidth * 4
        var bytes: [UInt8] = []
        bytes.reserveCapacity(cropHeight * rowBytes)
        for row in originY..<(originY + cropHeight) {
            let start = (row * sourceWidth + originX) * 4
            bytes.append(contentsOf: image.rgba[start..<(start + rowBytes)])
        }
        return RGBAImage(pixelSize: TerminalSize(width: cropWidth, height: cropHeight), rgba: bytes) ?? image
    }

    /// Returns the Kitty image payload: direct PNG at `1×`, or the cropped `.rgba32` region when zoomed.
    public func kittyImage(for frame: PixelFrame) -> KittyImageData {
        guard isZoomed, let rgba = frame.rgba else { return frame.image }
        let cropped = crop(rgba: rgba)
        return KittyImageData(
            contentHash: PixelGeometry.contentHash(cropped.rgba),
            bytes: cropped.rgba,
            format: .rgba32,
            pixelSize: cropped.pixelSize)
    }

    /// Returns the RGBA image for half-block rendering, cropped when zoomed.
    public func halfBlockImage(for frame: PixelFrame) -> RGBAImage? {
        guard let rgba = frame.rgba else { return nil }
        return isZoomed ? crop(rgba: rgba) : rgba
    }
}
