import ABClient
import ABCore
import ABSystem
import ABTUI
import Foundation
import Synchronization
import TerminalUI

extension TUISessionController {
    var isPortalAllowed: Bool {
        TUIPortalPolicy.isAllowed(environment: context.environment)
    }

    func togglePortal(on _: WorkLink?) async {
        if await closePortal() {
            store.commit { $0.status = "closed page window" }
        } else if !isPortalAllowed {
            store.commit { $0.status = "page window unavailable here · press p for pixel view" }
        } else {
            launchPortal(forCaptcha: false)
        }
    }

    func openPortalForCaptcha(on _: WorkLink?) {
        launchPortal(forCaptcha: true)
    }

    private func launchPortal(forCaptcha: Bool) {
        guard !Task.isCancelled, store.state.lease.isHeldHere else { return }
        guard let executable = CurrentProcess.executablePath() else {
            portalFailed("cannot locate browserctl", forCaptcha: forCaptcha)
            return
        }
        let request = SpawnRequest(
            executable: executable,
            arguments: (context.client.configuration.hosted ? ["--as", "browserctl"] : [])
                + ["portal", "--session", session.rawValue, "--owner", owner.ownerToken, "--with-parent"],
            // The child finds the terminal of the person at its input, and so it knows who asks.
            environment: context.environment,
            descriptorMap: [DescriptorMapping(parent: STDIN_FILENO, child: STDIN_FILENO)],
            outputPath: nil, detachment: .processGroup)
        do {
            try portalPID.withLock { active in
                if let pid = active, Self.reap(pid) == nil { return }
                active = nil
                let pid = try ProcessSpawner.spawn(request)
                active = pid
                store.commit { $0.status = "opened page window · w closes" }
                let deadline = ContinuousClock.now + .seconds(1)
                Task.detached { await self.monitorPortal(pid, startup: deadline, forCaptcha: forCaptcha) }
            }
        } catch {
            portalFailed(TUIText.sanitized(String(describing: error)), forCaptcha: forCaptcha)
        }
    }

    /// Only the owner of the recorded PID may reap it. An intentional close takes ownership
    /// away from the monitor before signalling, so it cannot trigger a startup fallback.
    private func monitorPortal(_ pid: Int32, startup: ContinuousClock.Instant, forCaptcha: Bool) async {
        var starting = true
        while portalPID.withLock({ active in
            guard active == pid else { return false }
            guard let status = Self.reap(pid) else { return true }
            active = nil
            if status != 0 {
                portalFailed("child exited", forCaptcha: forCaptcha && starting)
            } else {
                store.commit { $0.status = "closed page window" }
            }
            return false
        }) {
            // Include the final interval that straddles the one-second deadline.
            starting = ContinuousClock.now < startup
            try? await Task.sleep(for: starting ? .milliseconds(25) : .milliseconds(300))
        }
    }

    private func portalFailed(_ reason: String, forCaptcha: Bool) {
        let message = "page window failed: " + reason
        if forCaptcha {
            showPixelView(status: message + " · switched to pixel view")
        } else {
            store.commit { $0.status = message + " · press p for pixel view" }
        }
    }

    func showPixelView(status: String? = nil) {
        store.commit { state in
            guard state.lease.isHeldHere, state.mode != .pixel else { return }
            state.lastTextMode = state.mode
            state.mode = .pixel
            if let status { state.status = status }
        }
        pixelSignal.yield()
    }

    @discardableResult
    func closePortal() async -> Bool {
        let child = portalPID.withLock { active in
            defer { active = nil }
            return active
        }
        guard let pid = child, Self.reap(pid) == nil else { return false }
        kill(pid, SIGTERM)
        let deadline = ContinuousClock.now + .milliseconds(300)
        while ContinuousClock.now < deadline {
            if Self.reap(pid) != nil { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        if Self.reap(pid) == nil {
            kill(pid, SIGKILL)
            _ = Self.reap(pid, options: 0)
        }
        return true
    }

    /// Nil while running. Never signal a PID that is no longer our child.
    private static func reap(_ pid: Int32, options: Int32 = WNOHANG) -> Int32? {
        var status: Int32 = 0
        var result: Int32
        repeat {
            result = waitpid(pid, &status, options)
        } while result == -1 && errno == EINTR
        return result == 0 ? nil : status
    }
}
