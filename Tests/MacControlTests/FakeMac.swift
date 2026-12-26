import AppKit
@testable import MacControl
import Synchronization

/// An app that does not run. The PID is positive, because a call refuses another one, and no process can have it.
final class FakeApp: NSRunningApplication {
    let name: String
    private let pid: pid_t
    private let bundle: String

    init(_ name: String, bundle: String, pid: pid_t) {
        self.name = name
        self.bundle = bundle
        self.pid = pid
        super.init()
    }

    override var processIdentifier: pid_t { pid }
    override var localizedName: String? { name }
    override var bundleIdentifier: String? { bundle }
    override var bundleURL: URL? { nil }
    override var executableURL: URL? { nil }
    override var launchDate: Date? { nil }
    override var activationPolicy: NSApplication.ActivationPolicy { .regular }
    override var isTerminated: Bool { false }
}

/// One element of a fake app. `AXUIElement` is only a name here: no app answers for it.
final class FakeNode {
    let element: AXUIElement
    let role: String
    var frame: CGRect
    var values: [String: CFTypeRef] = [:]
    var settable: Set<String>
    var actions: [String]
    /// What the element does when it gets the focus.
    var focused: (FakeNode) -> Void = { _ in }
    private(set) var children: [FakeNode] = []
    private(set) weak var parent: FakeNode?

    init(_ id: pid_t, _ role: String, _ title: String? = nil, _ frame: CGRect = .zero, value: Any? = nil,
         settable: Set<String> = [], actions: [String] = []) {
        element = AXUIElementCreateApplication(id)
        self.role = role
        self.frame = frame
        self.settable = settable
        self.actions = actions
        values[kAXRoleAttribute] = role as CFString
        values[kAXTitleAttribute] = title.map { $0 as CFString }
        values[kAXValueAttribute] = value as CFTypeRef?
    }

    var name: String { role + ((values[kAXTitleAttribute] as? String).map { " \"\($0)\"" } ?? "") }

    func add(_ nodes: FakeNode...) {
        for node in nodes { node.parent = self }
        children += nodes
    }

    func remove(_ node: FakeNode) { children.removeAll { $0 === node } }

    func read(_ name: String) -> CFTypeRef? {
        switch name {
        case kAXChildrenAttribute: return children.isEmpty ? nil : children.map(\.element) as CFArray
        case kAXParentAttribute: return parent?.element
        case kAXWindowAttribute: return window?.element
        case kAXPositionAttribute:
            var origin = frame.origin
            return frame == .zero ? nil : AXValueCreate(.cgPoint, &origin)
        case kAXSizeAttribute:
            var size = frame.size
            return frame == .zero ? nil : AXValueCreate(.cgSize, &size)
        default: return values[name]
        }
    }

    private var window: FakeNode? {
        var node = parent
        while let next = node, next.role != "AXWindow" { node = next.parent }
        return node
    }

    /// The deepest element at a point; of two, the later one.
    func hit(_ point: CGPoint) -> FakeNode? {
        guard frame.contains(point) else { return nil }
        return children.reversed().lazy.compactMap { $0.hit(point) }.first ?? self
    }
}

/// The apps, windows and time of a test. `desktop` puts them in the place of this Mac.
final class FakeMac {
    private static let numbers = Mutex<pid_t>(3_000_000)

    /// `DesktopRevision` counts the writes of each PID in the whole process, so no two tests share one.
    private static func number() -> pid_t {
        numbers.withLock { last in
            last += 1
            return last
        }
    }

    private(set) var apps: [FakeApp] = []
    private(set) var roots: [pid_t: FakeNode] = [:]
    private(set) var nodes: [AXUIElement: FakeNode] = [:]
    private var front: pid_t = 0
    private var time = 1000.0
    private let log: (String) -> Void
    /// Without the permission Input Monitoring there is no event tap.
    var hasTap = true
    /// What a field makes of every text that it gets.
    var correction: String?
    /// What a field selects, whatever part of its text is asked for.
    var selection: CFRange?
    /// The permission Screen Recording is missing, and this became of the question for it.
    var screenAnswer: ScreenAnswer?
    /// What becomes of the request to open an app. Nil: it opens.
    var launchAnswer: AppLaunch?
    /// The focus that a foreground call holds, for what the person does meanwhile.
    private(set) weak var held: DesktopFocus?
    private var watch: ((pid_t, Bool) -> Void)?
    private var later: (time: Double, work: () -> Void)?

