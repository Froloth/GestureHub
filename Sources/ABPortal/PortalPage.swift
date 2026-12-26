internal import ABCore
package import AppKit

/// The live page of one session inside a window: the canvas, the part on show, pasted text and the page's dialogs.
///
/// The window around it draws the strip and decides what an end means. The link behind the page can change, so one
/// window goes from looking to controlling and back without losing its picture.
@MainActor
package final class PortalPage: NSObject {
    /// Nil while no session runs. The picture stays.
    package var link: (any PortalLink)?
    /// Off while the person only looks: pointer and keyboard then belong to the window.
    package var takesInput = true {
        didSet {
            canvas.takesInput = takesInput
            if !takesInput { dismissDialog() }
        }
    }
    /// The strip, or the part on show, is another one now.
    package var changed: () -> Void = {}
    package var closeRequested: () -> Void = {}

    package private(set) var label = PortalGateLabel.page
    package private(set) var host = ""
    /// The text that the input method composes now.
    package private(set) var composition = ""
    package var showsFull: Bool { view.showsFull }
    /// There is a part to show: the region of a gate, or the crop that was asked for.
    package var hasRegion: Bool { view.region != nil || view.explicitCrop != nil }
    package var hasPicture: Bool { frame != nil }
    package var canvasView: NSView { canvas }

    let canvas = PortalCanvasView(frame: .zero)
    private var view: PortalViewState
    private var frame: PortalFrame?
    private var alert: NSAlert?
    /// What the last status read said of the page's dialog: nil while nothing is known, `.some(nil)` for none.
    private var knownDialog: PendingDialog??
    /// The window came up. Dialogs wait for it.
    package var isPresented = false {
        didSet { reconcileDialog() }
    }

    package init(options: PortalOptions? = nil) {
        view = PortalViewState(explicitCrop: options?.explicitCrop, showsFull: options?.explicitFull ?? true)
        super.init()
        canvas.delegate = self
    }

    var toggleTitle: String { view.toggleTitle }
    var crop: ViewportRect? { view.crop }
    var isButtonHeld: Bool { view.isButtonHeld }

    // MARK: - From the session

    /// Another session, or other options for the same one: what was known of the page before counts no more.
    package func begin(_ options: PortalOptions, keepsPicture: Bool) {
        dismissDialog()
        knownDialog = nil
        view = PortalViewState(explicitCrop: options.explicitCrop, showsFull: options.explicitFull)
        if keepsPicture, let frame {
            view.setViewport(frame.viewport)
        } else {
            frame = nil
            canvas.clear()
            label = .page
            host = ""
        }
        redraw()
        changed()
    }

    package func show(_ newest: PortalFrame) {
        frame = newest
        view.setViewport(newest.viewport)
        redraw()
        changed()
    }

    package func apply(_ status: PortalStatus) {
        label = status.label
        host = status.host
        view.observe(region: status.region, navigated: status.navigated)
        redraw()
        changed()
        if status.isDialogKnown {
            knownDialog = .some(status.dialog)
            reconcileDialog()
        }
    }

    package func dismissDialog() {
        guard let alert else { return }
        self.alert = nil
        canvas.window?.endSheet(alert.window)
    }

    // MARK: - Actions

    package func toggleFull() {
        view.toggleFull()
        redraw()
        changed()
        focus()
    }

    package func focus() {
        guard takesInput else { return }
        canvas.window?.makeFirstResponder(canvas)
    }

    private func redraw() {
        guard let frame, let part = view.crop else { return }
        canvas.show(image: frame.image, scene: PortalScene(tab: frame.tab, viewport: frame.viewport, crop: part))
    }

    /// Cmd-V: the text of the pasteboard goes to the page as text. It is never logged.
    private func paste() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        link?.send(.insertText(Redacted(text)))
    }
}

// MARK: - Canvas

extension PortalPage: PortalCanvasDelegate {
    func canvasDidProduce(_ input: PortalInput) {
        link?.send(input)
    }

    func canvasDidRequest(_ action: PortalKeyAction) {
        switch action {
        case .close: closeRequested()
        case .toggleFull: toggleFull()
        case .paste: paste()
        case .key, .compose, .ignore: break
        }
    }

    func canvasDidChangeButtonHeld(_ isHeld: Bool) {
        view.setButtonHeld(isHeld)
    }

    func canvasDidChangeComposition(_ text: String) {
        composition = text
        changed()
    }
}

// MARK: - JavaScript dialogs

extension PortalPage {
    /// Shows the open dialog of the page as a sheet, one sheet for one dialog, and takes the sheet away
    /// when the dialog was answered somewhere else.
    private func reconcileDialog() {
        guard isPresented, takesInput, let parent = canvas.window, let known = knownDialog else { return }
        guard let dialog = known else {
            dismissDialog()
            return
        }
        guard alert == nil else { return }
        let sheet = NSAlert()
        sheet.messageText = host.isEmpty ? PortalText.appName : host
        sheet.informativeText = dialog.message
        sheet.addButton(withTitle: "확인")
        // An alert has one answer; every other dialog can be turned down.
        if dialog.kind != .alert { sheet.addButton(withTitle: "취소") }
        var field: NSTextField?
        if dialog.kind == .prompt {
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            input.stringValue = dialog.defaultPrompt ?? ""
            sheet.accessoryView = input
            sheet.window.initialFirstResponder = input
            field = input
        }
        alert = sheet
        sheet.beginSheetModal(for: parent) { [weak self] response in
            self?.answer(response, of: sheet, text: field?.stringValue)
        }
    }

    private func answer(_ response: NSApplication.ModalResponse, of sheet: NSAlert, text: String?) {
        // Taken away because the dialog is gone: there is nothing left to answer.
        guard alert === sheet else { return }
        alert = nil
        // Until the next read after the answer, nothing is known of the page's dialog.
        knownDialog = nil
        switch response {
        case .alertFirstButtonReturn: link?.send(.dialogAccept(text.map { Redacted($0) }))
        case .alertSecondButtonReturn: link?.send(.dialogDismiss)
        default: break
        }
        focus()
    }
}
