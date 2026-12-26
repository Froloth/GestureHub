internal import ABCore
internal import AppKit
internal import CoreGraphics

/// The panel of the portal. Escape belongs to the page: the panel never closes on it.
class PortalPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_: Any?) {}
}

/// The window of the portal: a status strip with the two buttons, and the canvas below it.
@MainActor
final class PortalWindowController: NSObject, NSWindowDelegate {
    static let stripHeight = 36.0

    private let session: PortalSession
    /// Only a person who asked for the window gets it with the focus.
    private let isFromPerson: Bool
    private let activate: () -> Void
    private let panel: PortalPanel
    private let page: PortalPage
    private var canvas: PortalCanvasView { page.canvas }
    private let statusLabel = NSTextField(labelWithString: "")
    private let compositionLabel = NSTextField(labelWithString: "")
    private let toggleButton = NSButton(title: "", target: nil, action: nil)
    private let returnButton = NSButton(title: "제어권 반환", target: nil, action: nil)
    /// The crop the window was last sized for. The person's own size is kept once they resize the window.
    private var fittedCrop: ViewportRect?
    private var isResizedByPerson = false
    private var isPresented = false
    private var isClosed = false

    init(
        session: PortalSession, isFromPerson: Bool, panel: PortalPanel? = nil,
        activate: @escaping () -> Void = { NSApplication.shared.activate(ignoringOtherApps: true) }
    ) {
        self.session = session
        self.isFromPerson = isFromPerson
        self.activate = activate
        page = PortalPage(options: session.options)
        page.link = session
        let size = PortalGeometry.minWindowSize
        self.panel = panel ?? PortalPanel(
            contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init()
        configurePanel()
        buildContent()
        page.changed = { [weak self] in self?.pageChanged() }
        page.closeRequested = { [weak self] in self?.end(.closed) }
    }

    private func configurePanel() {
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.acceptsMouseMovedEvents = true
        panel.contentMinSize = NSSize(
            width: PortalGeometry.minWindowSize.width, height: PortalGeometry.minWindowSize.height)
        panel.delegate = self
    }

    private func buildContent() {
        statusLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        compositionLabel.textColor = .secondaryLabelColor
        compositionLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        compositionLabel.lineBreakMode = .byTruncatingHead
        for (button, action) in [(toggleButton, #selector(toggleFull)), (returnButton, #selector(returnControl))] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        toggleButton.toolTip = "⌘F"
        let strip = NSStackView(views: [statusLabel, compositionLabel, toggleButton, returnButton])
        strip.orientation = .horizontal
        strip.spacing = 8
        strip.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        let content = NSView()
        for subview in [strip, canvas] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: content.topAnchor),
            strip.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: Self.stripHeight),
            canvas.topAnchor.constraint(equalTo: strip.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        panel.contentView = content
    }

    // MARK: - From the session

    /// How long the window waits for the first frame before it comes up without a picture.
    private static let firstFrameWait: Duration = .milliseconds(800)

    /// Takes in the first status read. The window comes up with the first frame, already at its size.
    func open(_ status: PortalStatus) {
        page.apply(status)
        Task { [weak self] in
            try? await Task.sleep(for: Self.firstFrameWait)
            self?.present()
        }
    }

    /// Brings the window up once, in front of the other apps. The keyboard comes along when a person asked for it.
    func present() {
        guard !isPresented, !isClosed else { return }
        isPresented = true
        if fittedCrop == nil { panel.center() }
        if isFromPerson {
            activate()
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
        panel.makeFirstResponder(canvas)
        page.isPresented = true
    }

    func show(_ frame: PortalFrame) {
        page.show(frame)
        present()
    }

    func apply(_ status: PortalStatus) {
        page.apply(status)
    }

    func close() {
        isClosed = true
        page.dismissDialog()
        panel.orderOut(nil)
    }

    // MARK: - Drawing

    private func pageChanged() {
        let title = page.label.title, host = page.host, composition = page.composition
        panel.title = PortalText.windowTitle(host: host)
        statusLabel.stringValue = host.isEmpty ? title : "\(title) · \(host)"
        toggleButton.title = page.toggleTitle
        compositionLabel.stringValue = composition.isEmpty ? "" : "입력 중: \(composition)"
        if page.hasPicture, let crop = page.crop { fitWindow(to: crop) }
    }

    /// Sizes the window for a crop it was not sized for yet, keeping its top left corner in place.
    private func fitWindow(to crop: ViewportRect) {
        guard crop != fittedCrop, !isResizedByPerson, !page.isButtonHeld else { return }
        let isFirstFit = fittedCrop == nil
        fittedCrop = crop
        let canvasSize = PortalGeometry.windowContentSize(crop: crop, chromeHeight: Self.stripHeight)
        let content = NSRect(x: 0, y: 0, width: canvasSize.width, height: canvasSize.height + Self.stripHeight)
        var target = panel.frameRect(forContentRect: content)
        target.origin = NSPoint(x: panel.frame.minX, y: panel.frame.maxY - target.height)
        panel.setFrame(target, display: true)
        if isFirstFit { panel.center() }
    }

    func windowDidEndLiveResize(_: Notification) {
        isResizedByPerson = true
    }

    // MARK: - Actions

    func windowShouldClose(_: NSWindow) -> Bool {
        end(.closed)
        return false
    }

    @objc private func toggleFull() {
        page.toggleFull()
    }

    @objc private func returnControl() {
        end(.returned)
    }

    /// The window goes away at once; the session settles what it owes the daemon and then ends the app.
    private func end(_ ending: PortalEnding) {
        close()
        session.end(ending)
    }
}