    init(log: @escaping (String) -> Void) {
        self.log = log
        example()
        open("Editor", bundle: "com.example.editor", windows: [window("Draft")])
        open("Google Chrome", bundle: "com.google.Chrome", windows: [window("Tab")])
        open("Safari", bundle: "com.apple.Safari", windows: [window("Start")])
        open("System Settings", bundle: "com.apple.systempreferences", windows: [window("Wi-Fi")])
        front = apps[1].processIdentifier
    }

    func app(_ bundle: String) -> FakeApp? { apps.first { $0.bundleIdentifier == bundle } }

    /// Puts more into the main window of `Example`: a chain of groups, and buttons side by side.
    func addToWindow(levels: Int = 0, buttons: Int = 0) {
        guard let window = nodes.values.first(where: { $0.name == "AXWindow \"Main\"" }) else { return }
        for index in 0..<buttons { window.add(node("AXButton", "Button \(index)")) }
        var last = window
        for _ in 0..<levels {
            let group = node("AXGroup")
            last.add(group)
            last = group
        }
    }

    /// Puts a command into the menu `Edit` of `Example`. `modifiers` as macOS counts them: 0 is cmd alone.
    @discardableResult
    func addCommand(_ title: String, _ key: String, modifiers: Int = 0, code: Int? = nil,
                    isOff: Bool = false) -> FakeNode? {
        guard let bar = nodes.values.first(where: { $0.role == "AXMenuBar" }) else { return nil }
        let edit = bar.children.first { $0.name.contains("Edit") } ?? node("AXMenuBarItem", "Edit")
        if edit.children.isEmpty {
            edit.add(node("AXMenu"))
            bar.add(edit)
        }
        let item = node("AXMenuItem", title, actions: ["AXPress"])
        item.values[kAXMenuItemCmdCharAttribute] = key as CFString
        item.values[kAXMenuItemCmdModifiersAttribute] = modifiers as CFNumber
        item.values[kAXMenuItemCmdVirtualKeyAttribute] = code as CFNumber?
        item.values[kAXEnabledAttribute] = !isOff as CFBoolean
        edit.children[0].add(item)
        return item
    }

    /// Puts the field with the focus of `Example` into a web page.
    func focusPage(isSettable: Bool = false) {
        guard let window = nodes.values.first(where: { $0.name == "AXWindow \"Main\"" }),
              let root = window.parent else { return }
        let page = node("AXWebArea", "Page"), field = node("AXTextArea", "Editor", value: "text")
        if isSettable { field.settable = [kAXValueAttribute, kAXSelectedTextRangeAttribute] }
        page.add(field)
        window.add(page)
        root.values[kAXFocusedUIElementAttribute] = field.element
    }

    // MARK: What is on the screen

    func node(_ role: String, _ title: String? = nil, _ frame: CGRect = .zero, value: Any? = nil,
              settable: Set<String> = [], actions: [String] = []) -> FakeNode {
        let node = FakeNode(Self.number(), role, title, frame, value: value, settable: settable, actions: actions)
        nodes[node.element] = node
        return node
    }

    func window(_ title: String) -> FakeNode {
        node("AXWindow", title, CGRect(x: 100, y: 50, width: 600, height: 400), actions: ["AXRaise"])
    }

    @discardableResult private func open(_ name: String, bundle: String, windows: [FakeNode]) -> FakeNode {
        let pid = Self.number(), app = FakeApp(name, bundle: bundle, pid: pid)
        let root = FakeNode(pid, "AXApplication", name)
        for window in windows { root.add(window) }
        root.values[kAXWindowsAttribute] = windows.map(\.element) as CFArray
        root.values[kAXFocusedWindowAttribute] = windows.first?.element
        apps.append(app)
        roots[pid] = root
        nodes[root.element] = root
        return root
    }

