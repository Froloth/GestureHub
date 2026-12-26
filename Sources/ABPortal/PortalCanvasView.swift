internal import ABCore
internal import AppKit
internal import CoreGraphics
internal import QuartzCore

/// What the canvas draws and maps the pointer through: the frame's tab, its viewport and the crop on show.
struct PortalScene: Equatable, Sendable {
    var tab: TabID
    var viewport: PortalSize
    var crop: ViewportRect
}

/// What the canvas asks of the window that owns it.
@MainActor
protocol PortalCanvasDelegate: AnyObject {
    func canvasDidProduce(_ input: PortalInput)
    /// Cmd-W, Cmd-F or Cmd-V.
    func canvasDidRequest(_ action: PortalKeyAction)
    func canvasDidChangeButtonHeld(_ isHeld: Bool)
    /// The text the input method is composing, empty when it composes nothing.
    func canvasDidChangeComposition(_ text: String)
}

/// Draws the crop of the latest frame and turns the pointer and the keyboard into page input.
final class PortalCanvasView: NSView {
    weak var delegate: (any PortalCanvasDelegate)?
    /// The picture of the page: a layer of its own in this flipped view, so its frame is the content
    /// rectangle counted from the top left.
    private let imageLayer = CALayer()
    private var image: CGImage?
    private var scene: PortalScene?
    /// The scene the left button went down on. The gesture stays on its tab and crop until the release.
    private var gesture: PortalScene?
    private var markedText = ""
    /// Off for a window that only looks: the pointer and the keyboard then do what they do in any view.
    var takesInput = true {
        didSet {
            guard !takesInput else { return }
            setComposition("")
            gesture = nil
            if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        imageLayer.contentsGravity = .resize
        layer?.addSublayer(imageLayer)
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("the portal builds its views in code")
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var acceptsFirstResponder: Bool { takesInput }

    private var size: PortalSize { PortalSize(width: bounds.width, height: bounds.height) }

    // MARK: - Drawing

    /// A layer keeps the color of one appearance, so it is set again each time the appearance changes.
    override func updateLayer() {
        layer?.backgroundColor = NSColor.underPageBackgroundColor.cgColor
    }

    /// Shows `scene.crop` of `image`. The crop is a sub-rectangle of the same pixels, so switching between
    /// the region and the whole page copies nothing and asks the daemon for nothing.
    func show(image: CGImage, scene: PortalScene) {
        self.image = image
        self.scene = scene
        let pixels = PortalGeometry.pixelRect(
            crop: scene.crop, viewport: scene.viewport, pixelWidth: image.width, pixelHeight: image.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = pixels.flatMap(image.cropping(to:)) ?? image
        placeImage()
        CATransaction.commit()
    }

    func clear() {
        image = nil
        scene = nil
        gesture = nil
        imageLayer.contents = nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeImage()
        CATransaction.commit()
    }

    private func placeImage() {
        guard let scene, let fit = PortalGeometry.aspectFit(crop: scene.crop, in: size) else { return }
        if imageLayer.superlayer == nil { layer?.addSublayer(imageLayer) }
        imageLayer.frame = fit.contentRect
    }

    // MARK: - Pointer

    private func viewportPoint(
        of event: NSEvent, in scene: PortalScene, allowOutside: Bool
    ) -> (x: Double, y: Double)? {
        PortalGeometry.viewportPoint(
            forViewPoint: convert(event.locationInWindow, from: nil), inBounds: size, crop: scene.crop,
            viewport: scene.viewport, allowOutside: allowOutside)
    }

    private func send(_ input: PortalInput) {
        delegate?.canvasDidProduce(input)
    }

    override func mouseMoved(with event: NSEvent) {
        guard takesInput, gesture == nil, let scene,
            let point = viewportPoint(of: event, in: scene, allowOutside: false)
        else { return }
        send(.hover(x: point.x, y: point.y))
    }

    override func mouseDown(with event: NSEvent) {
        guard takesInput else {
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        commitComposition()
        guard gesture == nil, let scene, let point = viewportPoint(of: event, in: scene, allowOutside: false)
        else { return }
        gesture = scene
        delegate?.canvasDidChangeButtonHeld(true)
        send(.mouseDown(x: point.x, y: point.y, tab: scene.tab))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture, let point = viewportPoint(of: event, in: gesture, allowOutside: true) else { return }
        send(.dragMove(x: point.x, y: point.y, tab: gesture.tab))
    }

    override func mouseUp(with event: NSEvent) {
        guard let gesture else { return }
        self.gesture = nil
        if let point = viewportPoint(of: event, in: gesture, allowOutside: true) {
            send(.mouseUp(x: point.x, y: point.y, tab: gesture.tab))
        }
        delegate?.canvasDidChangeButtonHeld(false)
    }

    override func scrollWheel(with event: NSEvent) {
        guard takesInput else {
            super.scrollWheel(with: event)
            return
        }
        let deltaY = PortalGeometry.wheelDelta(
            scrollingDeltaY: event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas)
        guard deltaY != 0, gesture == nil, let scene,
            let point = viewportPoint(of: event, in: scene, allowOutside: false)
        else { return }
        send(.scroll(x: point.x, y: point.y, deltaY: deltaY))
    }

    // MARK: - Keyboard

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command), window?.firstResponder === self,
            !Self.belongsToApp(event)
        else { return super.performKeyEquivalent(with: event) }
        handleKey(event)
        return true
    }

    /// Quit, hide, minimize and settings belong to the app when it has a menu for them.
    private static func belongsToApp(_ event: NSEvent) -> Bool {
        guard NSApplication.shared.activationPolicy() == .regular,
            event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
        else { return false }
        return ["q", "h", "m", ","].contains(event.charactersIgnoringModifiers?.lowercased())
    }

    override func keyDown(with event: NSEvent) {
        handleKey(event)
    }

    /// Escape is a key of the page here: nothing in this view closes the window on it.
    private func handleKey(_ event: NSEvent) {
        var modifiers: PortalModifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        let action = PortalKeyMap.action(
            keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, modifiers: modifiers,
            isComposing: hasMarkedText())
        switch action {
        case .close, .toggleFull, .paste: delegate?.canvasDidRequest(action)
        case .key(let key): send(.key(key))
        case .compose: _ = inputContext?.handleEvent(event)
        case .ignore: break
        }
    }

    /// Text the input method was composing goes to the page before the pointer acts somewhere else.
    private func commitComposition() {
        guard hasMarkedText() else { return }
        let text = markedText
        // Cleared first: discarding can come back through `unmarkText`, which would commit it again.
        setComposition("")
        inputContext?.discardMarkedText()
        if let input = PortalKeyMap.input(forCommittedText: text) { send(input) }
    }

    private func setComposition(_ text: String) {
        guard markedText != text else { return }
        markedText = text
        delegate?.canvasDidChangeComposition(text)
    }

    /// An editing command of the input method after it committed a composition, such as Return.
    override func doCommand(by selector: Selector) {
        guard let key = PortalKeyMap.key(forCommand: NSStringFromSelector(selector)) else { return }
        send(.key(key))
    }
}

// MARK: - Input method

/// Hangul and other composed text is composed here, in the window, and reaches the page only once it is
/// committed. The page sees no half-composed text.
extension PortalCanvasView: @MainActor NSTextInputClient {
    private static func plainText(_ string: Any) -> String {
        (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    }

    func insertText(_ string: Any, replacementRange _: NSRange) {
        setComposition("")
        if let input = PortalKeyMap.input(forCommittedText: Self.plainText(string)) {
            delegate?.canvasDidProduce(input)
        }
    }

    func setMarkedText(_ string: Any, selectedRange _: NSRange, replacementRange _: NSRange) {
        setComposition(Self.plainText(string))
    }

    /// The input method gives the composition up as it stands: it is committed.
    func unmarkText() {
        let text = markedText
        setComposition("")
        if let input = PortalKeyMap.input(forCommittedText: text) { delegate?.canvasDidProduce(input) }
    }

    func hasMarkedText() -> Bool { !markedText.isEmpty }

    func selectedRange() -> NSRange { NSRange(location: markedText.utf16.count, length: 0) }

    func markedRange() -> NSRange {
        hasMarkedText()
            ? NSRange(location: 0, length: markedText.utf16.count) : NSRange(location: NSNotFound, length: 0)
    }

    func attributedSubstring(forProposedRange _: NSRange, actualRange _: NSRangePointer?) -> NSAttributedString? {
        nil
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    /// Where the candidate window of the input method goes: below the top left of the canvas.
    func firstRect(forCharacterRange _: NSRange, actualRange _: NSRangePointer?) -> NSRect {
        guard let window else { return .zero }
        let anchor = convert(NSRect(x: 8, y: 0, width: 1, height: 20), to: nil)
        return window.convertToScreen(anchor)
    }

    func characterIndex(for _: NSPoint) -> Int { NSNotFound }
}
