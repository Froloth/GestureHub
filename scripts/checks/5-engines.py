from browser_order import ordered

ordered("BrowserKit/MCP.swift", "private func answer(", [
    "for turn in desktopTurns(", "context.take(turn,", "coordination.acquire(resource,", "tool.callApproved("])
ordered("BrowserKit/BrowserTool.swift", "func callApproved(", [
    "take(.appSection(", "enterSection(section)", "enterSection(owner)", "self.engine("])
ordered("BrowserKit/AppleEvents.swift", "private func recordingInput", [
    "enterSection(browserInputLock)", "defer { browserInputLock.unlock() }", "do { return try body() }"])
ordered("BrowserKit/DevTools.swift", "static func launch(home:", [
    "enterSection(browserInputLock)", "defer { browserInputLock.unlock() }", "take(.frontSection,", "checkConnected()", "var front = LaunchReturn", "process.run()", ".activate()"])
ordered("BrowserKit/DevTools.swift", "private func send(_ method:", [
    "caller.checkConnected()", "socket.send(", "caller.cancelled()"])
ordered("BrowserKit/AppleEventsInput.swift", "func post(_ event:", [
    "if !lifting { try DesktopInput.confirm() }", "guard preflight()", "guard let event", "postMacEvent(event, via: .hid, recorder: recorder)"])
ordered("BrowserKit/AppleEventsInput.swift", "guard CGGetDisplaysWithPoint(point", [
    "checkUncovered(", "DesktopInput.confirm()", "kAXFrontmostAttribute"])
ordered("HubDaemon/WebKitBackendRoute.swift", "func closeAll(seconds:", [
    "guard let current", "Thread.isMainThread", "MainActor.assumeIsolated", "MainHop.sync(seconds: seconds, owed: true)"])
ordered("BrowserKit/DevTools.swift", "func reset()", [
    "DevToolsChrome.adopt(home: home, attachSelected: false)", "chrome?.quit()"])
ordered("ABDaemon/SessionManager.swift", "public func closeIdle(", [
    "await control.lease(of: id).isHumanControlled", "current.queue === entry.queue", "current.lastUsed == entry.lastUsed",
    "guard !controlled else {", "sessions[id] = nil", "await retire(current)"])
ordered("ABWebKit/WebKitHost.swift", "public func take(_ name:", [
    "activationPolicy() == .prohibited", "setActivationPolicy(.accessory)"])
print("Checked engine section and input ordering with omitted operations")
