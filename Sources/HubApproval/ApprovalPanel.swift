public import AppKit

/// What a panel asks. An answer is the index of a button.
public struct ApprovalQuestion {
    let title: String
    let text: String
    let icon: NSImage?
    let buttons: [String]
    let refusal: Int

    /// Return and Escape press the button at `refusal`. No key stands for another button.
    public init(title: String, text: String, icon: NSImage? = nil, buttons: [String], refusal: Int) {
        (self.title, self.text, self.icon, self.buttons, self.refusal) = (title, text, icon, buttons, refusal)
    }
}

/// Looks like an alert of the system and is none. Over a full-screen app the window of an `NSAlert` stays away, or a
/// window that AppKit puts above it takes each click. This panel shows on every Space and never activates the app, so
/// the person keeps the app in front and the keyboard.
class ApprovalPanel: NSPanel {
    private static let width = 300.0
    private static let margin = 20.0
    private(set) var buttons: [NSButton] = []
    private(set) var labels: [NSTextField] = []
    private let refusal: Int
    var answer: (Int) -> Void = { _ in }
    /// Since the start of the Mac, in seconds.
    var appeared = -Double.infinity

    init(_ question: ApprovalQuestion) {
        refusal = question.refusal
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 1),
                   styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        identifier = NSUserInterfaceItemIdentifier("GestureHub.MacApproval")
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        canHide = false
        isReleasedWhenClosed = false
        worksWhenModal = true
        // For VoiceOver. The question stands in the panel itself.
        title = question.title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        build(question)
    }

    /// Only a click or the person's own move of the focus makes it key.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1B}" { answer(refusal) } else { super.keyDown(with: event) }
    }

    /// The second click of a double click on the question before is no answer.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.timestamp - appeared < NSEvent.doubleClickInterval { return }
        super.sendEvent(event)
    }

    /// Command-period, and Escape where AppKit takes the key first.
    override func cancelOperation(_: Any?) { answer(refusal) }

    func appear() {
        center()
        stepAside(from: Self.otherPanels(.optionOnScreenOnly, kCGNullWindowID))
        orderFrontRegardless()
        appeared = ProcessInfo.processInfo.systemUptime
    }

    /// RemoteSudo asks about the same request in a larger panel in the middle of the screen, and it can come later.
    func stepOutFromUnder() {
        stepAside(from: Self.otherPanels(.optionOnScreenAboveWindow, CGWindowID(max(0, windowNumber))))
    }

    private func stepAside(from others: [NSRect]) {
        guard let area = (screen ?? NSScreen.main)?.visibleFrame,
              let place = Self.place(
                  for: frame, beside: others, in: area, pointer: NSEvent.mouseLocation, isShown: isVisible)
        else { return }
        setFrameOrigin(place)
    }

    /// The nearest free place next to the panels that lie over `frame`, or nil to stay. No button may move away from
    /// under the pointer or come under it, because the click of the person would give another answer. So the next
    /// question does not appear under a double click on the one before.
    static func place(
        for frame: NSRect, beside others: [NSRect], in area: NSRect, pointer: NSPoint, isShown: Bool
    ) -> NSPoint? {
        // What fills the screen is an overlay that the person looks through.
        let nonOverlay = others.filter { !$0.contains(area) }, over = nonOverlay.filter { $0.intersects(frame) }
        let isPointed = frame.contains(pointer) && !over.contains { $0.contains(pointer) }
        guard isShown ? !over.isEmpty && !isPointed : !over.isEmpty || isPointed else { return nil }
        let taken = nonOverlay + [NSRect(x: pointer.x, y: pointer.y, width: 1, height: 1)]
        var columns = [frame.minX, area.minX, area.maxX - frame.width]
        var rows = [frame.minY, area.minY, area.maxY - frame.height]
        // Without a gap it finds each place that is free.
        for gap: CGFloat in [12, 0] {
            for other in taken {
                columns += [other.maxX + gap, other.minX - gap - frame.width]
                rows += [other.maxY + gap, other.minY - gap - frame.height]
            }
            var nearest: (place: NSPoint, distance: CGFloat)?
            for x in columns {
                for y in rows {
                    let new = NSRect(x: x, y: y, width: frame.width, height: frame.height)
                    let distance = hypot(x - frame.minX, y - frame.minY)
                    guard area.contains(new), !taken.contains(where: new.intersects),
                          distance < nearest?.distance ?? .infinity else { continue }
                    nearest = (new.origin, distance)
                }
            }
            if let nearest { return nearest.place }
        }
        return nil
    }

    /// Where the panels of other programs are. Needs no permission.
    private static func otherPanels(_ option: CGWindowListOption, _ window: CGWindowID) -> [NSRect] {
        let list = CGWindowListCopyWindowInfo(option, window) as? [[CFString: Any]] ?? []
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer] as? Int,
                  (Level.floating.rawValue...Level.modalPanel.rawValue).contains(layer),
                  info[kCGWindowOwnerPID] as? pid_t != getpid(), info[kCGWindowAlpha] as? Double ?? 1 > 0,
                  let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            return NSRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
        }
    }

    var announcement: String { labels.map(\.stringValue).joined(separator: " ") }

    func announce() {
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: announcement, .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    private func build(_ question: ApprovalQuestion) {
        let icon = NSImageView(image: question.icon ?? NSApplication.shared.applicationIconImage)
        icon.setAccessibilityElement(false)
        icon.imageScaling = .scaleProportionallyUpOrDown
        labels = [label(question.title, .systemFont(ofSize: NSFont.systemFontSize, weight: .bold)),
                  label(question.text, .systemFont(ofSize: NSFont.smallSystemFontSize + 1))]
        buttons = question.buttons.enumerated().map { index, title in
            let button = NSButton(title: title, target: self, action: #selector(choose))
            button.tag = index
            button.controlSize = .large
            button.keyEquivalent = index == question.refusal ? "\r" : ""
            return button
        }
        // The refusal stands first, where the alert of the system had it.
        let shown = [buttons[question.refusal]] + buttons.filter { $0.tag != question.refusal }
        let stack = NSStackView(views: [icon] + labels + shown)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(12, after: icon)
        stack.setCustomSpacing(18, after: labels[1])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.margin, bottom: Self.margin, right: Self.margin)
        let inner = Self.width - 2 * Self.margin
        var rules = [stack.widthAnchor.constraint(equalToConstant: Self.width),
                     icon.widthAnchor.constraint(equalToConstant: 56),
                     icon.heightAnchor.constraint(equalToConstant: 56)]
        rules += (labels + buttons).map { $0.widthAnchor.constraint(equalToConstant: inner) }
        NSLayoutConstraint.activate(rules)
        contentView = stack
        setContentSize(stack.fittingSize)
        initialFirstResponder = buttons[question.refusal]
    }

    /// Nothing is cut: the text wraps, and the panel grows with it.
    private func label(_ text: String, _ font: NSFont) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.isSelectable = false
        label.preferredMaxLayoutWidth = Self.width - 2 * Self.margin
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }

    @objc private func choose(_ sender: NSButton) { answer(sender.tag) }
}
