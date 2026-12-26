#if canImport(HubCore)
import HubCore
#endif
#if canImport(HubInput)
import HubInput
#endif
// Mac apps through Accessibility: numbered tree, actions, and background-capable input events.
import AppKit
import ApplicationServices

let maxElements = MacLimits.treeElements, maxDepth = MacLimits.treeDepth
let containerRoles: Set<String> = ["AXGroup", "AXUnknown", "AXSplitGroup", "AXLayoutArea", "AXLayoutItem"]
let quietActions: Set<String> = ["AXShowMenu", "AXScrollToVisible"]

func rawAXAttribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    MacDesktop.current.copy(el, name as CFString)
}
private func secureField(role: String?, subrole: String?) -> Bool { isSecureTextRole(role: role, subrole: subrole) }
private func secureField(_ element: AXUIElement, readAX: (AXUIElement, String) -> CFTypeRef? = rawAXAttribute) -> Bool {
    secureField(role: readAX(element, kAXRoleAttribute) as? String,
                subrole: readAX(element, kAXSubroleAttribute) as? String)
}
func axCredentialProbe(_ readAX: @escaping (AXUIElement, String) -> CFTypeRef? = rawAXAttribute) -> CredentialProbe<AXUIElement> {
    CredentialProbe(role: { readAX($0, kAXRoleAttribute) as? String }, subrole: { readAX($0, kAXSubroleAttribute) as? String },
                    identifier: { readAX($0, kAXIdentifierAttribute) as? String },
                    children: { readAX($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }, parent: { element(readAX($0, kAXParentAttribute)) })
}
private func checkNotCredential(_ node: AXUIElement?, readAX: (AXUIElement, String) -> CFTypeRef?) throws {
    try withoutActuallyEscaping(readAX) { try axCheck(credentialSheet(containing: node, axCredentialProbe($0)) == nil, credentialSheetRefusal, reason: .authentication) }
}
/// Secure focus refuses on every call. With `full`, the focused element must also sit outside a credential sheet (or a modal
/// one on the focused window) and, for background input, inside the window the caller observed.
@discardableResult private func checkFocusedTextInput(_ session: Session, call: MacCall, readAX: (AXUIElement, String) -> CFTypeRef?, full: Bool = false) throws -> AXUIElement? {
    let appElement = AXUIElementCreateApplication(session.app.processIdentifier)
    var found: AXUIElement?
    for root in [session.root, appElement] {
        if let focused = element(readAX(root, kAXFocusedUIElementAttribute)) {
            if secureField(focused, readAX: readAX) { throw ToolError("mac-cu cannot send keyboard input to a focused secure text field.", reason: .authentication) }
            found = found ?? focused
        }
    }
    guard full else { return found }
    try checkNotCredential(found, readAX: readAX)
    try withoutActuallyEscaping(readAX) { ra in
        let probe = axCredentialProbe(ra)
        if let w = element(ra(session.root, kAXFocusedWindowAttribute)) {
            try axCheck(!([w] + probe.children(w)).contains { isCredentialSheet($0, probe) }, credentialSheetRefusal, reason: .authentication)
        }
    }
    guard call.focus == nil, let observed = session.stateWindow else { return found }
    let inWindow = found.map { belongsToWindow($0, observed) } ?? (frontWindow(of: session) == observed)
    if !inWindow { throw ToolError("Keyboard focus left the window read by get_app_state. Read it again before typing.", reason: .staleTarget) }
    return found
}
func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    if name == kAXValueAttribute, secureField(el) { return nil }
    return rawAXAttribute(el, name)
}
private func axText(_ value: CFTypeRef?) -> String? {
    guard let raw = value else { return nil }
    let scalar = CFGetTypeID(raw) == CFNumberGetTypeID() || CFGetTypeID(raw) == CFBooleanGetTypeID()
    guard let text = raw as? String ?? (scalar ? "\(raw)" : nil) else { return nil }
    let clean = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    return clean.isEmpty ? nil : (clean.count > MacLimits.treeText ? String(clean.prefix(MacLimits.treeText)) + "…" : clean)
}
func string(_ el: AXUIElement, _ name: String) -> String? { axText(attribute(el, name)) }
func flag(_ el: AXUIElement, _ name: String) -> Bool? { (attribute(el, name) as? NSNumber)?.boolValue }
func children(_ el: AXUIElement) -> [AXUIElement] { attribute(el, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
/// How long an app may take for one answer.
let axAnswerSeconds: Float = 3
func axRole(_ n: AXUIElement) -> String? { string(n, kAXRoleAttribute) }
func element(_ raw: CFTypeRef?) -> AXUIElement? { raw.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil } }
@discardableResult func axSet(_ n: AXUIElement, _ name: String, _ v: CFTypeRef) -> AXError { MacDesktop.current.set(n, name, v) }
@discardableResult func axPerform(_ n: AXUIElement, _ a: String) -> AXError { MacDesktop.current.perform(n, a) }
func axCheck(_ ok: Bool, _ msg: @autoclosure () -> String, reason: RecoveryReason = .unknown, target: ToolError.Target = .unknown) throws {
    if !ok { throw ToolError(msg(), reason: reason, target: target) }
}
func check(_ err: AXError, _ what: String) throws { try axCheck(err == .success, "\(what) failed (AXError \(err.rawValue)).") }
func axNeed<T>(_ v: T?, _ msg: @autoclosure () -> String, target: ToolError.Target = .unknown) throws -> T {
    guard let v else { throw ToolError(msg(), target: target) }
    return v
}

func ancestor(_ node: AXUIElement?, limit: Int,
              parent: (AXUIElement) -> AXUIElement? = { element(attribute($0, kAXParentAttribute)) },
              matching pred: (AXUIElement) -> Bool) -> AXUIElement? {
    var cur = node
    for _ in 0..<limit { guard let c = cur else { return nil }; if pred(c) { return c }; cur = parent(c) }
    return nil
}
func actionNames(_ el: AXUIElement) -> [String] { MacDesktop.current.actions(el) }
func actionLabel(_ a: String) -> String { a.hasPrefix("AX") ? String(a.dropFirst(2)) : a.hasPrefix("Name:") ? String(a.dropFirst(5).prefix { $0 != "\n" }) : a }
func isSettable(_ el: AXUIElement, _ name: String) -> Bool { MacDesktop.current.isSettable(el, name) }
func frame(_ el: AXUIElement) -> CGRect? { frame(el, readAX: rawAXAttribute) }
private func frame(_ el: AXUIElement, readAX: (AXUIElement, String) -> CFTypeRef?) -> CGRect? {
    var o = CGPoint.zero, sz = CGSize.zero
    guard let p = readAX(el, kAXPositionAttribute), let s = readAX(el, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
          AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
    return usableAXFrame(o, sz)
}
func snapshotElement(_ node: AXUIElement, readAX: (AXUIElement, String) -> CFTypeRef? = rawAXAttribute) -> ElementSnapshot {
    let role = readAX(node, kAXRoleAttribute) as? String, subrole = readAX(node, kAXSubroleAttribute) as? String
    return snapshotElement(node, role: role, secure: secureField(role: role, subrole: subrole), readAX: readAX)
}

private func snapshotElement(_ node: AXUIElement, role: String?, secure: Bool,
                             readAX: (AXUIElement, String) -> CFTypeRef?) -> ElementSnapshot {
    ElementSnapshot(role: role ?? "AXUnknown",
                    title: secure ? nil : readAX(node, kAXTitleAttribute) as? String,
                    description: secure ? nil : readAX(node, kAXDescriptionAttribute) as? String,
                    identifier: secure ? nil : readAX(node, kAXIdentifierAttribute) as? String,
                    frame: frame(node, readAX: readAX),
                    enabled: (readAX(node, kAXEnabledAttribute) as? NSNumber)?.boolValue ?? true)
}

func focus(_ el: AXUIElement, call: MacCall) throws {
    if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(axRole(el) ?? ""), isSettable(el, kAXFocusedAttribute) {
        _ = try call.performOnTarget { axSet(el, kAXFocusedAttribute, kCFBooleanTrue) }
    }
}
private func quotedTitles(_ items: [AXUIElement], before: (AXUIElement) throws -> Void) rethrows -> String {
    try items.compactMap { item in
        try before(item)
        return string(item, kAXTitleAttribute).map { "\"\($0)\"" }
    }.joined(separator: ", ")
}
private func windowHeader(_ w: AXUIElement, _ s: Session) -> String { "Window: \"\(string(w, kAXTitleAttribute) ?? "")\", App: \(s.name)." }
private func stripApp(_ s: String) -> String { s.hasSuffix(".app") ? String(s.dropLast(4)) : s }
func usableAXFrame(_ origin: CGPoint, _ size: CGSize) -> CGRect? {
    // Derived coordinates (window-relative frames and rounded guide edges) must fit an Int too.
    let limit = CGFloat(Int.max) / 8
    guard [origin.x, origin.y, size.width, size.height].allSatisfy({ abs($0) < limit }) else { return nil }
    return CGRect(origin: origin, size: size)
}

func whole(_ value: Double) -> String {
    Int(exactly: value.rounded(.towardZero)).map(String.init) ?? String(value)
}

func wheelDistance(_ size: CGFloat, pages: Double, forward: Bool) throws -> Int32 {
    let distance = (size * 0.9 * pages).rounded()
    return try axNeed(Int32(exactly: forward ? -distance : distance), "pages is too large for wheel events on this element.")
}

private func ptStr(_ pt: CGPoint) -> String { "(\(whole(pt.x)), \(whole(pt.y)))" }

// MARK: - Apps

typealias RenderedLine = (id: Int, parentID: Int?, line: String)
/// Fills numbers that left the tree, so `elements[number]` stays aligned with element numbers.
private let missingElement = AXUIElementCreateApplication(-1)

final class Session {
    let app: NSRunningApplication, pid: pid_t, root: AXUIElement
    var stateRevision = UUID(), stateWindow: AXUIElement?, stateBounds: CGRect?, opened: Date?
    private var pictures: [AXUIElement: CGFloat] = [:]
    private var pictureOrder: [AXUIElement] = []

    func rememberScale(_ scale: CGFloat, for window: AXUIElement) {
        pictures[window] = scale
        pictureOrder.removeAll { $0 == window }
        pictureOrder.append(window)
        if pictureOrder.count > 16 { pictures.removeValue(forKey: pictureOrder.removeFirst()) }
    }
    func scale(for window: AXUIElement?) -> CGFloat { window.flatMap { pictures[$0] } ?? 1 }
    var screenshotScale: CGFloat { scale(for: stateWindow) }
    /// Element numbers stay the same across reads of one window; a different window numbers from 0 again.
    var elementByID: [Int: AXUIElement] = [:], nextElementID = 0, numberedWindow: AXUIElement?
    var elementSnapshots: [Int: ElementSnapshot] = [:]
    /// The canonical tree last shown to each MCP client; act sends changes against that client's baseline.
    var lastRenderedByClient: [UUID: (window: AXUIElement?, lines: [RenderedLine])] = [:]
    var elements: [AXUIElement] {
        get { (0..<((elementByID.keys.max() ?? -1) + 1)).map { elementByID[$0] ?? missingElement } }
        set {
            elementByID = [:]; for (i, e) in newValue.enumerated() where !CFEqual(e, missingElement) { elementByID[i] = e }
            elementSnapshots = elementByID.mapValues { snapshotElement($0) }
            nextElementID = max(nextElementID, newValue.count)
        }
    }
    /// Screenshots with verified geometry, per MCP client (newest last, at most 16). `issuedCaptureID` is the latest read's.
    struct Capture {
        let id: String, window: AXUIElement, revision: UUID, bounds: CGRect, scale: CGFloat
        let writes: DesktopRevision

        func validate(for owner: UUID, geometryMatches: @autoclosure () -> Bool) throws {
            guard writes.isCurrent(for: owner), geometryMatches() else {
                throw ToolError("capture_id is stale: the window or its latest read changed since that screenshot. Take a new one.", reason: .staleTarget)
            }
        }
    }
    var captures: [UUID: [Capture]] = [:], issuedCaptureID: String?
    func recordCapture(client: UUID, window: AXUIElement, bounds: CGRect) -> String {
        let id = UUID().uuidString, list = (captures[client] ?? []) + [Capture(id: id, window: window, revision: stateRevision, bounds: bounds, scale: screenshotScale, writes: DesktopRevision(pid))]
        captures[client] = Array(list.suffix(16)); return id
    }
    var name: String { app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)" }
    init(app: NSRunningApplication, pid: pid_t? = nil) {
        self.app = app; self.pid = pid ?? resolvedPid(app)
        root = AXUIElementCreateApplication(self.pid)
        AXUIElementSetMessagingTimeout(root, axAnswerSeconds); axSet(root, "AXManualAccessibility", kCFBooleanTrue)
    }
}


func resolvedPid(_ app: NSRunningApplication) -> pid_t {
    guard app.processIdentifier <= 0, let path = app.executableURL?.resolvingSymlinksInPath().path else { return app.processIdentifier }
    var pids = [pid_t](repeating: 0, count: 16384), buf = [CChar](repeating: 0, count: 4096)
    let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
    for pid in pids.prefix(max(count, 0)) where pid > 0 {
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0, String(cString: buf) == path { return pid }
    }
    return app.processIdentifier
}
func identity(_ app: NSRunningApplication) -> AppIdentity {
    AppIdentity(localizedName: app.localizedName, bundleIdentifier: app.bundleIdentifier,
                bundleName: app.bundleURL?.deletingPathExtension().lastPathComponent,
                executableName: app.executableURL?.lastPathComponent, regular: app.activationPolicy == .regular)
}
func matches(_ app: NSRunningApplication, _ wanted: String) -> Bool { identity(app).matches(wanted) }
func applicationURL(_ wanted: String) -> URL? { MacDesktop.current.installed(wanted) }
func findApplication(_ wanted: String) -> URL? {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: wanted) { return url }
    for folder in ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
        for item in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
            let path = folder + "/" + item
            if [item, FileManager.default.displayName(atPath: path)].contains(where: { stripApp($0).lowercased() == wanted }) { return URL(fileURLWithPath: path) }
        }
    }
    return nil
}
private func checkProtectedApp(_ app: NSRunningApplication, tool: String = "get_app_state") throws {
    try macConfiguration.checkExternal(tool, name: app.localizedName ?? "", bundle: app.bundleIdentifier, pid: resolvedPid(app))
    try checkProtectedTarget(name: app.localizedName ?? "", bundleID: app.bundleIdentifier)
    for alias in [app.bundleURL?.deletingPathExtension().lastPathComponent, app.executableURL?.lastPathComponent].compactMap({ $0 }) {
        try checkProtectedTarget(name: alias, bundleID: nil)
    }
}
/// The name of an app as the search compares it.
func wantedApp(_ name: String) throws -> String {
    let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    try axCheck(!wanted.isEmpty, "Give the app name, for example \"Calculator\".", reason: .invalidCall)
    return wanted
}
func session(for name: String, call: MacCall, tool: String = "browser") throws -> Session {
    try checkProtectedTarget(name: name, bundleID: nil)
    let wanted = try wantedApp(name)
    let apps = MacDesktop.current.running()
    let visible = apps.filter { [.regular, .accessory].contains($0.activationPolicy) }
    let matched: NSRunningApplication?
    switch matchApp(visible.map(identity), wanted: wanted) {
    case .none: matched = nil
    case .one(let index): matched = visible[index]
    case .ambiguous(let indices):
        let ids = indices.compactMap { visible[$0].bundleIdentifier }.sorted().joined(separator: ", ")
        throw ToolError("Multiple running apps match \(name). Use the intended bundle ID: \(ids).")
    }
    let running = matched != nil, app: NSRunningApplication
    if let existing = matched {
        try checkProtectedApp(existing, tool: tool)
        try approve(existing.localizedName ?? name, bundleID: existing.bundleIdentifier, call: call); app = existing
    } else {
        let names = apps.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName).sorted()
        let url = try axNeed(applicationURL(wanted), "No app named \"\(name)\". Running apps: \(names.joined(separator: ", ")).", target: .missing)
        let bundle = Bundle(url: url)
        try macConfiguration.checkExternal(tool, name: url.deletingPathExtension().lastPathComponent, bundle: bundle?.bundleIdentifier)
        try checkProtectedTarget(name: url.deletingPathExtension().lastPathComponent, bundleID: bundle?.bundleIdentifier)
        if let executableName = bundle?.executableURL?.lastPathComponent {
            try checkProtectedTarget(name: executableName, bundleID: nil)
        }
        try approve(stripApp(FileManager.default.displayName(atPath: url.path)), bundleID: bundle?.bundleIdentifier, call: call)
        app = try MacDesktop.current.open(url, activates: false, sent: call.willChange)
        if let expectedID = bundle?.bundleIdentifier {
            try axCheck(app.bundleIdentifier == expectedID, "The launched app does not match the approved bundle ID.")
        }
    }
    try checkProtectedApp(app, tool: tool)
    try axCheck(!app.isTerminated, "The approved app exited before mac-cu could use it.")
    let pid = resolvedPid(app)
    try axCheck(pid > 0, "mac-cu could not identify the approved app's process.")
    return call.client.desktop.session(app, launched: !running)
}

