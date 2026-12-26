internal import ABCore

/// What the window shows: the gate region or the whole page, and which part of the viewport that is.
///
/// The region follows the gate by the rules of `PortalGeometry.nextCrop`, so the picture stays still under
/// a held button and never shrinks by itself.
struct PortalViewState: Equatable, Sendable {
    /// The crop of `--crop`. It replaces the gate region.
    let explicitCrop: ViewportRect?
    /// True while the whole viewport is shown: from `--full`, or after the person switched.
    private(set) var showsFull: Bool
    private(set) var region: ViewportRect?
    private(set) var viewport: PortalSize?
    private(set) var isButtonHeld = false
    /// A navigation heard of while the button was held: the region starts again with the next observation.
    private var hasPendingNavigation = false

    init(explicitCrop: ViewportRect?, showsFull: Bool) {
        self.explicitCrop = explicitCrop
        self.showsFull = showsFull
    }

    /// The viewport rectangle on show. Nil until the first frame said how large the viewport is.
    var crop: ViewportRect? {
        guard let viewport else { return nil }
        return PortalGeometry.effectiveCrop(
            region: region, viewport: viewport, explicitCrop: explicitCrop, forceFull: showsFull)
    }

    /// The title of the button that switches the view: it names what a click shows.
    var toggleTitle: String { showsFull ? "영역만 보기" : "전체 보기" }

    mutating func setViewport(_ size: PortalSize) {
        guard size.isValid else { return }
        viewport = size
    }

    mutating func setButtonHeld(_ isHeld: Bool) {
        isButtonHeld = isHeld
    }

    /// Switches between the region and the whole viewport. Not under a held button: the picture must not
    /// move below the pointer.
    mutating func toggleFull() {
        guard !isButtonHeld else { return }
        showsFull.toggle()
    }

    /// Takes in the gate region of a status read.
    mutating func observe(region observed: ViewportRect?, navigated: Bool) {
        guard !isButtonHeld else {
            hasPendingNavigation = hasPendingNavigation || navigated
            return
        }
        guard let viewport else {
            region = observed
            return
        }
        region = PortalGeometry.nextCrop(
            current: region, observed: observed, viewport: viewport,
            navigated: navigated || hasPendingNavigation, isButtonHeld: false)
        hasPendingNavigation = false
    }
}
