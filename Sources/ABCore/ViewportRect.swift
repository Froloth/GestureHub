/// A rectangle in viewport CSS pixels.
public struct ViewportRect: Sendable, Equatable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var area: Double { max(0, width) * max(0, height) }
    public var isValid: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
    }

    public func padded(by margin: Double) -> Self {
        Self(x: x - margin, y: y - margin, width: width + 2 * margin, height: height + 2 * margin)
    }

    public func clamped(toWidth maxWidth: Double, height maxHeight: Double) -> Self? {
        guard isValid, maxWidth.isFinite, maxHeight.isFinite else { return nil }
        let left = max(0, x)
        let top = max(0, y)
        let clipped = Self(
            x: left, y: top, width: min(maxX, maxWidth) - left, height: min(maxY, maxHeight) - top)
        return clipped.isValid ? clipped : nil
    }

    public static func union(_ rects: [Self]) -> Self? {
        let valid = rects.lazy.filter(\.isValid)
        guard let first = valid.first else { return nil }
        var left = first.x
        var top = first.y
        var right = first.maxX
        var bottom = first.maxY
        for rect in valid.dropFirst() {
            left = min(left, rect.x)
            top = min(top, rect.y)
            right = max(right, rect.maxX)
            bottom = max(bottom, rect.maxY)
        }
        return Self(x: left, y: top, width: right - left, height: bottom - top)
    }
}
