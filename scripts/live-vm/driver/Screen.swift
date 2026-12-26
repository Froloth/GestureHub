import AppKit
import ApplicationServices

// Reads of the screen that do not use the product under test: AX of panels, and the window list.

func axValue(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func axString(_ element: AXUIElement, _ name: String) -> String { axValue(element, name) as? String ?? "" }

func axFrame(_ element: AXUIElement) -> CGRect? {
    guard let position = axValue(element, kAXPositionAttribute), let size = axValue(element, kAXSizeAttribute) else { return nil }
    var origin = CGPoint.zero, extent = CGSize.zero
    AXValueGetValue(position as! AXValue, .cgPoint, &origin)
    AXValueGetValue(size as! AXValue, .cgSize, &extent)
    return CGRect(origin: origin, size: extent)
}

func axFind(_ element: AXUIElement, depth: Int = 0, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
    if match(element) { return element }
    guard depth < 30 else { return nil }
    for child in axValue(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        if let found = axFind(child, depth: depth + 1, match) { return found }
    }
    return nil
}

/// Center of the first control of `pid` with one of these titles or accessibility labels.
func controlCenter(_ pid: pid_t, _ labels: [String], roles: [String] = []) -> CGPoint? {
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 2)
    let windows = axValue(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
    for window in windows {
        let found = axFind(window) { element in
            // A pop-up button of SwiftUI has no title: its value is what it shows.
            (roles.isEmpty || roles.contains(axString(element, kAXRoleAttribute)))
                && (labels.contains(axString(element, kAXTitleAttribute)) || labels.contains(axString(element, kAXDescriptionAttribute))
                    || axString(element, kAXRoleAttribute) == "AXPopUpButton" && labels.contains(axString(element, kAXValueAttribute)))
        }
        if let found, let frame = axFrame(found) { return CGPoint(x: frame.midX, y: frame.midY) }
    }
    return nil
}

/// Center of a text of the window of `pid` that holds `button`: a place in a panel that answers nothing.
func textCenter(_ pid: pid_t, besides button: CGPoint) -> CGPoint? {
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 2)
    for window in axValue(application, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
        guard axFrame(window)?.contains(button) == true else { continue }
        let text = axFind(window) { axString($0, kAXRoleAttribute) == "AXStaticText" && !axString($0, kAXValueAttribute).isEmpty }
        if let text, let frame = axFrame(text) { return CGPoint(x: frame.midX, y: frame.midY) }
    }
    return nil
}

private final class FocusTrail: @unchecked Sendable { var entries: [String] = [] }

/// The apps that had the keyboard focus while `body` ran, in order. An app that is not part of the check,
/// such as a system notice, points at the guest; only the apps of the check point at the code.
func focusTrail<T>(while body: () -> T) -> (T, String) {
    let trail = FocusTrail(), stop = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0), start = Date()
    Thread.detachNewThread {
        var last: pid_t = 0
        repeat {
            var pid: pid_t = 0
            if let app = axValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute),
               AXUIElementGetPid(app as! AXUIElement, &pid) == .success, pid != last {
                last = pid
                let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
                trail.entries.append("\(Int(Date().timeIntervalSince(start) * 1000))ms \(name) (\(pid))")
            }
        } while stop.wait(timeout: .now() + .milliseconds(100)) == .timedOut
        done.signal()
    }
    let value = body()
    stop.signal()
    done.wait()
    return (value, trail.entries.suffix(9).joined(separator: " > "))
}

private final class Seen: @unchecked Sendable { var windows = Set<String>() }

/// Ordinary windows of `owner` that were on screen at any moment while `body` ran, so that a flash is seen.
func ordinaryWindows<T>(of owner: String, while body: () -> T) -> (T, [String]) {
    let seen = Seen(), stop = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        repeat {
            for window in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            where window[kCGWindowOwnerName as String] as? String == owner && window[kCGWindowLayer as String] as? Int == 0 {
                let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
                seen.windows.insert("\(Int(bounds["Width"] ?? 0))x\(Int(bounds["Height"] ?? 0))")
            }
        } while stop.wait(timeout: .now() + .milliseconds(20)) == .timedOut
        done.signal()
    }
    let value = body()
    stop.signal()
    done.wait()
    return (value, seen.windows.sorted())
}

struct Panel {
    let pid: pid_t, allow: CGPoint, deny: CGPoint, always: CGPoint, text: CGPoint
}

extension World {
    /// The approval panel of the product, when one is up.
    func panel() -> Panel? {
        // The approval child of mac-cu 3.3.0 answers no AX request, so its window bounds give the buttons.
        for proc in toolProcesses("--approve ") {
            if let panel = alertPanel(proc.pid) { return panel }
        }
        for proc in toolProcesses() where !proc.command.contains("--approve ") {
            guard let allow = controlCenter(proc.pid, ["Allow", "허용"], roles: ["AXButton"]),
                  let deny = controlCenter(proc.pid, ["Don’t Allow", "Don't Allow", "허용 안 함"], roles: ["AXButton"]) else { continue }
            let always = controlCenter(proc.pid, ["Always Allow", "항상 허용"], roles: ["AXButton"]) ?? allow
            let text = textCenter(proc.pid, besides: allow) ?? CGPoint(x: allow.x, y: allow.y - 80)
            return Panel(pid: proc.pid, allow: allow, deny: deny, always: always, text: text)
        }
        return nil
    }

