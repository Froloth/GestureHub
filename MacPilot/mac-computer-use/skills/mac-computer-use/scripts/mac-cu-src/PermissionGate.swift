import ApplicationServices
import Foundation
import os

/// Counts potential prompts, including the Apple Event which may trigger Automation for this browser.
/// Testing a grant never reserves or increments a prompt.
public final class PermissionGate: Sendable {
    public enum Kind: Hashable, Sendable {
        case accessibility
        case screenRecording
        case capture
        case automation(String)
        case inputMonitoring
        case approval
    }

    public static let shared = PermissionGate()
    private let calls = OSAllocatedUnfairLock(initialState: [Kind: Int]())

    public init() {}

    public var promptCount: Int { calls.withLock { $0.values.reduce(0, +) } }

    public func count(_ kind: Kind) -> Int { calls.withLock { $0[kind, default: 0] } }

    public func perform<Result>(_ kind: Kind, _ action: () throws -> Result) rethrows -> Result {
        calls.withLock { $0[kind, default: 0] += 1 }
        return try action()
    }

    public func requestOnce(_ kind: Kind, granted: () -> Bool, ask: () -> Void) -> Bool {
        if granted() { return true }
        let reserved = calls.withLock { counts in
            guard counts[kind] == nil else { return false }
            counts[kind] = 1
            return true
        }
        if reserved { ask() }
        return false
    }

    public func automationStatus(_ bundleID: String) -> Int32 {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID.lowercased())
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
    }

    public var accessibilityGranted: Bool { AXIsProcessTrusted() }
    public var screenRecordingGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// The three requests below are for a click of the person: they may ask again. They count like every prompt, so
    /// that the call of an agent does not repeat the question.
    public func requestAccessibility(promptKey: String) {
        perform(.accessibility) { _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary) }
    }

    public func requestScreenRecording() {
        perform(.screenRecording) { _ = CGRequestScreenCaptureAccess() }
    }

    /// The browser must run. Blocks until the person answers the question of macOS: never on the main thread.
    public func requestAutomation(_ bundleID: String) -> Int32 {
        perform(.automation(bundleID.lowercased())) {
            let target = NSAppleEventDescriptor(bundleIdentifier: bundleID.lowercased())
            return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
        }
    }

    // ApplicationServices imports the prompt key as a mutable C global. Accept its value from the host.
    public func accessibility(promptKey: String, guide: () -> Void) -> Bool {
        requestOnce(.accessibility, granted: { accessibilityGranted }, ask: {
            _ = AXIsProcessTrustedWithOptions(
                [promptKey: true] as CFDictionary
            )
            guide()
        })
    }

    public func screenRecording(guide: () -> Void) -> Bool {
        requestOnce(.screenRecording, granted: { screenRecordingGranted }, ask: {
            _ = CGRequestScreenCaptureAccess()
            guide()
        })
    }
}