func statusItems(of s: Session) -> [AXUIElement] { element(attribute(s.root, kAXExtrasMenuBarAttribute)).map { children($0).filter { axRole($0) == kAXMenuBarItemRole } } ?? [] }
func statusPopover(in items: [AXUIElement]) -> AXUIElement? { items.lazy.compactMap { children($0).first { axRole($0) == kAXPopoverRole } }.first }
func menuItems(_ node: AXUIElement) -> [AXUIElement] { menuItems(node) { _ in } }
/// `before` comes before each question about an item: an app can have many of them, and answer late.
func menuItems(_ node: AXUIElement, before: (AXUIElement) throws -> Void) rethrows -> [AXUIElement] {
    try children(node).flatMap { child in
        try before(child)
        return axRole(child) == "AXMenu" ? children(child) : [child]
    }
}

func frontWindow(of s: Session) -> AXUIElement? {
    while true {
        let items = statusItems(of: s)
        if let w = statusPopover(in: items)
            ?? [kAXFocusedWindowAttribute, kAXMainWindowAttribute].lazy.compactMap({ element(attribute(s.root, $0)) }).first
            ?? (attribute(s.root, kAXWindowsAttribute) as? [AXUIElement])?.first { return w }
        guard items.isEmpty, let opened = s.opened, Date().timeIntervalSince(opened) < 5 else { return nil }
        MacDesktop.rest(100_000)
    }
}
/// `call`: the new list looks before each question whether the call goes on, and waits less for each answer of the app.
func resolveMenu(_ path: [String], session: Session, call: MacCall? = nil) throws -> AXUIElement {
    func check(_ item: AXUIElement) throws {
        guard let call else { return }
        try call.checkGoesOn()
        _ = limited(item, menuAnswerSeconds)
    }
    var node = try axNeed(element(attribute(session.root, kAXMenuBarAttribute)), "\(session.name) has no menu bar.")
    for title in path {
        try check(node)
        let items = try menuItems(node, before: check)
        let found = try items.first { item in
            try check(item)
            return string(item, kAXTitleAttribute)?.lowercased() == title.lowercased()
        }
        guard let found else {
            throw ToolError("No menu item \"\(title)\". Items here: \(try quotedTitles(items, before: check)).", target: .missing)
        }
        node = found
    }
    return node
}

