import AppKit

// A disposable target for live tests. Run as KitX or KitY. It writes one JSON line for each input,
// AX action, focus change and value change, and takes commands from a folder that the driver writes.
// --fault double: each counter press counts twice. --fault losekeyup: the log never sees a key up.

let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
}
let appName = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "KitX"
let root = URL(fileURLWithPath: option("--root") ?? NSHomeDirectory() + "/livekit/run")
let fault = option("--fault") ?? ""

final class EventLog {
    static let shared = EventLog()
    private let handle: FileHandle
    private init() {
        let url = root.appendingPathComponent(appName + ".jsonl")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = FileHandle(forWritingAtPath: url.path)!
    }
    func write(_ event: String, _ extra: [String: Any] = [:]) {
        var line: [String: Any] = ["t": Date().timeIntervalSince1970, "event": event]
        line.merge(extra) { $1 }
        guard var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        data.append(0x0a)
        handle.write(data)
    }
}
func log(_ event: String, _ extra: [String: Any] = [:]) { EventLog.shared.write(event, extra) }

final class CountButton: NSButton {
    var delay = 0.0
    override func accessibilityPerformPress() -> Bool {
        log("ax", ["action": "AXPress", "id": "count"])
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return super.accessibilityPerformPress()
    }
}

final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate, NSTextViewDelegate {
    var window: NSWindow!
    var sheet: NSWindow?
    var aux: NSWindow?
    let field = NSTextField(string: "")
    let second = NSTextField(string: "")
    let secure = NSSecureTextField(string: "")
    let area = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 90))
    let count = CountButton(title: "Count", target: nil, action: nil)
    let relabel = NSButton(title: "Target A", target: nil, action: nil)
    let total = NSTextField(labelWithString: "Count 0")
    let delaySwitch = NSButton(checkboxWithTitle: "Delay AXPress", target: nil, action: nil)
    var presses = 0
    var lastResponder = ""
    var status: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        let offset: CGFloat = appName == "KitX" ? 40 : 620
        window = NSWindow(contentRect: NSRect(x: offset, y: 260, width: 480, height: 420),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = appName + " main"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        let view = window.contentView!
        func place(_ control: NSView, _ id: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat = 28) {
            control.setAccessibilityIdentifier(id)
            control.frame = NSRect(x: x, y: y, width: width, height: height)
            view.addSubview(control)
        }
        field.delegate = self
        second.delegate = self
        second.placeholderString = "Second"
        place(field, "field", 20, 370, 440)
        place(second, "second", 20, 332, 440)
        place(secure, "secure", 20, 294, 440)
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 190, width: 440, height: 90))
        scroll.hasVerticalScroller = true
        area.isRichText = false
        area.delegate = self
        area.setAccessibilityIdentifier("area")
        scroll.documentView = area
        view.addSubview(scroll)
        count.target = self
        count.action = #selector(countPressed)
        place(count, "count", 20, 140, 120)
        place(total, "total", 160, 144, 140, 20)
        relabel.target = self
        relabel.action = #selector(relabelPressed)
        place(relabel, "relabel", 320, 140, 140)
        delaySwitch.target = self
        delaySwitch.action = #selector(delayChanged)
        place(delaySwitch, "delay", 20, 100, 200)
        let openSheet = NSButton(title: "Open Sheet", target: self, action: #selector(openSheetPressed))
        place(openSheet, "open-sheet", 320, 100, 140)
        let behind = NSButton(title: "Behind", target: self, action: #selector(plainPressed(_:)))
        place(behind, "behind", 20, 56, 120)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status?.button?.title = appName
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
                                                    .rightMouseDown, .rightMouseUp, .leftMouseDragged]) { event in
            self.record(event)
            return event
        }
        window.initialFirstResponder = field
        window.orderFront(nil)
        window.makeFirstResponder(field)
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in self.tick() }
        log("ready", ["pid": Int(getpid()), "window": window.windowNumber])
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit " + appName, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func record(_ event: NSEvent) {
        // The flags that the app reads from the mouse event itself.
        let point = ["x": Int(event.locationInWindow.x), "y": Int(event.locationInWindow.y)]
        let mouse = point.merging(["flags": Int(event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)]) { $1 }
        switch event.type {
        case .keyDown: log("keyDown", ["code": Int(event.keyCode), "chars": event.characters ?? "", "repeat": event.isARepeat])
        case .keyUp:
            if fault == "losekeyup" { return }
            log("keyUp", ["code": Int(event.keyCode)])
        case .flagsChanged: log("flags", ["code": Int(event.keyCode), "flags": Int(event.modifierFlags.rawValue)])
        case .leftMouseDown: log("mouseDown", mouse.merging(["button": 0]) { $1 })
        case .leftMouseUp: log("mouseUp", mouse.merging(["button": 0]) { $1 })
        case .rightMouseDown: log("mouseDown", mouse.merging(["button": 1]) { $1 })
        case .rightMouseUp: log("mouseUp", mouse.merging(["button": 1]) { $1 })
        case .leftMouseDragged: log("drag", point)
        default: break
        }
    }

    func tick() {
        let responder: String
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, let owner = editor.delegate as? NSView {
            responder = owner.accessibilityIdentifier()
        } else if let view = window.firstResponder as? NSView {
            responder = view.accessibilityIdentifier()
        } else {
            responder = ""
        }
        if responder != lastResponder {
            lastResponder = responder
            log("responder", ["id": responder])
        }
        let folder = root.appendingPathComponent("cmd-" + appName)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            try? FileManager.default.removeItem(at: url)
            run(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func run(_ command: String) {
        switch command {
        case "delay on": delaySwitch.state = .on; delayChanged()
        case "delay off": delaySwitch.state = .off; delayChanged()
        case "sheet": openSheetPressed()
        case "sheet close": closeSheet()
        case "fullscreen": window.toggleFullScreen(nil)
        case "minimize": window.miniaturize(nil)
        case "restore": window.deminiaturize(nil)
        case "close": window.close()
        case "show": window.makeKeyAndOrderFront(nil)
        case "front": NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        case "center": window.center()
        case "aux": openAux()
        case "aux close": aux?.close(); aux = nil
        case "focus field": window.makeFirstResponder(field)
        case "focus area": window.makeFirstResponder(area)
        case "quit": NSApp.terminate(nil)
        default: break
        }
        let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let onScreen = listed.contains { $0[kCGWindowNumber as String] as? Int == window.windowNumber }
        log("command", ["command": command, "visible": window.isVisible, "miniaturized": window.isMiniaturized,
                        "onScreen": onScreen, "fullScreen": window.styleMask.contains(.fullScreen), "frames": frames()])
    }

    /// Screen frames with a top-left origin, as accessibility and pointer events use them.
    func frames() -> [String: [Int]] {
        let height = NSScreen.screens.first?.frame.height ?? 0
        func flip(_ r: NSRect) -> [Int] { [Int(r.minX), Int(height - r.maxY), Int(r.width), Int(r.height)] }
        var found = ["window": flip(window.frame)]
        for owner in [window, sheet, aux].compactMap({ $0 }) {
            for view in owner.contentView?.subviews ?? [] where !view.accessibilityIdentifier().isEmpty {
                found[view.accessibilityIdentifier()] = flip(owner.convertToScreen(view.convert(view.bounds, to: nil)))
            }
        }
        return found
    }

    /// A second window whose element numbers start again, for tutor targets that change meaning.
    func openAux() {
        guard aux == nil else { return }
        let panel = NSWindow(contentRect: NSRect(x: window.frame.maxX + 20, y: 260, width: 300, height: 420),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = appName + " aux"
        panel.isReleasedWhenClosed = false
        for index in 0..<36 {
            let button = NSButton(title: "R\(index)", target: self, action: #selector(plainPressed(_:)))
            button.setAccessibilityIdentifier("R\(index)")
            button.frame = NSRect(x: 10 + (index % 3) * 95, y: 380 - (index / 3) * 32, width: 90, height: 28)
            panel.contentView?.addSubview(button)
        }
        panel.makeKeyAndOrderFront(nil)
        aux = panel
    }

    @objc func countPressed() {
        presses += fault == "double" ? 2 : 1
        total.stringValue = "Count \(presses)"
        log("action", ["id": "count", "count": presses])
    }
    @objc func relabelPressed() {
        log("action", ["id": "relabel", "title": relabel.title])
    }
    @objc func plainPressed(_ sender: NSButton) { log("action", ["id": sender.accessibilityIdentifier()]) }
    @objc func delayChanged() {
        count.delay = delaySwitch.state == .on ? 5 : 0
        log("delay", ["seconds": count.delay])
    }
    @objc func openSheetPressed() {
        guard sheet == nil else { return }
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
                             styleMask: [.titled], backing: .buffered, defer: false)
        let child = NSButton(title: "Child", target: self, action: #selector(plainPressed(_:)))
        child.setAccessibilityIdentifier("child")
        child.frame = NSRect(x: 20, y: 60, width: 120, height: 30)
        let close = NSButton(title: "Close", target: self, action: #selector(closeSheet))
        close.setAccessibilityIdentifier("sheet-close")
        close.frame = NSRect(x: 160, y: 20, width: 120, height: 30)
        panel.contentView?.addSubview(child)
        panel.contentView?.addSubview(close)
        sheet = panel
        window.beginSheet(panel) { _ in self.sheet = nil }
        log("sheet", ["open": true])
    }
    @objc func closeSheet() {
        guard let sheet else { return }
        window.endSheet(sheet)
        log("sheet", ["open": false])
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let control = notification.object as? NSTextField, control !== secure else { return }
        log("value", ["id": control.accessibilityIdentifier(), "value": control.stringValue])
    }
    func textDidChange(_ notification: Notification) {
        guard notification.object as? NSTextView === area else { return }
        log("value", ["id": "area", "value": area.string])
    }
    func applicationDidBecomeActive(_ notification: Notification) { log("active", ["active": true]) }
    func applicationDidResignActive(_ notification: Notification) { log("active", ["active": false]) }
    func windowDidBecomeKey(_ notification: Notification) { log("key", ["key": true]) }
    func windowDidResignKey(_ notification: Notification) { log("key", ["key": false]) }
    func windowWillClose(_ notification: Notification) { log("window", ["closed": true]) }
    func windowDidEnterFullScreen(_ notification: Notification) { log("window", ["fullScreen": true]) }
    func windowDidExitFullScreen(_ notification: Notification) { log("window", ["fullScreen": false]) }
}

let app = NSApplication.shared
let delegate = Fixture()
app.setActivationPolicy(.regular)
app.delegate = delegate
withExtendedLifetime(delegate) { app.run() }
