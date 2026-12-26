import AppKit
#if canImport(HubApproval)
import HubApproval
#endif
#if canImport(HubCore)
import HubCore
#endif

struct SettingsActivation {
    private static let settings = "com.apple.systempreferences"
    var waitForActivation: (DispatchSemaphore) -> Void = { _ = $0.wait(timeout: .now() + Double(MacLimits.settingsSeconds)) }
    var front = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == SettingsActivation.settings }
    var observe: (@escaping () -> Void) -> () -> Void = { ready in
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                       object: nil, queue: nil) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == SettingsActivation.settings { ready() }
        }
        return { center.removeObserver(token) }
    }

    func wait(_ call: MacCall?) {
        guard let call, !call.isCancelled() else { return }
        let ready = DispatchSemaphore(value: 0)
        let remove = observe { ready.signal() }
        defer { remove() }
        // act closes its input before reading the final screenshot. Its cancellation token
        // is already spent, but the request can still be cancelled during the guide.
        let waiter = MacCall(call.client, isCancelled: call.isCancelled)
        defer { waiter.closeInput() }
        waiter.approvalCancellation.setHandler { ready.signal() }
        // Subscribe first, then look for a switch which already happened while opening the guide.
        if !front() { waitForActivation(ready) }
    }
}

func requestScreenRecording(call: MacCall? = nil, settings: SettingsActivation = SettingsActivation(),
                            guide: @escaping () -> Void = { showPermissionGuide(.screenRecording) },
                            request: (() -> Void) -> Bool = { PermissionGate.shared.screenRecording(guide: $0) }) -> Bool {
    if let call, call.isCancelled() || call.turn?.reserveScreenPrompt() == false { return false }
    return request {
        guide()
        settings.wait(call)
    }
}

struct PermissionRequests {
    var current = { (PermissionGate.shared.accessibilityGranted, PermissionGate.shared.screenRecordingGranted) }
    /// macOS and the guide ask once for each permission while the program runs.
    var asked = { (PermissionGate.shared.count(.accessibility) > 0, PermissionGate.shared.count(.screenRecording) > 0) }
    var accessibility = requestAccessibility
    var screen: (MacCall) -> Bool = { requestScreenRecording(call: $0) }

    /// Serialized with other requests of this connection. A pending script still owns its grants.
    func reply(_ client: AgentSession, coordinator: CoordinationCoordinator = coordination,
               waitSeconds: Double = 15) -> [String: Any] {
        let call = MacCall(client), before = asked()
        defer { call.closeInput() }
        func status(_ permissions: (Bool, Bool), skipped: String? = nil) -> [String: Any] {
            self.status(permissions, asked: before, skipped: skipped)
        }
        let holder = client.coordinationHolder(tool: "permissions")
        guard client.pendingTurn == nil, !call.isCancelled() else {
            return status(current(), skipped: "The previous browser request is still finishing or this request was cancelled.")
        }
        let acquire = !coordinator.hasBackgroundGrant(holder.sessionID)
        if acquire {
            let outcome = coordinator.beginBackground(holder, waitSeconds: waitSeconds, isCancelled: call.isCancelled)
            guard case .acquired = outcome else {
                return status(current(), skipped: "Desktop focus is busy or this request was cancelled.")
            }
        }
        defer { if acquire { coordinator.endBackground(holder.sessionID) } }
        guard !call.isCancelled() else { return status(current()) }
        let ax = accessibility()
        guard !call.isCancelled() else { return status(current()) }
        return status((ax, screen(call)))
    }

    private func status(_ permissions: (Bool, Bool), asked: (Bool, Bool), skipped: String?) -> [String: Any] {
        let (ax, sr) = permissions
        // Only a missing permission needs the configuration.
        let text = skipped.map { "No settings were opened. " + $0 } ??
            ((ax ? "The accessibility API is allowed." : asked.0 ? macConfiguration.accessibilityAsked : accessibilityHelp) + "\n"
                + (sr ? "Screen Recording is allowed." : asked.1 ? macConfiguration.screenRecordingAsked : screenRecordingHelp))
        return ["mac-cu": "permissions", "accessibility": ax, "screenRecording": sr, "text": text]
    }
}
