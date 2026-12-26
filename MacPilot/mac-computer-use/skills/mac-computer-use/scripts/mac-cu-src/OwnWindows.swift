import AppKit

extension MacConfiguration {
    var ownWindowRefusal: String {
        let suffix = hosted ? "" : " (it would stop mac-cu)"
        return "act does not operate \(displayName)'s own windows\(suffix)."
    }

    func isOwnTarget(_ raw: String) -> Bool {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return false }
        if key.hasSuffix(".app") { key.removeLast(4) }
        let names = [displayName, identifier, application.deletingPathExtension().lastPathComponent,
                     executable.lastPathComponent]
        if names.contains(where: { $0.lowercased() == key }) { return true }
        let bundle = gestureHubBundleID.lowercased()
        return hosted && ["gesturehub.dev", bundle, bundle + ".dev"].contains(key)
    }

    func ownsProcess(_ pid: pid_t, path: (pid_t) -> String? = executablePath) -> Bool {
        if pid == getpid() { return true }
        // Standalone approval runs another instance of this same executable.
        guard !hosted, pid > 0, let other = path(pid) else { return false }
        return other == executable.resolvingSymlinksInPath().path
    }

    func checkExternal(_ tool: String, name: String, bundle: String? = nil, pid: pid_t? = nil) throws {
        guard tool == "act" || tool == "browser" else { return }
        if isOwnTarget(name) || bundle.map(isOwnTarget) == true || pid.map({ ownsProcess($0) }) == true {
            let message = tool == "act" ? ownWindowRefusal : "\(tool) cannot access \(displayName)'s own windows."
            throw ToolError(message, reason: hosted || tool == "browser" ? .protectedSurface : .unknown)
        }
    }

    func checkToolTarget(_ tool: String, args: [String: Any]) throws {
        let name = args.str(tool == "browser" ? "browser" : "app") ?? ""
        try checkExternal(tool, name: name)
    }
}

/// Only an interactive window of ours ahead of the intended target changes a background
/// hit. A foreign overlay cannot receive a PID-directed event and must not hide our panel.
func hitsOwnWindow(_ point: CGPoint, over target: pid_t, windows: [[String: Any]],
                   clickThrough: Set<Int>, owns: (pid_t) -> Bool) -> Bool {
    for info in windows {
        guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: bounds)?.contains(point) == true,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t else { continue }
        if pid == target { return false }
        guard owns(pid) else { continue }
        if let number = info[kCGWindowNumber as String] as? Int, clickThrough.contains(number) { continue }
        return true
    }
    return false
}

/// Waits for the main thread.
func clickThroughWindows() -> Set<Int> {
    onMain { Set(NSApp?.windows.filter { $0.ignoresMouseEvents }.map(\.windowNumber) ?? []) }
}

func protectedWindowName(_ point: CGPoint, over target: pid_t, clickThrough: Set<Int>) -> String? {
    let config = macConfiguration
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return hitsOwnWindow(point, over: target, windows: windows, clickThrough: clickThrough,
                         owns: { config.ownsProcess($0) }) ? config.displayName : nil
}

/// An AX request addressed to the host would itself need the main run loop.
/// Keep a weak reference to the actual window instead. Never reopen a window the user closed.
final class HostFocus {
    private weak var original: NSWindow?
    private let hadWindow: Bool

    private init(window: NSWindow?) {
        original = window
        hadWindow = window != nil
    }

    static func capture(_ pid: pid_t?) -> HostFocus? {
        guard pid == getpid() else { return nil }
        return onMain { HostFocus(window: NSApp?.keyWindow ?? NSApp?.mainWindow) }
    }

    static func mayRestore(hadWindow: Bool, visible: Bool, changed: Bool) -> Bool {
        !changed && (!hadWindow || visible)
    }

    func restore(from pid: pid_t) -> Bool {
        let sent = onMain {
            let other = NSApp?.keyWindow ?? NSApp?.mainWindow
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  Self.mayRestore(hadWindow: hadWindow, visible: original?.isVisible == true,
                                  changed: other != nil && other !== original) else { return false }
            NSApp.activate()
            original?.makeKeyAndOrderFront(nil)
            return true
        }
        guard sent else { return false }
        for _ in 0..<10 {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if front == getpid() { return onMain { !hadWindow || original?.isKeyWindow == true } }
            if front != pid { break }
            usleep(20_000)
        }
        return false
    }
}
