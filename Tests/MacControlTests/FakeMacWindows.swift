import AppKit
@testable import MacControl

/// What of Example comes and goes.
extension FakeMac {
    private var exampleRoot: FakeNode? { app("com.example.app").flatMap { roots[$0.processIdentifier] } }
    private var windows: [FakeNode] { exampleRoot?.children.filter { $0.role == "AXWindow" } ?? [] }

    func openWindow(_ title: String) {
        let opened = window(title)
        opened.add(node("AXButton", "Create", CGRect(x: 110, y: 60, width: 80, height: 20), actions: ["AXPress"]))
        exampleRoot?.add(opened)
        focus(opened)
    }

    /// The main window goes, and the next one gets the focus.
    func closeWindow() {
        guard let main = windows.first else { return }
        exampleRoot?.remove(main)
        focus(windows.first)
    }

    enum Rest { case nothing, unread, unfocused }

    /// No window has the focus any more: there is none, or the app does not say which it has, or one is still there.
    func leaveWindows(_ rest: Rest) {
        if rest != .unfocused { windows.forEach { exampleRoot?.remove($0) } }
        focus(nil)
        if rest == .unread { exampleRoot?.values[kAXWindowsAttribute] = nil }
    }

    /// The focus goes to something that is no window, and the app reports nothing.
    func focusPopover() { focus(node("AXPopover", "Tip", CGRect(x: 150, y: 60, width: 200, height: 100))) }

    /// A part of the main window that has the focus as if it were a window.
    func openSheet() {
        let sheet = node("AXSheet", "Export", CGRect(x: 150, y: 60, width: 200, height: 100))
        windows.first?.add(sheet)
        focus(sheet)
    }

    /// Another field of the main window gets the keyboard focus, and the app reports no window.
    func moveFocus(to title: String) {
        let field = windows.first?.children.first { $0.name.contains("\"\(title)\"") }
        exampleRoot?.values[kAXFocusedUIElementAttribute] = field?.element
    }

    /// Puts groups between the page with the focus and its window: more than a look goes up, or a silent one.
    func hidePage(isSilent: Bool) {
        focusPage()
        guard let main = windows.first,
              let page = main.children.first(where: { $0.role == "AXWebArea" }) else { return }
        main.remove(page)
        var last = main
        for _ in 0..<(isSilent ? 1 : 70) {
            let group = node("AXGroup")
            last.add(group)
            last = group
        }
        last.add(node("AXGroup"))
        last.children[0].add(page.children[0])
        if isSilent { last.children[0].values[kAXRoleAttribute] = nil }
    }

    func addToMenu(_ title: String) {
        nodes.values.first { $0.role == "AXMenu" }?.add(node("AXMenuItem", title, actions: ["AXPress"]))
    }

    enum Place { case inArea, belowArea, belowWindow, inPopover }

    /// A row with the name Hidden: in the first scroll area, or in the window without one, or in a popover that is
    /// larger than its window.
    func addRow(_ place: Place, actions: [String] = []) {
        let top: CGFloat = switch place {
        case .inArea: 150
        case .belowArea: 250
        case .belowWindow, .inPopover: 600
        }
        let row = node("AXGroup", "Hidden", CGRect(x: 110, y: top, width: 90, height: 20), actions: actions)
        let main = windows.first, area = main?.children.first { $0.role == "AXScrollArea" }
        switch place {
        case .inArea, .belowArea: area?.children.first?.add(row)
        case .belowWindow: main?.add(row)
        case .inPopover:
            let popover = node("AXPopover", nil, CGRect(x: 100, y: 200, width: 200, height: 500))
            popover.add(row)
            area?.children.first?.add(popover)
        }
    }

    /// A field that is out of view in the long area until it has the focus, and what it can do then.
    func addField(isShown: Bool, actions: [String] = []) {
        let field = node("AXTextField", "Hidden", CGRect(x: 110, y: 250, width: 90, height: 20), value: "x",
                         settable: [kAXValueAttribute, kAXFocusedAttribute])
        field.focused = { field in
            if isShown { field.frame.origin.y = 150 }
            field.actions = actions
        }
        windows.first?.children.first { $0.role == "AXScrollArea" }?.children.first?.add(field)
    }

    private func focus(_ window: FakeNode?) {
        exampleRoot?.values[kAXWindowsAttribute] = windows.map(\.element) as CFArray
        exampleRoot?.values[kAXFocusedWindowAttribute] = window?.element
    }
}