// MARK: - State & capture

/// Roles whose only action is Press; their lines omit `[Press]`, and `[]` marks one without any action.
let impliedPressRoles: Set<String> = ["AXButton", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton"]
struct TreeRow {
    let node: AXUIElement, snapshot: ElementSnapshot, indent: Int, parent: Int?, body: String
    /// Texts of `body` that `axText` cut.
    var cutTexts = 0
}
private let cutLength = 161 // 160 characters and the mark

/// `parent` is the index in `rows` of the nearest shown ancestor. `tooDeep` counts the elements that are left out for
/// their depth, not what is below them.
func render(_ node: AXUIElement, indent: Int = 0, depth: Int = 0, parent: Int? = nil, includeChildren: Bool = true,
            rows: inout [TreeRow], tooDeep: inout Int) {
    guard rows.count < maxElements else { return }
    guard depth < maxDepth else { tooDeep += 1; return }
    let rawRole = rawAXAttribute(node, kAXRoleAttribute), rawSubrole = rawAXAttribute(node, kAXSubroleAttribute)
    let secure = secureField(role: rawRole as? String, subrole: rawSubrole as? String)
    let role = axText(rawRole) ?? "AXUnknown", subrole = axText(rawSubrole)
    let snapshot = snapshotElement(node, role: rawRole as? String, secure: secure, readAX: rawAXAttribute)
    let title = axText(snapshot.title as CFString?)
    let fields: [(String, String?)] = secure ? [("value", "[REDACTED:secure_field]")] : [
        ("id", axText(snapshot.identifier as CFString?)),
        ("desc", axText(snapshot.description as CFString?).flatMap { $0 == title ? nil : $0 }),
        ("value", role == "AXScrollBar" ? nil : axText(rawAXAttribute(node, kAXValueAttribute)).flatMap { $0 == title ? nil : $0 }),
        ("placeholder", string(node, kAXPlaceholderValueAttribute))]
    let actions = actionNames(node).filter { !quietActions.contains($0) }
    var childIndent = indent, childParent = parent
    if title != nil || fields.contains(where: { $0.1 != nil }) || !actions.isEmpty || !containerRoles.contains(role) {
        let sub = subrole.map { "/" + $0.dropFirst(2) } ?? ""
        var parts = [String(role.dropFirst(2)) + sub] + (title.map { ["\"\($0)\""] } ?? [])
            + fields.compactMap { k, v in v.map { "\(k)=\"\($0)\"" } }
        if !impliedPressRoles.contains(role) { if !actions.isEmpty { parts.append("[" + actions.map(actionLabel).joined(separator: ",") + "]") } }
        else if actions != ["AXPress"] { parts.append("[" + actions.map(actionLabel).joined(separator: ",") + "]") }
        if !snapshot.enabled { parts.append("disabled") }
        parts += [(kAXFocusedAttribute, true, "focused"), (kAXSelectedAttribute, true, "selected")]
            .compactMap { flag(node, $0.0) == $0.1 ? $0.2 : nil }
        if !secure, isSettable(node, kAXValueAttribute) { parts.append("editable") }
        rows.append(TreeRow(node: node, snapshot: snapshot, indent: indent, parent: parent, body: parts.joined(separator: " "),
                            cutTexts: ([title] + fields.map(\.1)).filter { $0?.count == cutLength }.count))
        childIndent += 1; childParent = rows.count - 1
    }
    if includeChildren, !secure { children(node).forEach { render($0, indent: childIndent, depth: depth + 1, parent: childParent, rows: &rows, tooDeep: &tooDeep) } }
}

/// Keeps the number of each element already numbered in the same window; new elements get new numbers.
func number(_ rows: [TreeRow], window: AXUIElement?, session s: Session) -> [Int] {
    let same = window.map { w in s.numberedWindow.map { CFEqual($0, w) } ?? false } ?? (s.numberedWindow == nil)
    var reuse: [AXUIElement: Int] = [:], map: [Int: AXUIElement] = [:]
    if same { for (id, e) in s.elementByID { reuse[e] = id } }
    else { s.nextElementID = 0; s.lastRenderedByClient.removeAll() }
    var snapshots: [Int: ElementSnapshot] = [:]
    let ids = rows.map { row -> Int in
        let id = reuse.removeValue(forKey: row.node) ?? { defer { s.nextElementID += 1 }; return s.nextElementID }()
        map[id] = row.node; snapshots[id] = row.snapshot; return id
    }
    s.elementByID = map; s.elementSnapshots = snapshots; s.numberedWindow = window; return ids
}

private func shortLine(_ line: String) -> String {
    let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 2).map(String.init)
    guard parts.count > 1 else { return "" }
    guard parts.count > 2, parts[2].hasPrefix("\""), let end = parts[2].dropFirst().firstIndex(of: "\"") else { return parts[1] }
    return parts[1] + " " + parts[2][...end]
}

/// Changed lines from `old` to `new`, or nil when kept elements changed order (a delta cannot show that). `shown`: the
/// elements whose whole line is among them.
private func treeChanges(from old: [RenderedLine], to new: [RenderedLine]) -> (lines: [String], shown: Set<Int>)? {
    let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), now = Set(new.map(\.id))
    guard new.map(\.id).filter({ before[$0] != nil }) == old.map(\.id).filter(now.contains) else { return nil }
    var out: [String] = [], shown: Set<Int> = []
    for l in new {
        let text = l.line.trimmingCharacters(in: .whitespaces), place = l.parentID.map { " (in \($0))" } ?? " (top level)"
        if let o = before[l.id] {
            if o.line != l.line || o.parentID != l.parentID { shown.insert(l.id); out.append("~ " + text + (o.parentID != l.parentID ? place : "")) }
        } else { shown.insert(l.id); out.append("+ " + text + (l.parentID.map { " (in \($0))" } ?? "")) }
    }
    return (out + old.filter { !now.contains($0.id) }.map { "- \($0.id) " + shortLine($0.line) }, shown)
}

