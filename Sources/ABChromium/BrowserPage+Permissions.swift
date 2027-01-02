internal import ABCDP
public import ABCore
internal import Foundation

/// Scoped browser permissions, geolocation overrides, and clipboard read/write through CDP.
extension BrowserPage {
    public static let allowedPermissions: Set<String> = [
        "geolocation", "notifications", "midi", "midiSysex", "durableStorage",
        "audioCapture", "videoCapture", "clipboardReadWrite", "clipboardSanitizedWrite",
        "sensors", "idleDetection", "wakeLockScreen", "wakeLockSystem"
    ]

    public func grantPermissions(
        _ permissions: [String],
        origin: String?,
        policy: PolicyEngine
    ) async throws(ABError) -> (origin: String, permissions: [String]) {
        try await ensureAttached()
        guard !permissions.isEmpty else {
            throw ABError(.invalidArguments, "permissions list must not be empty")
        }
        for permission in permissions where !Self.allowedPermissions.contains(permission) {
            throw ABError(
                .invalidArguments, "unsupported permission name",
                hint: "use standard CDP PermissionType values such as geolocation, notifications, clipboardReadWrite")
        }
        let targetOrigin = try resolveHTTPOrigin(origin)
        try policy.checkNavigation(to: targetOrigin)
        CommandDispatch.current?.record()
        _ = try await send(
            "Browser.grantPermissions",
            params: [
                "origin": .string(targetOrigin),
                "permissions": .array(permissions.map(JSONValue.string))
            ])
        return (targetOrigin, permissions)
    }

    public func resetPermissions() async throws(ABError) {
        try await ensureAttached()
        CommandDispatch.current?.record()
        _ = try await send("Browser.resetPermissions")
        _ = try? await send("Emulation.clearGeolocationOverride", sessionID: mainSessionID)
    }

    public func setGeolocation(latitude: Double, longitude: Double, accuracy: Double) async throws(ABError) {
        try await ensureAttached()
        guard (-90.0...90.0).contains(latitude), latitude.isFinite else {
            throw ABError(.invalidArguments, "latitude must be between -90 and 90 degrees")
        }
        guard (-180.0...180.0).contains(longitude), longitude.isFinite else {
            throw ABError(.invalidArguments, "longitude must be between -180 and 180 degrees")
        }
        guard accuracy >= 0, accuracy.isFinite else {
            throw ABError(.invalidArguments, "accuracy must be non-negative meters")
        }
        CommandDispatch.current?.record()
        _ = try await send(
            "Emulation.setGeolocationOverride",
            params: [
                "latitude": .number(latitude),
                "longitude": .number(longitude),
                "accuracy": .number(accuracy)
            ],
            sessionID: mainSessionID)
    }

    public func clearGeolocation() async throws(ABError) {
        try await ensureAttached()
        CommandDispatch.current?.record()
        _ = try await send("Emulation.clearGeolocationOverride", sessionID: mainSessionID)
    }

    public func readClipboard(policy: PolicyEngine) async throws(ABError) -> (origin: String, text: String) {
        try await ensureAttached()
        let origin = try resolveHTTPOrigin(nil)
        try policy.checkNavigation(to: origin)
        await setClipboardPermissions(origin: origin, setting: "granted")
        let script = """
            (async () => {
              if (navigator.clipboard && navigator.clipboard.readText) {
                try { return { text: await navigator.clipboard.readText() }; }
                catch (e) { return { error: String(e && e.message || e) }; }
              }
              return { error: 'clipboard API unavailable' };
            })()
            """
        let response: JSONValue
        do throws(ABError) {
            response = try await evaluateInMainFrame(
                script, awaitPromise: true, deadline: clock.now + .seconds(5), what: "clipboard read")
        } catch {
            await setClipboardPermissions(origin: origin, setting: "prompt")
            throw error
        }
        await setClipboardPermissions(origin: origin, setting: "prompt")
        guard let result = response["result"]?["value"] else {
            throw ABError(.actionFailed, "clipboard read returned no value")
        }
        if let err = result["error"]?.stringValue {
            throw ABError(.actionFailed, "clipboard read failed: \(err)")
        }
        return (origin, result["text"]?.stringValue ?? "")
    }

    public func writeClipboard(_ text: String, policy: PolicyEngine) async throws(ABError) -> String {
        try await ensureAttached()
        let origin = try resolveHTTPOrigin(nil)
        try policy.checkNavigation(to: origin)
        await setClipboardPermissions(origin: origin, setting: "granted")
        let encoded = PageInspector.jsString(text)
        let script = """
            (async () => {
              const value = \(encoded);
              if (navigator.clipboard && navigator.clipboard.writeText) {
                try { await navigator.clipboard.writeText(value); return { ok: true }; }
                catch (_) {}
              }
              const ta = document.createElement('textarea');
              ta.value = value;
              ta.style.position = 'fixed';
              ta.style.left = '-9999px';
              document.body.appendChild(ta);
              ta.select();
              const ok = document.execCommand('copy');
              ta.remove();
              return ok ? { ok: true } : { error: 'execCommand copy failed' };
            })()
            """
        CommandDispatch.current?.record()
        let response: JSONValue
        do throws(ABError) {
            response = try await evaluateInMainFrame(
                script, awaitPromise: true, deadline: clock.now + .seconds(5), what: "clipboard write")
        } catch {
            await setClipboardPermissions(origin: origin, setting: "prompt")
            throw error
        }
        await setClipboardPermissions(origin: origin, setting: "prompt")
        if let err = response["result"]?["value"]?["error"]?.stringValue {
            throw ABError(.actionFailed, "clipboard write failed: \(err)")
        }
        return origin
    }

    private func setClipboardPermissions(origin: String, setting: String) async {
        for name in ["clipboard-read", "clipboard-write", "clipboard-sanitized-write"] {
            _ = try? await send(
                "Browser.setPermission",
                params: [
                    "origin": .string(origin),
                    "permission": .object(["name": .string(name)]),
                    "setting": .string(setting)
                ])
        }
    }

    private func resolveHTTPOrigin(_ explicit: String?) throws(ABError) -> String {
        let raw = explicit ?? currentURL
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else {
            throw ABError(
                .invalidArguments, "an http or https origin is required",
                hint: "open an http/https page first or pass origin explicitly")
        }
        let port = components.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }
}