    /// Buttons of a three-button NSAlert of macOS 27: a 410 point window with the buttons above its lower edge.
    private func alertPanel(_ pid: pid_t) -> Panel? {
        for window in windows() where window[kCGWindowOwnerPID as String] as? pid_t == pid {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width == 410 else { continue }
            func button(_ above: CGFloat) -> CGPoint { CGPoint(x: frame.midX, y: frame.maxY - above) }
            return Panel(pid: pid, allow: button(138), deny: button(172), always: button(104), text: button(220))
        }
        return nil
    }

    /// The periodic screen capture panel of macOS, for the VM tools or the product, covers the middle of the screen.
    func clearPrompt() throws {
        let owners = windows().filter { $0[kCGWindowOwnerName as String] as? String == "UserNotificationCenter" }
        guard let pid = owners.first?[kCGWindowOwnerPID as String] as? pid_t else { return }
        let application = AXUIElementCreateApplication(pid)
        let capture = (axValue(application, kAXWindowsAttribute) as? [AXUIElement] ?? []).contains { window in
            axFind(window) { axString($0, kAXValueAttribute).contains("private window picker") } != nil
        }
        guard capture, let allow = controlCenter(pid, ["Allow", "허용"], roles: ["AXButton"]) else {
            throw Failure("a system prompt is open in the guest; answer it in the VM window")
        }
        note("allowing the screen capture panel")
        try person("click", ["x": Int(allow.x), "y": Int(allow.y)])
        pause(1)
    }

    func waitPanel(_ timeout: Double = 10) -> Panel? {
        var found: Panel?
        waitUntil(timeout) {
            found = panel()
            return found != nil
        }
        if found != nil { pause(0.7) }
        return found.flatMap { _ in panel() }
    }

    func windows(onScreenOnly: Bool = true) -> [JSON] {
        let options: CGWindowListOption = onScreenOnly ? [.optionOnScreenOnly] : [.optionAll]
        return CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [JSON] ?? []
    }

    func windowsOnScreen(of pid: pid_t) -> Int {
        windows().filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }.count
    }

    /// Frames of the product's windows on the current Space, at every level.
    func productFrames() -> [CGRect] {
        let pids = Set(toolProcesses().map(\.pid))
        return windows().compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  window[kCGWindowAlpha as String] as? Double ?? 0 > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
    }

    /// Every window of the product with its level and whether it is on screen, for the evidence of a hidden panel.
    func windowReport() -> String {
        let pids = Set(toolProcesses().map(\.pid))
        return windows(onScreenOnly: false).compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 40, frame.height > 40 else { return nil }
            return "layer \(window[kCGWindowLayer as String] as? Int ?? 0) \(Int(frame.width))x\(Int(frame.height)) "
                + (window[kCGWindowIsOnscreen as String] as? Bool == true ? "on screen" : "off screen")
        }.joined(separator: ", ")
    }

    /// The permission guide is a 400 by 96 panel.
    func guideFrame() -> CGRect? { productFrames().first { $0.width == 400 && $0.height == 96 } }

    /// Products processes that have a Dock icon.
    func dockIcons() -> [String] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && ($0.executableURL?.path.hasPrefix(config.bundle) ?? false) }
            .map { "\($0.localizedName ?? "?") (\($0.processIdentifier))" }
    }
}

/// Presses the status item of an app and then the menu items of `path`, and says what the menu holds.
func pressStatusMenu(_ bundle: String, _ path: [String]) {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier else {
        return note("\(bundle) does not run")
    }
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 5)
    guard let bar = axValue(application, "AXExtrasMenuBar"),
          let status = (axValue(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.first else {
        return note("no status item")
    }
    note("status item at \(axFrame(status).map { "\($0)" } ?? "?")")
    AXUIElementPerformAction(status, kAXPressAction as CFString)
    pause(1)
    var menu = status
    for title in path {
        guard let item = axFind(menu, { axString($0, kAXRoleAttribute) == "AXMenuItem" && axString($0, kAXTitleAttribute) == title }) else {
            return note("no item \(title)")
        }
        AXUIElementPerformAction(item, kAXPressAction as CFString)
        pause(1)
        menu = item
    }
    func titles(_ element: AXUIElement, _ depth: Int) {
        if axString(element, kAXRoleAttribute) == "AXMenuItem" {
            note(String(repeating: "  ", count: depth / 2) + (axString(element, kAXTitleAttribute).isEmpty ? "-" : axString(element, kAXTitleAttribute)))
        }
        guard depth < 8 else { return }
        for child in axValue(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { titles(child, depth + 1) }
    }
    if path.isEmpty { titles(status, 0) }
}

/// Every text that the app gives to Accessibility, in its menus and windows, and those of them that hold Hangul.
func koreanTexts(_ bundle: String) {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier else {
        return note("\(bundle) does not run")
    }
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 5)
    var scanned = 0, found = Set<String>(), titles: [String] = []
    func walk(_ element: AXUIElement, _ depth: Int) {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute, "AXPlaceholderValue"] {
            let text = axString(element, name)
            guard !text.isEmpty else { continue }
            scanned += 1
            if text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
                found.insert(text)
            }
        }
        guard depth < 30 else { return }
        for child in axValue(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
    }
    walk(application, 0)
    for window in axValue(application, kAXWindowsAttribute) as? [AXUIElement] ?? [] { titles.append(axString(window, kAXTitleAttribute)) }
    for name in ["AXExtrasMenuBar", kAXMenuBarAttribute] {
        if let bar = axValue(application, name) { walk(bar as! AXUIElement, 0) }
    }
    note("windows \(titles); texts \(scanned); with Hangul \(found.count): \(found.sorted())")
}
