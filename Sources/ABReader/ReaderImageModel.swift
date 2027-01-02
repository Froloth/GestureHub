/// How the reader draws the images of a page: in a fixed slot with the best protocol the terminal has,
/// in a fixed slot with half blocks only, or as one line of alt text.
public enum ReaderImageMode: String, Sendable, Equatable, CaseIterable {
    case auto
    case halfBlock = "half-block"
    case off
}

/// The fixed height of an inline image: one header line and a stage of seven. Every state of the slot
/// takes exactly these lines, so the text below never moves while a picture loads or fails.
public enum ReaderImageSlot {
    public static let reservedRows = 8
    public static let stageRows = 7
    /// Widest picture kept, in pixels: enough for a terminal stage, small enough to draw fast.
    public static let maximumPixelWidth = 320
}

/// The image of one reader block: its number among the images of the page, in document order, and its
/// alt text.
public struct ReaderImageSlotRef: Sendable, Equatable {
    public var index: Int
    public var alt: String
    public var reservedRows: Int

    public init(index: Int, alt: String, reservedRows: Int = ReaderImageSlot.reservedRows) {
        self.index = index
        self.alt = alt
        self.reservedRows = reservedRows
    }
}
