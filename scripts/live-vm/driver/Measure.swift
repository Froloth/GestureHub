import AppKit
import ApplicationServices

// Reads for the checks that are not steps: who has the focus, which windows show, how fast the product starts.

private func focusedApplication() -> (pid: pid_t, window: String) {
    var pid: pid_t = 0
    guard let app = axValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute),
          AXUIElementGetPid(app as! AXUIElement, &pid) == .success else { return (0, "") }
    guard let window = axValue(app as! AXUIElement, kAXFocusedWindowAttribute) else { return (pid, "") }
    return (pid, axString(window as! AXUIElement, kAXTitleAttribute))
}

private func appName(_ pid: pid_t) -> String {
    NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
}

/// Normal windows on screen, the front one first. A window can be in front of the focused one without the focus.
private func windowsOnScreen() -> [String] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    return (list as? [[String: Any]] ?? []).compactMap { window in
        guard window[kCGWindowLayer as String] as? Int == 0 else { return nil }
        return "\(window[kCGWindowOwnerName as String] as? String ?? "?"):\(window[kCGWindowName as String] as? String ?? "")"
    }
}

private func dockApplications() -> [String] {
    NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
}

/// One line for each sample: the active application, its key window, the window on top.
func sampleFocus(count: Int, interval: Int) {
    let start = Date()
    for _ in 0..<count {
        let focus = focusedApplication()
        print("t=\(Int(Date().timeIntervalSince(start) * 1000))ms active=\(appName(focus.pid))(\(focus.pid)) "
              + "key=\"\(focus.window)\" top=\"\(windowsOnScreen().first ?? "")\"")
        fflush(stdout)
        usleep(useconds_t(interval * 1000))
    }
}

func printWindows() {
    let focus = focusedApplication()
    print("active=\(appName(focus.pid)) key=\"\(focus.window)\"")
    print("windows=\(windowsOnScreen())")
    print("dock=\(dockApplications())")
    let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in list {
        let owner = window[kCGWindowOwnerName as String] as? String ?? ""
        guard ["GestureHub", "mac-cu", "KitX", "KitY"].contains(owner),
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 40, frame.height > 40 else { continue }
        print("window owner=\(owner) layer=\(window[kCGWindowLayer as String] as? Int ?? 0) "
              + "onScreen=\(window[kCGWindowIsOnscreen as String] as? Bool ?? false) "
              + "alpha=\(window[kCGWindowAlpha as String] as? Double ?? 0) "
              + "frame=\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))")
    }
}

/// Milliseconds from the start of a new client to its answer to `tools/list`, or nil after 10 seconds.
private func startupTime(_ tool: String) -> Double? {
    let process = Process(), input = Pipe(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let lines = #"""
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"live-kit-start","version":"1"}}}
    {"jsonrpc":"2.0","method":"notifications/initialized"}
    {"jsonrpc":"2.0","id":2,"method":"tools/list"}

    """#
    let start = DispatchTime.now()
    guard (try? process.run()) != nil else { return nil }
    defer {
        try? input.fileHandleForWriting.close()
        if !waitUntil(3, { !process.isRunning }) { kill(process.processIdentifier, SIGKILL) }
    }
    try? input.fileHandleForWriting.write(contentsOf: Data(lines.utf8))
    var answer = Data()
    var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
    while DispatchTime.now() < start + 10 {
        guard poll(&descriptor, 1, 100) > 0 else { continue }
        let data = output.fileHandleForReading.availableData
        guard !data.isEmpty else { return nil }
        answer.append(data)
        let complete = answer.split(separator: 10, omittingEmptySubsequences: false).dropLast()
        for line in complete {
            let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
            if message?["id"] as? Int == 2 {
                return Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
            }
        }
    }
    return nil
}

func measureStartup(_ tool: String, count: Int) {
    let times = (0..<count).compactMap { _ -> Double? in
        defer { pause(1) }
        return startupTime(tool)
    }
    let sorted = times.sorted()
    let median = sorted.isEmpty ? -1 : sorted[sorted.count / 2]
    print("startup_ms=\(times.map { (($0 * 10).rounded()) / 10 }) median=\((median * 10).rounded() / 10) of \(times.count)/\(count)")
}
