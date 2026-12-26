internal import ABCDP
internal import ABCore

/// The owner of a press. Whoever sends a button or a key down also sends it up, exactly once: also when the answer of
/// the press is lost, a step after it fails or the caller leaves. The page, its session and the method stay the same.
extension BrowserPage {
    /// Sends `down`, runs `body` while it is held, and sends `up`. When something stops this in between, the release
    /// goes out before the error does. `up` is asked at the moment of the release.
    func holding(
        _ method: String, down: JSONValue, up: () -> JSONValue, sessionID: String,
        deadline: ContinuousClock.Instant? = nil, while body: () async throws(ABError) -> Void = {}
    ) async throws(ABError) {
        let press = ActionDispatch(), release = ActionDispatch()
        do throws(ABError) {
            try await sendInput(method, down, sessionID: sessionID, deadline: deadline, dispatch: press)
            try await body()
            try CallerConnection.check()
            try await sendInput(method, up(), sessionID: sessionID, deadline: deadline, dispatch: release)
        } catch {
            // Both questions also stop a frame that did not go out yet, so nothing follows this release.
            if press.expire(), !release.expire() { await settle(method, up(), sessionID: sessionID) }
            throw error
        }
    }

    private func sendInput(
        _ method: String, _ params: JSONValue, sessionID: String, deadline: ContinuousClock.Instant?,
        dispatch: ActionDispatch
    ) async throws(ABError) {
        guard let deadline else {
            _ = try await send(method, params: params, sessionID: sessionID, dispatch: dispatch)
            return
        }
        _ = try await sendWithDeadline(deadline, what: "drag input") { [self] in
            try await self.send(method, params: params, sessionID: sessionID, dispatch: dispatch)
        }
    }

    /// Sends what an interrupted input still owes the page. It asks neither the caller, who may be gone, nor an open
    /// dialog. It waits a short time for the answer, so the next command finds the input at rest.
    func settle(_ method: String, _ params: JSONValue, sessionID: String) async {
        let sending = CallerConnection.withoutCaller {
            Task { [connection, clock] in
                do {
                    _ = try await withDeadline(.seconds(1), clock: clock, what: "release") {
                        try await connection.send(method, params: params, sessionID: sessionID)
                    }
                } catch {}
            }
        }
        await sending.value
    }
}
