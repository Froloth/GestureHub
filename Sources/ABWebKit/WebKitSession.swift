internal import ABCore
internal import AppKit
internal import Foundation
internal import WebKit

/// One WebKit browser session: a window, its tabs (one WKWebView each, sharing one website data store), and who
/// controls it. Only the selected tab is in the window, so other tabs report `visibilityState` "hidden".
@MainActor
final class WebKitSession: NSObject {
    struct Tab {
        let id: String
        let view: WKWebView
        let opener: String?
        let navigation: TabNavigation

        @MainActor func close() {
            navigation.close()
            view.uiDelegate = nil
            view.stopLoading()
        }
    }

    let name: String
    /// Another one for each open, also under the same name.
    let lifetime = UUID()
    let presentation: Presentation
    let profile: ProfileChoice
    let configuration: WKWebViewConfiguration
    let window: NSWindow
    var tabs: [Tab] = []
    var selected: String?
    private weak var dialogSheet: NSWindow?
    var dialogs = WebKitDialogLog()
    var control = BackendControl()
    var lastUsed = ContinuousClock.now
    /// Isolated worlds made in this session by execution context id, with the generation each was made in. Held
    /// strongly: WebKit drops a content world, and its globals, once nothing references it.
    var worlds: [Int: (generation: Int, world: WKContentWorld)] = [:]
    var nextWorld = 1
    var nextTab = 1
    /// The views where a button and a key are down. The release goes to the same view.
    weak var buttonDown: WKWebView?
    weak var keyDown: WKWebView?

    init(name: String, presentation: Presentation, profile: ProfileChoice, store: WKWebsiteDataStore) {
        (self.name, self.presentation, self.profile) = (name, presentation, profile)
        configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        window = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 1280, height: 800),
            styleMask: [.titled, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.title = "\(name) — WebKit"
        window.identifier = NSUserInterfaceItemIdentifier("GestureHub.WebKit." + name)
        // The selected tab's view sits in a container that fills the window and follows its size.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        container.autoresizesSubviews = true
        window.contentView = container
    }

    var selectedTab: Tab? { tabs.first { $0.id == selected } }
    var selectedView: WKWebView? { selectedTab?.view }

    func view() throws(ABError) -> WKWebView { try tab().view }

    func tab() throws(ABError) -> Tab {
        guard let tab = selectedTab else {
            throw ABError(.targetNotFound, "session \(name) has no tab", hint: "open a tab with the open action")
        }
        return tab
    }

    /// The tab for an `open`: the first tab while it has never loaded a page, else a new one.
    func tabForOpen() -> Tab {
        if tabs.count == 1, let first = tabs.first, first.view.url == nil, !first.view.isLoading {
            select(first.id)
            return first
        }
        return addTab()
    }

    @discardableResult
    func addTab(configuration supplied: WKWebViewConfiguration? = nil, opener: String? = nil) -> Tab {
        let view = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: supplied ?? configuration)
        let id = "w\(nextTab)"
        let navigation = TabNavigation { [weak self] in self?.contentEnded(in: id) }
        let tab = Tab(id: id, view: view, opener: opener, navigation: navigation)
        nextTab += 1
        view.navigationDelegate = tab.navigation
        view.uiDelegate = self
        tabs.append(tab)
        if opener == nil || control.isHuman { select(tab.id) }
        return tab
    }

    func closeTab(at index: Int) {
        let tab = tabs[index]
        if selected == tab.id { detachSelected() }
        tabs.remove(at: index).close()
        if selected == nil, let next = tabs.first(where: { $0.id == tab.opener }) ?? tabs.last {
            select(next.id)
        }
    }

    func select(_ id: String) {
        guard let tab = tabs.first(where: { $0.id == id }), let container = window.contentView else { return }
        if selected != id { dismissDialog() }
        selected = id
        for other in container.subviews where other !== tab.view { other.removeFromSuperview() }
        if tab.view.superview !== container {
            tab.view.frame = container.bounds
            tab.view.autoresizingMask = [.width, .height]
            container.addSubview(tab.view)
        }
        window.makeFirstResponder(tab.view)
    }

    /// The page process of one tab ended. Only the selected tab carries the numbers and the control of this session.
    func contentEnded(in id: String) {
        guard id == selected else { return }
        dismissDialog()
        control.reset()
        if presentation == .offscreen { window.orderOut(nil) }
    }

    /// Takes the selected tab's view out of the window, as when its tab closes.
    func detachSelected() {
        dismissDialog()
        selectedView?.removeFromSuperview()
        selected = nil
    }
}

extension WebKitSession: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for _: WKNavigationAction, windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        guard let opener = tabs.first(where: { $0.view === webView }) else { return nil }
        // WebKit supplies the related view configuration and performs the load, including any POST body.
        return addTab(configuration: configuration, opener: opener.id).view
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let index = tabs.firstIndex(where: { $0.view === webView }) { closeTab(at: index) }
    }

    func dismissDialog() {
        if let dialogSheet, dialogSheet.sheetParent === window { window.endSheet(dialogSheet, returnCode: .cancel) }
    }

    private func dialog(_ view: WKWebView, _ frame: WKFrameInfo, _ message: String) -> NSAlert? {
        guard control.isHuman, window.isVisible, selectedView === view, window.attachedSheet == nil else { return nil }
        let alert = NSAlert()
        dialogSheet = alert.window
        alert.messageText = frame.securityOrigin.host
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        return alert
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        guard let alert = dialog(webView, frame, message) else {
            if !control.isHuman { dialogs.record("alert", message, "OK") }
            completionHandler()
            return
        }
        alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        guard let alert = dialog(webView, frame, message) else {
            if !control.isHuman { dialogs.record("confirm", message, "false") }
            completionHandler(false)
            return
        }
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void
    ) {
        guard let alert = dialog(webView, frame, prompt) else {
            if !control.isHuman { dialogs.record("prompt", prompt, "null") }
            completionHandler(nil)
            return
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }
}
