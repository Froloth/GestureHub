public import ABCore
public import ABReader
public import TerminalUI

/// One picture of the page, cropped from a viewport screenshot: its pixels for half blocks and the same
/// pixels as a Kitty image.
public struct ReaderImageAsset: Sendable {
    public var rgba: RGBAImage
    public var kitty: KittyImageData
    public var pixelWidth: Int
    public var pixelHeight: Int

    /// The asset of `rgba`, its Kitty image hashed once so comparing two assets never walks their bytes.
    public init(rgba: RGBAImage) {
        self.rgba = rgba
        self.kitty = KittyImageData(
            contentHash: PixelGeometry.contentHash(rgba.rgba), bytes: rgba.rgba, format: .rgba32,
            pixelSize: rgba.pixelSize)
        self.pixelWidth = rgba.pixelSize.width
        self.pixelHeight = rgba.pixelSize.height
    }
}

extension ReaderImageAsset: Equatable {
    /// The hash and the size stand in for the bytes.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kitty.contentHash == rhs.kitty.contentHash && lhs.kitty.bytes.count == rhs.kitty.bytes.count
            && lhs.pixelWidth == rhs.pixelWidth && lhs.pixelHeight == rhs.pixelHeight
    }
}

/// Where the picture of one reader image slot is.
public enum ReaderImageLoadState: Sendable, Equatable {
    case pending
    case ready(ReaderImageAsset)
    case failed(String)
}

/// Where an `<img>` of the page is in the viewport, in CSS pixels, as an inline `page.screenshot` reports it.
public typealias DOMImageRect = PageImageRect

/// Cuts the pictures of reader images out of a viewport screenshot. Pure arithmetic on pixels.
public enum ReaderImageCropper {
    public static func crop(_ screenshot: RGBAImage, rect: DOMImageRect) -> ReaderImageAsset? {
        guard rect.viewportWidth > 0, rect.viewportHeight > 0, rect.x.isFinite, rect.y.isFinite,
              rect.width.isFinite, rect.height.isFinite
        else { return nil }
        let size = screenshot.pixelSize
        let scaleX = Double(size.width) / rect.viewportWidth
        let scaleY = Double(size.height) / rect.viewportHeight
        let left = clamp((rect.x * scaleX).rounded(.down), to: size.width)
        let top = clamp((rect.y * scaleY).rounded(.down), to: size.height)
        let right = clamp(((rect.x + rect.width) * scaleX).rounded(.up), to: size.width)
        let bottom = clamp(((rect.y + rect.height) * scaleY).rounded(.up), to: size.height)
        guard right - left >= 2, bottom - top >= 2 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity((right - left) * (bottom - top) * 4)
        for row in top..<bottom {
            let start = (row * size.width + left) * 4
            bytes += screenshot.rgba[start..<(start + (right - left) * 4)]
        }
        guard let cropped = RGBAImage(pixelSize: TerminalSize(width: right - left, height: bottom - top), rgba: bytes)
        else { return nil }
        return ReaderImageAsset(rgba: shrunk(cropped))
    }

    static func shrunk(_ image: RGBAImage) -> RGBAImage {
        let size = image.pixelSize
        guard size.width > ReaderImageSlot.maximumPixelWidth else { return image }
        let height = max(1, size.height * ReaderImageSlot.maximumPixelWidth / size.width)
        return image.sampled(width: ReaderImageSlot.maximumPixelWidth, height: height)
    }

    private static func clamp(_ value: Double, to limit: Int) -> Int {
        Int(min(max(0, value), Double(limit)))
    }

    public static func match(_ slots: [ReaderImageSlotRef], rects: [DOMImageRect]) -> [Int: DOMImageRect] {
        var used = Set<Int>()
        var matched: [Int: DOMImageRect] = [:]
        for slot in slots {
            let byAlt = slot.alt.isEmpty ? nil : rects.first { !used.contains($0.index) && $0.alt == slot.alt }
            let byIndex = rects.first { !used.contains($0.index) && $0.index == slot.index }
            guard let rect = byAlt ?? byIndex else { continue }
            used.insert(rect.index)
            matched[slot.index] = rect
        }
        return matched
    }

    public static func results(
        for slots: [ReaderImageSlotRef], rects: [DOMImageRect], screenshot: RGBAImage?
    ) -> [Int: ReaderImageLoadState] {
        let matched = match(slots, rects: rects)
        var results: [Int: ReaderImageLoadState] = [:]
        for slot in slots {
            guard let rect = matched[slot.index] else {
                results[slot.index] = .failed("image unavailable")
                continue
            }
            if let screenshot, let asset = crop(screenshot, rect: rect) {
                results[slot.index] = .ready(asset)
            } else {
                results[slot.index] = .failed("outside viewport")
            }
        }
        return results
    }
}