/// `commit` records the tree as shown to the agent. `delta` sends only the changes since that tree
/// when the window is the same and the changes are few; otherwise the full tree.
/// A nonempty `query` keeps only lines whose text (role, title, desc, value, id) contains it, case-insensitively.
func state(of session: Session, call: MacCall, screenshot: Bool, guides: Bool, delta: Bool, commit: Bool, query: String = "") throws -> [[String: Any]] {
    let window = frontWindow(of: session), q = query.lowercased()
    (session.stateRevision, session.stateWindow, session.stateBounds, session.issuedCaptureID) = (UUID(), window, window.flatMap(frame), nil)
    var rows: [TreeRow] = [], tooDeep = 0
    if let window { render(window, rows: &rows, tooDeep: &tooDeep) }
    let windowCount = rows.count
    statusItems(of: session).forEach { render($0, includeChildren: false, rows: &rows, tooDeep: &tooDeep) }
    let ids = number(rows, window: window, session: session)
    let rendered: [RenderedLine] = zip(rows, ids).map { r, id in
        (id, r.parent.map { ids[$0] }, String(repeating: "  ", count: r.indent) + "\(id) " + r.body)
    }
    var lines = rendered.map(\.line)
    let clientID = call.client.activityID
    let shown: (window: AXUIElement?, lines: [RenderedLine]) = session.lastRenderedByClient[clientID] ?? (nil, [])
    if commit { session.lastRenderedByClient[clientID] = (window, rendered) }
    let kept = q.isEmpty ? Array(rendered.indices) : rendered.indices.filter { rendered[$0].line.lowercased().contains(q) }
    let queryLine = kept.isEmpty ? "No element matches \"\(query)\". Read without query for the full tree."
        : "\(kept.count) of \(rows.count) elements match \"\(query)\"; their numbers work in act."
    // Only the texts that the answer shows.
    func cuts(in shown: [Int]) -> [String] {
        let count = shown.reduce(0) { $0 + rows[$1].cutTexts }
        return count > 0 ? ["Texts of these elements that are cut at \(MacLimits.treeText) characters, marked with … at the end: \(count)."] : []
    }
    let left = (tooDeep > 0 ? ["Elements that are left out with all below them, because they are deeper than \(maxDepth) levels: \(tooDeep)."] : [])
    let losses = cuts(in: kept) + left
    guard let window else {
        if !q.isEmpty { return [["type": "text", "text": ([queryLine] + losses + kept.map { lines[$0].trimmingCharacters(in: .whitespaces) }).joined(separator: "\n")]] }
        let menus = element(attribute(session.root, kAXMenuBarAttribute)).map(menuItems) ?? []
        let hdr = lines.isEmpty
            ? "App: \(session.name) has no window. Use a menu action to open one, for example {\"type\": \"menu\", \"path\": [\"File\", \"New\"]}. Menus: \(quotedTitles(menus) { _ in })."
            : "App: \(session.name) has no window. Use a numbered status item with act."
        return [["type": "text", "text": ([hdr] + losses + lines).joined(separator: "\n")]]
    }
    var header = [windowHeader(window, session), "\(rows.count) elements. Use these numbers in act; they stay the same while this window is in front. Button, MenuItem, CheckBox, RadioButton and PopUpButton take Press unless [actions] or [] are shown."]
    let limit = rows.count >= maxElements ? ["The tree was cut at \(maxElements) elements."] : []
    header += limit + losses
    if delta, !guides, let before = shown.window, CFEqual(before, window), let changes = treeChanges(from: shown.lines, to: rendered),
       changes.lines.count <= max(4, Int(Double(rendered.count) * 0.40)) {
        let short = [windowHeader(window, session)] + limit + cuts(in: ids.indices.filter { changes.shown.contains(ids[$0]) }) + left
            + (changes.lines.isEmpty ? ["No change."] : ["Changes (other numbers stay valid; get_app_state or tree:\"full\" gives full tree):"] + changes.lines)
        if short.joined(separator: "\n").count < (header + lines).joined(separator: "\n").count { (header, lines) = (short, []) }
    }
    let bounds = session.stateBounds ?? .zero, frames: [CGRect?] = guides ? rows.prefix(windowCount).map(\.snapshot.frame) : []
    let allBoxes = guideBoxes(frames, within: bounds, numbers: Array(ids.prefix(windowCount))), boxes = Array(allBoxes.prefix(maxGuideBoxes))
    let skipScreen = call.turn?.skipScreenRequest == true
    let shot = screenshot && !skipScreen ? captureWindow(session: session, window: window, guides: guides ? boxes : nil) : nil, jpeg = shot?.jpeg
    if let shot, shot.verified, let bounds = session.stateBounds {
        session.issuedCaptureID = session.recordCapture(client: clientID, window: window, bounds: bounds)
    }
    if guides {
        if jpeg == nil { session.rememberScale(1, for: window); header.append("@x,y w×h are window points from the top left.") }
        for (i, r) in frames.enumerated() where r != nil { lines[i] += guideSuffix(pixelRect(r!, window: bounds, scale: session.screenshotScale)) }
        if allBoxes.count > maxGuideBoxes { header.append("Boxes (on the picture and on the window) for the first \(maxGuideBoxes) elements.") }
        if modes()["show"] != "off" { showGuides(boxes, pid: session.pid) }
    }
    if !q.isEmpty { header[1] = queryLine; lines = kept.map { lines[$0].trimmingCharacters(in: .whitespaces) } }
    var text = (header + lines).joined(separator: "\n")
    guard screenshot else { return [["type": "text", "text": text]] }
    guard let jpeg else { return [["type": "text", "text": text], ["type": "text", "text": skipScreen ? screenRecordingBusy : noScreenshot("No screenshot: the window was not found for a picture.", call: call)]] }
    text += "\nScreenshot: \(call.list.pointKeys) for click_at and drag are pixels of this picture, from its top left" + (guides ? ", and the @x,y w×h of the tree are its pixels." : ".")
    return [["type": "text", "text": text], ["type": "image", "data": jpeg, "mimeType": "image/jpeg"]]
}