    /// The numbers in a read of `Example`: 1 Save, 2 Name, 3 the long area with 4 to 7, 8 the short one with 9 and 10,
    /// 11 Big, 12 the long note, 13 Map, 14 the password, 15 Wi-Fi, 16 OK, 17 X.
    private func example() {
        let main = window("Main"), press = ["AXPress"]
        let text: Set<String> = [kAXValueAttribute, kAXFocusedAttribute, kAXSelectedTextRangeAttribute]
        let name = node("AXTextField", "Name", CGRect(x: 110, y: 90, width: 200, height: 20), value: "old name",
                        settable: text)
        let secret = node("AXTextField", "Password", CGRect(x: 110, y: 300, width: 200, height: 20), value: "hidden",
                          settable: text)
        secret.values[kAXSubroleAttribute] = "AXSecureTextField" as CFString
        let good = node("AXButton", "OK", CGRect(x: 110, y: 360, width: 80, height: 20), actions: press)
        good.values[kAXIdentifierAttribute] = "ok" as CFString
        main.add(
            node("AXButton", "Save", CGRect(x: 110, y: 60, width: 80, height: 20), actions: press + ["AXShowMenu"]),
            name,
            area(CGRect(x: 110, y: 120, width: 200, height: 100), content: CGSize(width: 500, height: 1000), at: 0.2),
            area(CGRect(x: 330, y: 120, width: 100, height: 100), content: CGSize(width: 100, height: 90), at: 0),
            node("AXCheckBox", "Big", CGRect(x: 110, y: 240, width: 80, height: 20), value: 0,
                 actions: press + ["Name:Zoom in\nTarget:0x0\nSelector:(null)"]),
            node("AXStaticText", nil, CGRect(x: 110, y: 270, width: 200, height: 20),
                 value: String(repeating: "note ", count: 40)),
            node("AXImage", "Map", CGRect(x: 450, y: 120, width: 100, height: 100)), secret,
            node("AXCheckBox", "Wi-Fi", CGRect(x: 110, y: 330, width: 80, height: 20), value: 0, actions: press), good,
            node("AXTextField", "X", CGRect(x: 110, y: 390, width: 80, height: 20), value: "80", settable: text)
        )
        let details = node("AXWindow", "Details", CGRect(x: 150, y: 80, width: 300, height: 200), actions: ["AXRaise"])
        details.add(node("AXButton", "Done", CGRect(x: 160, y: 90, width: 80, height: 20), actions: press))
        let root = open("Example", bundle: "com.example.app", windows: [main, details])
        root.values[kAXFocusedUIElementAttribute] = name.element
        let bar = node("AXMenuBar"), file = node("AXMenuBarItem", "File", actions: press), menu = node("AXMenu")
        menu.add(node("AXMenuItem", "New", actions: press), node("AXMenuItem", "Export…", actions: press))
        file.add(menu)
        bar.add(file)
        root.values[kAXMenuBarAttribute] = bar.element
    }

    private func area(_ frame: CGRect, content: CGSize, at value: Double) -> FakeNode {
        let area = node("AXScrollArea", nil, frame)
        let list = node("AXList", nil, CGRect(origin: frame.origin, size: content))
        let down = node("AXScrollBar", nil, CGRect(x: frame.maxX - 10, y: frame.minY, width: 10, height: 100),
                        value: value, settable: [kAXValueAttribute])
        area.values[kAXVerticalScrollBarAttribute] = down.element
        area.add(list, down)
        if value > 0 {
            list.add(node("AXStaticText", nil, CGRect(x: frame.minX, y: frame.minY, width: 90, height: 20),
                          value: "First row"))
            let across = node("AXScrollBar", nil, CGRect(x: frame.minX, y: frame.maxY - 10, width: 100, height: 10),
                              value: value, settable: [kAXValueAttribute])
            area.values[kAXHorizontalScrollBarAttribute] = across.element
            area.add(across)
        }
        return area
    }

    // MARK: In the place of the Mac

    var desktop: MacDesktop {
        var fake = MacDesktop()
        fake.copy = { [self] in nodes[$0]?.read($1 as String) }
        fake.set = { [self] in set($0, $1, $2) }
        fake.perform = { [self] in perform($0, $1) }
        fake.isSettable = { [self] in nodes[$0]?.settable.contains($1) == true }
        fake.actions = { [self] in nodes[$0]?.actions ?? [] }
        fake.hit = { [self] root, point in
            let window = (nodes[root]?.role == "AXApplication" ? nodes[root] : roots[front])?
                .values[kAXFocusedWindowAttribute]
            return element(window).flatMap { nodes[$0]?.hit(point)?.element }
        }
        fake.running = { [self] in apps }
        fake.app = { [self] pid in apps.first { $0.processIdentifier == pid } }
        fake.installed = { $0 == "notes" ? URL(fileURLWithPath: "/Fake/Notes.app") : nil }
        fake.launch = { [self] _, isFront in
            log("opens Notes" + (isFront ? " in front" : ""))
            if let launchAnswer { return launchAnswer }
            let root = open("Notes", bundle: "com.example.notes", windows: [window("All Notes")])
            return apps.last { roots[$0.processIdentifier] === root }.map(AppLaunch.opened) ?? .failed
        }
        fake.front = { [self] in front }
        fake.activate = { [self] in show($0) }
        fake.watchFront = { [self] report in
            watch = report
            return { [self] in watch = nil }
        }
        fake.showToPerson = { [self] app, window in
            log("raises \(window.flatMap { nodes[$0]?.name } ?? "no window")")
            show(app)
        }
        fake.showsWalkthrough = false
        fake.pointer = { CGPoint(x: 5, y: 5) }
        fake.warp = { [self] in log("moves the pointer back to \($0.x),\($0.y)") }
        fake.watch = { [self] focus in
            held = focus
            return hasTap
        }
        fake.picture = { [self] session, window, boxes in
            guard screenAnswer == nil else { return nil }
            session.rememberScale(0.5, for: window)
            let guides = boxes.map { " with \($0.count) boxes" } ?? ""
            log("takes a picture of \(nodes[window]?.name ?? "?")" + guides)
            return ("AAAA", true)
        }
        fake.askForScreen = { [self] _ in screenAnswer ?? .allowed }
        fake.overlay = { [self] folder, _, record in log("draws \(folder) \(OldMacCall.json(record))") }
        fake.modes = ["input": "auto", "show": "glow"]
        fake.now = { [self] in time }
        fake.rest = { [self] pause in
            time += Double(pause) / 1_000_000
            guard let next = later, next.time <= time else { return }
            later = nil
            next.work()
        }
        fake.date = { [self] in Date(timeIntervalSince1970: time) }
        fake.waitForPerson = { [self] _, date in
            log("waits \(date.timeIntervalSince1970 - time) s for the person")
            time = date.timeIntervalSince1970
        }
        return fake
    }

    /// An app comes to the front while a call runs: by the person, or by itself. `signAfter`: the click of the person
    /// is known only so many seconds later.
    func comes(_ bundle: String, byPerson: Bool, signAfter late: Double? = nil) {
        guard let app = app(bundle) else { return }
        show(app)
        watch?(app.processIdentifier, byPerson)
        if let late { after(late) { [self] in watch?(app.processIdentifier, true) } }
    }

    /// Does this once so many seconds have passed for the call.
    func after(_ seconds: Double, _ work: @escaping () -> Void) { later = (time + seconds, work) }

    private func show(_ app: NSRunningApplication) {
        guard front != app.processIdentifier else { return }
        front = app.processIdentifier
        log("brings \(app.localizedName ?? "?") to the front")
    }

    private func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError {
        // Each new session asks for the full tree this way.
        guard name != "AXManualAccessibility" else { return .success }
        guard let node = nodes[element] else { return .invalidUIElement }
        if name == kAXFrontmostAttribute, let app = apps.first(where: { roots[$0.processIdentifier] === node }) {
            show(app)
            return .success
        }
        log("sets \(name) of \(node.name) to \(Self.text(value))")
        guard node.settable.contains(name) else { return .attributeUnsupported }
        node.values[name] = name == kAXValueAttribute ? correction.map { $0 as CFString } ?? value : value
        if name == kAXSelectedTextRangeAttribute, var selection {
            node.values[name] = AXValueCreate(.cfRange, &selection)
        }
        if name == kAXFocusedAttribute { node.focused(node) }
        return .success
    }

    private func perform(_ element: AXUIElement, _ action: String) -> AXError {
        guard let node = nodes[element] else { return .invalidUIElement }
        log("performs \(actionLabel(action)) on \(node.name)")
        guard node.actions.contains(action) else { return .actionUnsupported }
        if node.role == "AXCheckBox", action == "AXPress" {
            node.values[kAXValueAttribute] = ((node.values[kAXValueAttribute] as? Int) == 1 ? 0 : 1) as CFNumber
        }
        return .success
    }

    private static func text(_ value: CFTypeRef) -> String {
        if CFGetTypeID(value) == AXValueGetTypeID() {
            var range = CFRange()
            AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cfRange, &range)
            return "\(range.length) characters from \(range.location)"
        }
        return OldMacCall.json(value)
    }
}