private func windowList(_ option: CGWindowListOption, pid: pid_t) -> [[String: Any]] {
    (CGWindowListCopyWindowInfo(option, kCGNullWindowID) as? [[String: Any]] ?? []).filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }
}
func windowBounds(_ info: [String: Any]) -> CGRect? { (info[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }

private let axWindowID = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
    .map { unsafeBitCast($0, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self) }

func capture(session: Session, window: AXUIElement, guides: [GuideBox]? = nil) -> String? {
    captureWindow(session: session, window: window, guides: guides)?.jpeg
}
func captureWindowURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("mac-cu-\(UUID().uuidString)-window.png")
}

/// The CG window is the AX window's own CGWindowID, else the single same-process window with identical bounds; never an
/// unrelated window. `verified` means its CG bounds equal the AX frame, so picture pixels map onto the window.
func captureWindow(session: Session, window: AXUIElement, guides: [GuideBox]? = nil) -> (jpeg: String, verified: Bool)? {
    MacDesktop.current.picture(session, window, guides)
}
func takePicture(session: Session, window: AXUIElement, guides: [GuideBox]?) -> (jpeg: String, verified: Bool)? {
    guard (try? checkProtectedApp(session.app)) != nil, let bounds = frame(window) else { return nil }
    let popover = axRole(window) == kAXPopoverRole
    let all = windowList(popover ? .optionOnScreenOnly : .optionAll, pid: session.pid)
    var cgID = kCGNullWindowID; _ = axWindowID?(window, &cgID)
    let sameBounds = all.filter { (popover || ($0[kCGWindowLayer as String] as? Int) == 0) && windowBounds($0) == bounds }
    let target = (cgID == kCGNullWindowID ? nil : all.first { $0[kCGWindowNumber as String] as? CGWindowID == cgID })
        ?? (sameBounds.count == 1 ? sameBounds.first : nil)
    guard let target, let number = target[kCGWindowNumber as String] as? Int, let winFrame = windowBounds(target) else { return nil }
    let file = captureWindowURL()
    defer { try? FileManager.default.removeItem(at: file) }
    let status = PermissionGate.shared.perform(.capture) {
        shell("/usr/sbin/screencapture", ["-l", String(number), "-x", "-o", "-t", "png", file.path], timeout: 5).status
    }
    guard status == 0,
          let image = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let size = popover ? bounds.size : winFrame.size, scale = min(1, CGFloat(MacLimits.pictureWidth) / max(size.width, 1)); session.rememberScale(scale, for: window)
    return (try? jpegBase64(image, size: CGSize(width: size.width * scale, height: size.height * scale),
                            guides: guides?.map { GuideBox(number: $0.number, rect: pixelRect($0.rect, window: bounds, scale: scale)) }))
        .map { ($0, winFrame == bounds) }
}

// MARK: - Input events

let namedKeys: [String: CGKeyCode] = [
    "return": 36, "enter": 76, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
    "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
    "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
]
let characterKeys = Dictionary(uniqueKeysWithValues: "asdfhgzxcv·bqweryt123465=97-80]ou[ip·lj'k;\\,/nm.··`"
    .enumerated().filter { $0.element != "·" }.map { ($0.element, CGKeyCode($0.offset)) })
let modifierFlags: [String: CGEventFlags] = [
    "cmd": .maskCommand, "command": .maskCommand, "shift": .maskShift, "alt": .maskAlternate,
    "option": .maskAlternate, "opt": .maskAlternate, "ctrl": .maskControl, "control": .maskControl, "fn": .maskSecondaryFn,
]
let setWindowLocation = dlsym(dlopen(nil, RTLD_NOW), "CGEventSetWindowLocation")
    .map { unsafeBitCast($0, to: (@convention(c) (CGEvent, CGPoint) -> Void).self) }

func macCuEventSourceForPosting() -> CGEventSource? { makeMacCuEventSource() }
func macCuKeyLookup(_ ch: Character, withCommand: Bool = false) -> (code: CGKeyCode, extraFlags: CGEventFlags)? {
    if let resolved = MacDesktop.current.key(ch, withCommand) { return (resolved.code, resolved.extraFlags) }
    if let lower = ch.lowercased().first, lower != ch, let resolved = MacDesktop.current.key(lower, withCommand) {
        return (resolved.code, resolved.extraFlags.union(ch.isUppercase ? .maskShift : []))
    }
    if let lower = ch.lowercased().first, let code = characterKeys[lower] {
        return (code, ch.isUppercase ? .maskShift : [])
    }
    return nil
}

func prepareWindowLocation(_ event: CGEvent, pid: pid_t) {
    if event.type != .keyDown && event.type != .keyUp,
       let win = windowList(.optionOnScreenOnly, pid: pid).first(where: { windowBounds($0)?.contains(event.location) == true }),
       let number = win[kCGWindowNumber as String] as? Int64, let bounds = windowBounds(win) {
        event.setIntegerValueField(CGEventField(rawValue: 51)!, value: number)
        event.setIntegerValueField(CGEventField(rawValue: 91)!, value: number) // mouseEventWindowUnderMousePointer
        event.setIntegerValueField(CGEventField(rawValue: 92)!, value: number) // mouseEventWindowUnderMousePointerThatCanHandleThisEvent
        setWindowLocation?(event, CGPoint(x: event.location.x - bounds.minX, y: event.location.y - bounds.minY))
    }
}
func postKey(_ code: CGKeyCode, character: String?, flags: CGEventFlags, pid: pid_t, call: MacCall) throws {
    for down in [true, false] {
        guard let ev = CGEvent(keyboardEventSource: macCuEventSourceForPosting(), virtualKey: code, keyDown: down) else { continue }
        // On the foreground route the system holds the modifiers of the last event, so the lift carries none.
        ev.flags = down ? flags : []; if let u = character.map({ Array($0.utf16) }) { ev.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
        try call.deliver(ev, to: pid); MacDesktop.rest(8_000)
    }
}
/// The names of a press_key combination, without input. No code: one character, whose key depends on the keyboard.
func keyCombination(_ combo: String) throws -> (key: String, code: CGKeyCode?, flags: CGEventFlags) {
    var parts = combo.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
    if combo.hasSuffix("++") || combo == "+" { parts = parts.filter { !$0.isEmpty } + ["+"] }
    let key = try axNeed(parts.popLast().flatMap { $0.isEmpty ? nil : $0 }, "No key in \"\(combo)\".")
    var flags = CGEventFlags(); for name in parts { flags.insert(try axNeed(modifierFlags[name.lowercased()], "Unknown modifier \"\(name)\".")) }
    let code = namedKeys[key.lowercased()]
    guard code != nil || key.count == 1 else { throw ToolError("Unknown key \"\(key)\". Use a character or one of: \(namedKeys.keys.sorted().joined(separator: ", ")).") }
    return (key, code, flags)
}
/// The string that the events of a key carry. A held modifier needs none: the system makes the character or the shortcut
/// from the code and the flags, and apps ignore a shortcut whose event has a string of its own. Without a modifier the
/// string keeps the character independent of the layout.
func keyText(_ key: String, named modifiers: CGEventFlags) -> String? { modifiers.isEmpty ? key : nil }
func pressKey(_ combo: String, pid: pid_t, call: MacCall) throws {
    let (key, code, flags) = try keyCombination(combo)
    if let code { try postKey(code, character: nil, flags: flags, pid: pid, call: call) }
    else if let ch = key.lowercased().first {
        if let lookup = macCuKeyLookup(ch, withCommand: flags.contains(.maskCommand)) {
            try postKey(lookup.code, character: keyText(key, named: flags), flags: flags.union(lookup.extraFlags), pid: pid, call: call)
        } else if !flags.isEmpty {
            throw ToolError("Unknown key \"\(key)\" for shortcut \"\(combo)\". Use an ASCII key or named key.")
        } else {
            try postKey(0, character: key, flags: flags, pid: pid, call: call)
        }
    }
}
func typeText(_ text: String, pid: pid_t, call: MacCall, checkFocus: () throws -> Void) throws {
    for ch in text {
        try checkFocus()
        let nl = ch == "\n"
        let lookup = nl ? (code: CGKeyCode(36), extraFlags: CGEventFlags()) : (macCuKeyLookup(ch) ?? (0, ch.isUppercase ? .maskShift : []))
        try postKey(lookup.code, character: nl ? nil : String(ch), flags: nl ? [] : lookup.extraFlags, pid: pid, call: call)
    }
}
func frontmostPID() -> pid_t? { MacDesktop.current.front() }
func findFrontApp() -> pid_t? {
    var pid: pid_t = 0
    if let app = element(attribute(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute)), AXUIElementGetPid(app, &pid) == .success { return pid }
    return NSWorkspace.shared.frontmostApplication?.processIdentifier
}
func showCursor(at pt: CGPoint, pid: pid_t) { tellOverlay("mac-cu-cursor", pid: pid, ["x": pt.x, "y": pt.y]) }
func showCursor(on node: AXUIElement, pid: pid_t) { if let b = frame(node) { showCursor(at: CGPoint(x: b.midX, y: b.midY), pid: pid) } }

/// The events carry no modifiers. With them the lift must keep its flags for the app, so the system would hold the
/// modifiers until a tagged flagsChanged event of each modifier key with empty flags.
private func postMouse(_ type: CGEventType, at pt: CGPoint, button: CGMouseButton = .left, clicks: Int? = nil, pid: pid_t, call: MacCall) throws {
    if let ev = CGEvent(mouseEventSource: macCuEventSourceForPosting(), mouseType: type, mouseCursorPosition: pt, mouseButton: button) {
        if let clicks { ev.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
        try call.deliver(ev, to: pid)
    }
    MacDesktop.rest(15_000)
}
func postDrag(from s: CGPoint, to e: CGPoint, pid: pid_t, call: MacCall) throws {
    try postMouse(.leftMouseDown, at: s, pid: pid, call: call)
    for i in 1...MacLimits.dragSteps { let t = CGFloat(i) / CGFloat(MacLimits.dragSteps); try postMouse(.leftMouseDragged, at: CGPoint(x: s.x + (e.x - s.x) * t, y: s.y + (e.y - s.y) * t), pid: pid, call: call) }
    try postMouse(.leftMouseUp, at: e, pid: pid, call: call)
}
func postClick(at pt: CGPoint, count: Int, right: Bool, pid: pid_t, call: MacCall) throws {
    let types: [CGEventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
    for c in 1...max(count, 1) { for t in types { try postMouse(t, at: pt, button: right ? .right : .left, clicks: c, pid: pid, call: call) } }
}

// MARK: - Actions & act

private func selectedRange(_ node: AXUIElement) -> CFRange? {
    var range = CFRange()
    guard let raw = attribute(node, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID(),
          AXValueGetValue(raw as! AXValue, .cfRange, &range) else { return nil }
    return range
}

/// `notTried`: nothing was changed, so the key can go out. `unconfirmed`: the app took the selection, or did not answer in
/// time, and no read shows it. A key after that could be a second input.
private enum SelectAll { case notTried, confirmed, unconfirmed }

private func selectAll(_ node: AXUIElement, call: MacCall) -> SelectAll {
    guard !secureField(node), isSettable(node, kAXValueAttribute),
          let whole = attribute(node, kAXValueAttribute) as? String,
          isSettable(node, kAXSelectedTextRangeAttribute) else { return .notTried }
    var range = CFRange(location: 0, length: whole.utf16.count)
    guard let value = AXValueCreate(.cfRange, &range) else { return .notTried }
    let before = call.desktopEffects, result = call.performAX { axSet(node, kAXSelectedTextRangeAttribute, value) }
    func isSelected() -> Bool { selectedRange(node).map { $0.location == 0 && $0.length == range.length } == true }
    // The old list keeps its one look. Whatever it shows, the key follows there when it is not the whole text.
    guard call.list == .new else { return result == .success && isSelected() ? .confirmed : .notTried }
    guard [.success, .cannotComplete].contains(result) else {
        if call.desktopEffects > before { call.wasRefused() }
        return .notTried
    }
    // Chrome tells the new selection a moment later.
    _ = limited(node, 0.5)
    let end = MacDesktop.current.now() + 2
    for round in 0..<5 where !call.isCancelled() && MacDesktop.current.now() < end {
        if round > 0 { MacDesktop.rest(50_000) }
        if isSelected() { return .confirmed }
    }
    return .unconfirmed
}

/// Whether an element is in a web page. Nil: the way up to its window was not read to its end, so there can be a page.
private func isInPage(_ node: AXUIElement, call: MacCall) -> Bool? {
    var current = node
    for _ in 0..<maxDepth where !call.isCancelled() {
        guard let role = axRole(current) else { return nil }
        if role == "AXWebArea" { return true }
        if [kAXWindowRole, kAXApplicationRole].contains(role) { return false }
        guard let next = limited(element(attribute(current, kAXParentAttribute)), 0.5) else { return nil }
        current = next
    }
    return nil
}

/// On the way to the front the app can move the keyboard focus to another field, or build its menu anew. A second try acts
/// only on what the try in the background was for. The old list has no such look.
private func checkRepeated(_ isSame: (DesktopAttempt) -> Bool, call: MacCall) throws {
    guard call.list == .new, let first = call.repeated else { return }
    try axCheck(isSame(first), """
        The menu item or the keyboard focus is not the one of the background attempt any more, so nothing was sent. Read \
        the window with get_app_state.
        """, reason: .targetChanged)
}

/// A command such as Paste goes to whatever has the keyboard focus. So the last look comes right before the press.
private func checkMenuTarget(_ item: AXUIElement, session: Session, call: MacCall, readAX: (AXUIElement, String) -> CFTypeRef?) throws {
    guard !isBehind(session, call) else { return }
    let focused = try checkFocusedTextInput(session, call: call, readAX: readAX, full: call.focus != nil)
    try checkRepeated({ $0.controls == [item] && ($0.recipient == nil || $0.recipient == focused) }, call: call)
}

/// A timeout can arrive after the app accepted the action. Retrying may click twice.
func clickReply(_ index: Int, action: String, result: AXError) -> String? {
    switch result {
    case .success: return "click \(index): \(action)"
    case .cannotComplete: return "click \(index): \(action) sent; the app has not answered yet"
    default: return nil
    }
}

/// Whether a click at this point can reach the element: it is inside each scroll area around the element, and inside the
/// window, sheet or popover that has it. No hit test: apps answer it too coarsely. An app that gives no frame is believed.
private func isInView(_ node: AXUIElement, _ point: CGPoint) -> Bool {
    let ends = [kAXWindowRole, kAXSheetRole, kAXPopoverRole, kAXDrawerRole, kAXMenuRole]
    var isOutside = false
    _ = ancestor(element(attribute(node, kAXParentAttribute)), limit: maxDepth) { around in
        let role = axRole(around) ?? "", isEnd = ends.contains(role)
        // A menu opens outside the window of its button, so it only ends the search.
        if role == kAXScrollAreaRole || isEnd && role != kAXMenuRole, let area = frame(around), !area.isEmpty {
            isOutside = !area.contains(point)
        }
        return isOutside || isEnd
    }
    return !isOutside
}

func run(_ action: [String: Any], session: Session, call: MacCall, shortcut: MenuShortcut? = nil,
         readAX: (AXUIElement, String) -> CFTypeRef? = rawAXAttribute) throws -> String {
    try call.checkActive()
    let type = try axNeed(action.str("type"), "Each action needs a \"type\".")
    let pid = session.pid, count = action["count"] as? Int ?? 1, right = action.str("button") == "right"
    func req(_ k: String) throws -> String { try axNeed(action.str(k), "\(type) needs \"\(k)\".") }
    func target(cursor: Bool = true) throws -> (Int, AXUIElement) {
        let i = try axNeed(action["element"] as? Int, "\(type) needs \"element\".")
        let node = try axNeed(session.elementByID[i], "No element \(i) in the latest tree of \(session.name). Call get_app_state.", target: .missing)
        try checkNotCredential(node, readAX: readAX)
        if let expected = session.elementSnapshots[i],
           let reason = checkElementFreshness(expected: expected, current: snapshotElement(node, readAX: readAX)) {
            throw ToolError("Element \(i) changed since get_app_state (\(reason)). Call get_app_state again.", reason: .staleTarget)
        }
        if cursor { showCursor(on: node, pid: pid) }; return (i, node)
    }
    func screenPoint(_ xk: String, _ yk: String) throws -> CGPoint {
        guard let x = action.dbl(xk), let y = action.dbl(yk) else { throw ToolError("\(type) needs \"\(xk)\" and \"\(yk)\".") }
        let front = try axNeed(frontWindow(of: session), "\(session.name) has no window."), b = try axNeed(frame(front), "\(session.name) has no window.")
        // Background coordinates belong to the window the caller read; foreground input is checked by its focus owner.
        if call.focus == nil, session.stateWindow != front || session.stateBounds != b {
            throw ToolError("The window read by get_app_state is gone, changed or moved. Read it again before using coordinates.", reason: .staleTarget)
        }
        let scale = session.scale(for: front)
        let pt = CGPoint(x: b.minX + x / scale, y: b.minY + y / scale)
        try axCheck(b.contains(pt), "(\(whole(x)), \(whole(y))) is outside the window.")
        try call.checkPointer(pt, over: pid)
        let probe = axCredentialProbe(), hosts = ([front] + children(front)).filter { isCredentialSheet($0, probe) }
        try axCheck(credentialSheet(containing: hitElement(session.root, at: pt), probe) == nil && !hosts.contains { frame($0)?.contains(pt) == true },
                    credentialSheetRefusal, reason: .authentication)
        return pt
    }
    switch type {
    case "click":
        // The focus comes first: some fields have their action, or their place in view, only with it.
        let (i, node) = try target(); if !right { try focus(node, call: call) }
        let focused = call.desktopEffects
        let avail = actionNames(node), acts = right ? ["AXShowMenu"] : (count == 1 ? ["AXPress", "AXConfirm", "AXPick", "AXOpen"] : [])
        for name in acts where avail.contains(name) {
            if let reply = clickReply(i, action: name, result: try call.performOnTarget({ axPerform(node, name) })) { return reply }
        }
        if count == 1 && !right && !isSettable(node, kAXValueAttribute),
           let row = ancestor(node, limit: 4, matching: { axRole($0) == "AXRow" }),
           isSettable(row, kAXSelectedAttribute),
           let reply = clickReply(i, action: "AXSelected on its row", result: try call.performOnTarget({ axSet(row, kAXSelectedAttribute, kCFBooleanTrue) })) {
            return reply
        }
        let b = try axNeed(frame(node), "Element \(i) has no position to click."), pt = CGPoint(x: b.midX, y: b.midY)
        if call.list == .new, !isInView(node, pt) {
            throw ToolError("Element \(i) is scrolled out of view. Scroll its area first, then read again.", reason: .staleTarget,
                            isOnlyFocused: call.desktopEffects == focused)
        }
        try postClick(at: pt, count: count, right: right, pid: pid, call: call); return "click \(i): mouse events at \(ptStr(pt))"
    case "set_value":
        let (i, node) = try target(cursor: false)
        try axCheck(!secureField(node, readAX: readAX), "mac-cu cannot set values in secure text fields.", reason: .authentication)
        let text = try req("text")
        showCursor(on: node, pid: pid); try focus(node, call: call)
        let oldValue = call.focus == nil ? attribute(node, kAXValueAttribute) as? String : nil
        try check(call.performOnTarget { axSet(node, kAXValueAttribute, text as CFString) }, "set_value \(i)")
        if call.focus == nil {
            var readback: String?
            for _ in 0..<4 {
                MacDesktop.rest(50_000)
                readback = attribute(node, kAXValueAttribute) as? String
                if readback == text { call.didVerify(); return "set_value \(i) (verified)" }
            }
            if let readback, readback == oldValue, text != oldValue {
                throw ToolError("set_value \(i) did not change the field value in the background.")
            }
            if call.list == .new, let readback { return "set_value \(i): the field now has another value, \"\(axText(readback as CFString) ?? "")\"" }
        }
        return "set_value \(i)"
    case "type_text":
        let text = try req("text"), field = try checkFocusedTextInput(session, call: call, readAX: readAX, full: true)
        try checkRepeated({ $0.controls == [field] }, call: call)
        try typeText(text, pid: pid, call: call) { try checkFocusedTextInput(session, call: call, readAX: readAX) }
        return "type_text"
    case "press_key":
        let key = try req("key")
        let focused = try checkFocusedTextInput(session, call: call, readAX: readAX, full: true)
        try checkRepeated({ $0.controls == [focused] }, call: call)
        if call.focus == nil, normalizedKeyCombo(key) == "cmd+a", let focused {
            let selection = selectAll(focused, call: call)
            if selection == .confirmed {
                call.didVerify()
                return "press_key \(key) (AX select-all verified)"
            }
            try call.checkActive()
            try axCheck(selection == .notTried, """
                press_key \(key): the app was told to select the whole text, and no read shows that it did. The key was not \
                sent after that. Read the app to see what is selected.
                """, reason: .partialExecution)
        }
        guard let shortcut else {
            try pressKey(key, pid: pid, call: call)
            return "press_key \(key)"
        }
        // A web page gets the key before the app looks for its command, and it can have a shortcut of its own. Chrome
        // does not always say that its page has the focus.
        let isPage = shortcut.state == .off ? focused.flatMap { isInPage($0, call: call) } : nil
        if shortcut.state == .off, let item = shortcut.item, isPage == false { throw item.refusal(session, call) }
        try pressKey(key, pid: pid, call: call)
        return "press_key \(key)" + shortcut.note(app: session.name, isPage: isPage == true)
    case "select_text":
        let (i, node) = try target(cursor: false), wanted = try req("text")
        try axCheck(!secureField(node, readAX: readAX), "mac-cu cannot read or select text in secure text fields.", reason: .authentication)
        guard let whole = attribute(node, kAXValueAttribute) as? String, let found = whole.range(of: wanted) else {
            throw ToolError("Element \(i) does not contain \"\(wanted)\".")
        }
        var range = CFRange(location: whole.utf16.distance(from: whole.startIndex, to: found.lowerBound), length: whole[found].utf16.count)
        try focus(node, call: call); try check(call.performOnTarget { axSet(node, kAXSelectedTextRangeAttribute, AXValueCreate(.cfRange, &range)!) }, "select_text \(i)")
        if call.focus == nil || call.list == .new, !secureField(node) {
            if let actual = selectedRange(node) {
                if actual.location == range.location && actual.length == range.length { call.didVerify(); return "select_text \(i) (verified)" }
                try axCheck(wanted.isEmpty || actual.length != 0, "select_text \(i) did not select the requested text.")
                // The next action of the batch could type over the wrong words.
                try axCheck(call.list != .new, "select_text \(i) selected another part of the text: \(actual.length) characters at \(actual.location).")
            } else if let selected = attribute(node, kAXSelectedTextAttribute) as? String {
                if selected == wanted { call.didVerify(); return "select_text \(i) (verified)" }
                try axCheck(wanted.isEmpty || !selected.isEmpty, "select_text \(i) did not select the requested text.")
                try axCheck(call.list != .new, "select_text \(i) selected another text: \"\(axText(selected as CFString) ?? "")\".")
            }
        }
        return "select_text \(i)"
    case "scroll":
        let (i, node) = try target()
        return "scroll \(i): " + (try scroll(node, direction: (action.str("direction") ?? "down").lowercased(), pages: max(action.dbl("pages") ?? MacLimits.pages, MacLimits.leastPages), pid: pid, call: call))
    case "perform":
        let (i, node) = try target(), name = try req("action")
        let full = actionNames(node).first { $0 == name || actionLabel($0) == name } ?? name
        try check(call.performOnTarget { axPerform(node, full) }, "\(full) on \(i)"); return "perform \(i): \(full)"
    case "menu":
        let path = try axNeed((action["path"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }, "menu needs \"path\".")
        let joined = path.joined(separator: " > ")
        let walker = call.list == .new ? call : nil
        var menu = try resolveMenu(path, session: session, call: walker)
        if call.list == .new {
            // Right after the app came to the front, its commands can still be off.
            let end = MacDesktop.current.now() + 1
            while let held = call.focus, MenuCommand(node: menu, path: path).isOff, MacDesktop.current.now() < end {
                try call.checkActive(); try held.validate(point: nil)
                MacDesktop.rest(100_000); menu = try resolveMenu(path, session: session, call: walker)
            }
            let command = MenuCommand(node: menu, path: path)
            if command.isOff { throw command.refusal(session, call) }
            try checkMenuTarget(menu, session: session, call: call, readAX: readAX)
        }
        try check(call.performOnTarget { axPerform(menu, kAXPressAction) }, "menu \(joined)"); return "menu " + joined
    case "click_at":
        let pt = try screenPoint("x", "y"); showCursor(at: pt, pid: pid)
        try postClick(at: pt, count: count, right: right, pid: pid, call: call); return "click_at \(ptStr(pt)) on screen"
    case "drag":
        let s = try screenPoint("x", "y"), e = try screenPoint("to_x", "to_y"); showCursor(at: e, pid: pid)
        try postDrag(from: s, to: e, pid: pid, call: call); return "drag \(ptStr(s)) -> \(ptStr(e)) on screen"
    case "wait":
        let sec = MacLimits.within(MacLimits.waitSeconds, action.dbl("seconds") ?? MacLimits.waitDefault), until = MacDesktop.current.now() + sec
        while let held = call.focus {
            try call.checkActive(); try held.validate(point: nil); let rem = until - MacDesktop.current.now()
            if rem <= 0 { return "wait \(sec)s" }; MacDesktop.rest(useconds_t(min(rem, 0.1) * 1_000_000))
        }
        MacDesktop.rest(useconds_t(sec * 1_000_000)); return "wait \(sec)s"
    default: throw ToolError("Unknown action type \"\(type)\".")
    }
}

func scroll(_ node: AXUIElement, direction: String, pages: Double, pid: pid_t, call: MacCall) throws -> String {
    let vert = direction == "up" || direction == "down", fwd = direction == "down" || direction == "right"
    try axCheck(vert || direction == "left" || direction == "right", "direction must be up, down, left or right.")
    if let area = ancestor(node, limit: 9, matching: { axRole($0) == "AXScrollArea" }),
       let bar = element(attribute(area, vert ? kAXVerticalScrollBarAttribute : kAXHorizontalScrollBarAttribute)),
       let cur = (attribute(bar, kAXValueAttribute) as? NSNumber)?.doubleValue, let vis = frame(area),
       let content = children(area).first(where: { axRole($0) != "AXScrollBar" }).flatMap(frame) {
        let hidden = vert ? content.height - vis.height : content.width - vis.width
        guard hidden > 1 else {
            guard call.list == .old else { throw ToolError("Nothing to scroll \(direction) there: the whole content is visible.") }
            return "nothing to scroll"
        }
        let step = (vert ? vis.height : vis.width) / hidden * pages, next = min(max(cur + (fwd ? step : -step), 0), 1)
        try check(call.performOnTarget { axSet(bar, kAXValueAttribute, next as CFNumber) }, "scroll")
        return String(format: "scroll bar %.2f -> %.2f", cur, next)
    }
    let bounds = try axNeed(frame(node), "No scroll area and no position to scroll at.")
    let amt = try wheelDistance(vert ? bounds.height : bounds.width, pages: pages, forward: fwd)
    let ev = try axNeed(CGEvent(scrollWheelEvent2Source: macCuEventSourceForPosting(), units: .pixel, wheelCount: 2,
                                wheel1: vert ? amt : 0, wheel2: vert ? 0 : amt, wheel3: 0), "Could not make a scroll event.")
    ev.location = CGPoint(x: bounds.midX, y: bounds.midY); try call.deliver(ev, to: pid); return "scroll wheel event"
}

private func activateApp(_ app: NSRunningApplication, root: AXUIElement, pid: pid_t) {
    axSet(root, kAXFrontmostAttribute, kCFBooleanTrue); MacDesktop.current.activate(app)
    for _ in 0..<20 where frontmostPID() != pid { MacDesktop.rest(50_000) }
}
@discardableResult func restoreFrontApp(_ prev: NSRunningApplication) -> Bool {
    guard !prev.isTerminated else { return false }
    if prev.processIdentifier == getpid() {
        onMain { NSApp.activate() }
        for _ in 0..<20 where NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() { usleep(50_000) }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
    }
    let front = prev.processIdentifier; activateApp(prev, root: AXUIElementCreateApplication(front), pid: front)
    if frontmostPID() != front, let url = prev.bundleURL {
        let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        for _ in 0..<40 where frontmostPID() != front { MacDesktop.rest(50_000) }
    }
    return frontmostPID() == front
}
func bringToFront(_ s: Session, window: AXUIElement?) {
    if let window { axPerform(window, kAXRaiseAction) }; activateApp(s.app, root: s.root, pid: s.pid); MacDesktop.rest(300_000)
}
/// Inspect only dialog labels and static text. Never use editable field contents as context.
private func advisoryDialogText(_ button: AXUIElement, readAX: (AXUIElement, String) -> CFTypeRef?) -> String? {
    var parent = element(readAX(button, kAXParentAttribute))
    for _ in 0..<maxDepth {
        guard let node = parent else { break }
        let role = readAX(node, kAXRoleAttribute) as? String, subrole = readAX(node, kAXSubroleAttribute) as? String
        if secureField(role: role, subrole: subrole) { break }
        if isDialogContainer(role: role, subrole: subrole) {
            var labels = [readAX(node, kAXTitleAttribute), readAX(node, kAXDescriptionAttribute)].compactMap(axText)
            var queue = [node], index = 0
            while index < queue.count {
                let child = queue[index]; index += 1
                let kind = readAX(child, kAXRoleAttribute) as? String
                if secureField(role: kind, subrole: readAX(child, kAXSubroleAttribute) as? String) { continue }
                if kind == kAXStaticTextRole {
                    labels += [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { axText(readAX(child, $0)) }
                } else if queue.count < 64, let children = readAX(child, kAXChildrenAttribute) as? [AXUIElement] {
                    queue += children.prefix(64 - queue.count)
                }
            }
            return labels.joined(separator: " ")
        }
        if role == kAXWindowRole { break }
        parent = element(readAX(node, kAXParentAttribute))
    }
    return nil
}

func assessActionRisk(_ action: [String: Any], session: Session, on list: CallerList = .old, item: MenuCommand? = nil,
                      readAX: (AXUIElement, String) -> CFTypeRef? = rawAXAttribute) -> String? {
    if let risk = item.flatMap({ detectAdvisoryRisk(role: nil, title: $0.path.last, description: nil, identifier: nil,
                                                    inDialog: false, dialogText: nil, keyCombo: nil) }) { return risk }
    if action.str("type") == "press_key" {
        return detectAdvisoryRisk(role: nil, title: nil, description: nil, identifier: nil,
                                  inDialog: false, dialogText: nil, keyCombo: action.str("key"))
    }
    if list == .new, action.str("type") == "menu" {
        return detectAdvisoryRisk(role: nil, title: (action["path"] as? [String])?.last, description: nil, identifier: nil,
                                  inDialog: false, dialogText: nil, keyCombo: nil)
    }
    guard let i = action["element"] as? Int, let node = session.elementByID[i] else { return nil }
    // run() revalidates these labels before dispatch. A stale refusal emits no advisory.
    let target = session.elementSnapshots[i] ?? snapshotElement(node, readAX: readAX)
    let generic = isGenericConfirmation(role: target.role, title: target.title, description: target.description, identifier: target.identifier)
    let context = generic ? advisoryDialogText(node, readAX: readAX) : nil
    return detectAdvisoryRisk(role: target.role, title: target.title, description: target.description,
                              identifier: target.identifier, inDialog: context != nil, dialogText: context, keyCombo: nil)
}

private let backgroundFront = BackgroundFront()

func act(_ actions: [[String: Any]], call: MacCall, session: Session, foreground asked: Bool, screenshot: Bool, guides: Bool = false,
         goal: String? = nil, chain: String? = nil,
         inputMode: String = modes()["input"] ?? "auto", admission: DesktopAttempt? = nil, fullTree: Bool = false) throws -> [String: Any] {
    try axCheck(session.pid != getpid() && session.app.processIdentifier != getpid(), macConfiguration.ownWindowRefusal)
    try axCheck(!((asked || chain != nil) && inputMode == "background"),
                "The user set mac-cu to the background only (`mac-cu --mode input=background`), so act does not use foreground. Tell the user what did not work in the background; the user can change the mode.")
    try call.checkActive()
    let client = call.client
    call.repeated = admission
    try guardDesktopAct(chain, session: session, owner: client)
    let foreground = asked || inputMode == "foreground" || chain != nil || (desktopHold?.owner === client && desktopHold?.popover != nil)
    let steps = modes()["show"] == "steps", pid = session.pid
    // Before the look at the front app, so that no switch is missed.
    let endWatch = foreground ? nil : MacDesktop.current.watchFront { backgroundFront.switched(to: $0, byPerson: $1) }
    let prior = foreground ? nil : backgroundFront.begin(pid, front: frontmostPID())
    var registered = !foreground
    defer { endWatch?(); if registered { backgroundFront.end(pid) } }
    let first = prior.flatMap(MacDesktop.current.app)
    // Companion `operating` around the whole act (geometry: the window get_app_state read). Ends on every path.
    let companion = client.services.companion.begin(.operating, avoid: session.stateWindow.flatMap(frame).map { [$0] } ?? [])
    var companionOutcome = CompanionOutcome.failed
    defer { client.services.companion.end(companion, outcome: companionOutcome) }
    let held = try foreground ? acquireDesktopFocus(session: session, call: call, chain: chain, action: actions.first, admission: admission) : nil
    var log: [String] = [], failed: String?, completed = 0, returned = false, failure = ToolError(""), failedChanged = false
    /// Something else than the action ended the focus. A failure of the action itself keeps its text, but after the
    /// person took over the caller must not go on.
    func stopped(by error: ToolError) {
        if failed == nil || call.list == .new && failure.reason == .targetChanged {
            (failure, failed) = (error, error.message)
        } else if call.list == .new, error.reason == .cancelled, failure.reason != .cancelled {
            (failure, failed) = (error, failed.map { $0 + " " + error.message })
        }
    }
    defer { call.closeInput(); if !returned, let held { closeDesktopFocus(held) } }
    if let held { try call.bind(.foreground(held)) } else { try call.bind(.background(pid)) }
    if let held {
        log.append("\(session.name) is in front for these actions.")
        if !held.inputTapActive {
            log.append(macConfiguration.inputMonitoringHelp)
        }
    }
    var advisoryRisks: [String] = []
    let shown = actions.filter { $0.str("type") != "wait" }; var number = 0
    // Raising the target counts as a change of its own, so the count starts here.
    let atStart = call.desktopEffects; var isFirstChange = false
    for action in actions {
        let type = action.str("type")
        if steps && type != "wait" { number += 1; showStep("\(number)/\(shown.count) " + stepText(action, session: session), goal: goal, pid: pid) }
        let shortcut = MenuShortcut(action, session: session, call: call)
        let risk = assessActionRisk(action, session: session, on: call.list, item: shortcut?.item)
        let mark = call.desktopEffects
        do {
            try held?.validate(); log.append(try run(action, session: session, call: call, shortcut: shortcut)); completed += 1
            if let held, held.id != nil, type != "wait" { held.renew() }
            MacDesktop.rest(["set_value", "type_text", "select_text"].contains(type ?? "") ? 250_000 : 60_000)
        } catch let e as ToolError {
            failed = e.message; failure = e; failedChanged = call.desktopEffects != mark; isFirstChange = mark == atStart
        }
        if let risk, failed == nil || failedChanged, !advisoryRisks.contains(risk) {
            advisoryRisks.append(risk); client.services.companion.update(companion, risk: .caution)
        }
        if failed != nil { break }
    }
    if steps { showStep(failed == nil ? "끝 · 동작 \(shown.count)개" : "멈춤 · 동작이 실패함", goal: goal, pid: pid) }
    call.closeInput()
    MacDesktop.rest(250_000)
    if !foreground, frontmostPID() == pid, let behind = backgroundFront.app(behind: pid), behind != pid {
        // macOS can report the app in front before the click that brought it there, or the person clicks only now.
        MacDesktop.rest(400_000)
    }
    var hasMoved = false
    if let held {
        var end = held.conclude(), isBack = true
        if case .moved = end {
            isBack = closeDesktopFocus(held)
            // The person came after the decision.
            if !isBack, let stop = held.stop { end = .stopped(stop) }
        }
        switch end {
        case .kept: break
        case .moved(let front):
            hasMoved = true
            // After the last action a window of the app is no error.
            if failed == nil { log.append(front + " Read it with get_app_state before the next action.") }
            else if failure.reason == .targetChanged { failed = front + " " + failure.message }
            if !isBack { log.append("Previous focus was not restored.") }
            if held.id != nil { log.append("The foreground chain ended.") }
        case .stopped(let error):
            // The person can turn out to be the reason why the target changed.
            stopped(by: error)
        }
        if !hasMoved, failed == nil, held.id == nil, held.statusItem != nil, let popover = statusPopover(in: statusItems(of: session)) {
            held.retainPopover(popover); log.append("The status popover stays in front for interaction.")
        } else if !hasMoved, failed != nil || held.id == nil, !closeDesktopFocus(held) {
            if call.list == .new, let stop = held.stop { stopped(by: stop) }
            log.append("Previous focus was not restored.")
        }
    } else if frontmostPID() == pid, let behind = backgroundFront.app(behind: pid), behind != pid,
              let previous = behind == prior ? first : MacDesktop.current.app(behind) {
        let name = previous.localizedName ?? "The previous app", back = restoreFrontApp(previous)
        log.append(back ? "\(name) is in front again." : "\(name) did not come back to the front.")
        if back && statusPopover(in: statusItems(of: session)) != nil && inputMode == "auto" {
            log.append("If the status popover closed, click the status item with foreground: true.")
        }
    }
    if registered { backgroundFront.end(pid); registered = false }
    var content: [[String: Any]]
    var captureID: String?
    // An answer that came too late can look like another error, such as a target that changed.
    if call.isCancelled() { stopped(by: ToolError("Desktop input cancelled.", reason: .cancelled)) }
    do {
        // Nobody waits for the answer of a cancelled call, and the read would hold the app for the next one.
        try axCheck(!call.isCancelled(), "the call was cancelled")
        content = try state(of: session, call: call, screenshot: screenshot, guides: guides, delta: !fullTree, commit: true)
        captureID = session.issuedCaptureID
    } catch {
        failed = failed ?? "Could not read the resulting state: \(error)"
        if let held { closeDesktopFocus(held) }
        content = [["type": "text", "text": "Inspect state before repeating any actions."]]
    }
    var details: [String: Any] = ["completed": completed]
    if !advisoryRisks.isEmpty { details["advisoryRisk"] = advisoryRisks }
    if let captureID { details["capture_id"] = captureID }
    if failed != nil {
        details["skipped"] = max(0, actions.count - completed - 1); if completed < actions.count { details["failedStep"] = completed + 1 }
        log.append("Completed \(completed) of \(actions.count) steps; inspect any partial effect before retrying.")
    }
    if let held, desktopHold === held, let id = held.id, let deadline = held.deadline {
        let rem = max(0, Double(deadline.uptimeNanoseconds) - Double(DispatchTime.now().uptimeNanoseconds)) / 1e9
        details["chain"] = id; details["expiresInSeconds"] = rem; log.append("Foreground chain: \(id); expires in \(Int(rem)) seconds.")
    }
    content[0]["text"] = (log + (failed.map { ["Stopped: \($0)"] } ?? [])).joined(separator: "\n") + "\n\n" + (content[0].str("text") ?? "")
    var result: [String: Any] = ["content": content, "structuredContent": details]
    if failed != nil { result["isError"] = true }; returned = true
    companionOutcome = failed == nil ? .completed : .failed
    if failure.reason.protected { client.services.companion.pulseProtected() }
    // The old list never says that an act was verified: a read of each value does not prove what the whole act was for.
    guard failed != nil else {
        let verified = call.list == .new && !shown.isEmpty && call.verifiedActions == shown.count
        return withEffect(result, verified ? .confirmed : .unverifiable, on: call.list)
    }
    let safe = failure.reason == .staleTarget && !foreground && admission == nil
    let app = session.app.bundleIdentifier ?? session.name
    let coords = actions.contains { ["click_at", "drag"].contains($0.str("type") ?? "") }
    return withRecovery(withEffect(result, call.effect(of: failure), on: call.list,
                                   next: safe ? .getAppState(app: app, screenshot: coords) : nil),
                        reason: failure.reason, keepsReason: hasMoved && failure.reason == .targetChanged || failure.isOnlyFocused && isFirstChange
                            || call.wasOnlyRaised(before: failure))
}

// MARK: - Bounded subprocess

struct ShellResult { let status: Int32, output: String }
func shell(_ path: String, _ arguments: [String], timeout: Double = 15) -> ShellResult {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = arguments
    p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return ShellResult(status: -1, output: "") }
    let timer = DispatchWorkItem {
        guard p.isRunning else { return }; p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
    let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); timer.cancel()
    let out = String(decoding: data, as: UTF8.self)
    return p.terminationReason == .uncaughtSignal ? ShellResult(status: -1, output: out + "\nStopped after \(Int(timeout)) seconds.")
                                                  : ShellResult(status: p.terminationStatus, output: out)
}
