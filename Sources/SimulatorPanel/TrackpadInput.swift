import Foundation
import GestureKit
import os

package enum TrackpadMode: String, CaseIterable, Identifiable {
    case off, seamless, focus

    package var id: String { rawValue }
}

struct TrackpadSelection: Equatable {
    static let defaultsKey = "GestureHub.trackpadMode"

    private(set) var savedMode: TrackpadMode
    private(set) var isFocused = false
    private(set) var leaseBlocked = false

    init(savedMode: String?) {
        self.savedMode = savedMode == TrackpadMode.seamless.rawValue ? .seamless : .off
    }

    func mode(available: Bool) -> TrackpadMode {
        guard available, !leaseBlocked else { return .off }
        return isFocused ? .focus : savedMode
    }

    mutating func select(_ mode: TrackpadMode, available: Bool) {
        if mode == .focus {
            isFocused = available && !leaseBlocked
        } else {
            savedMode = mode
            isFocused = false
        }
    }

    mutating func setLeaseBlocked(_ blocked: Bool) {
        leaseBlocked = blocked
        if blocked { exitFocus() }
    }

    mutating func exitFocus() { isFocused = false }
}

/// Validate against the registry before sending, including frames already queued when a lease is taken over.
final class LeaseCheckedTrackpadSender: Sendable {
    private struct Frame: Sendable {
        let sample: TouchSample
        let token: String
    }

    private let queue = DispatchQueue(label: "gesturehub.trackpad-touch", qos: .userInteractive)
    private let pending = OSAllocatedUnfairLock(initialState: [Frame]())
    private let store: LeaseStore
    private let udid: String
    private let send: @Sendable (TouchSample) throws -> Void
    private let leaseLost: @Sendable (String) -> Void
    private let onError: @Sendable (Error) -> Void

    init(store: LeaseStore, udid: String, send: @escaping @Sendable (TouchSample) throws -> Void,
         leaseLost: @escaping @Sendable (String) -> Void, onError: @escaping @Sendable (Error) -> Void) {
        self.store = store
        self.udid = udid
        self.send = send
        self.leaseLost = leaseLost
        self.onError = onError
    }

    func submit(_ sample: TouchSample, token: String) {
        let shouldSchedule = pending.withLock { frames in
            let wasEmpty = frames.isEmpty
            if sample.phase == .moved, let last = frames.last,
               last.sample.phase == .moved, last.token == token, last.sample.points.count == sample.points.count {
                frames.removeLast()
            }
            frames.append(Frame(sample: sample, token: token))
            return wasEmpty
        }
        if shouldSchedule { queue.async { self.drain() } }
    }

    func flush() { queue.sync {} }

    private func drain() {
        let frames = pending.withLock { frames in
            let batch = frames
            frames.removeAll(keepingCapacity: true)
            return batch
        }
        var invalidTokens: Set<String> = []
        for frame in frames where !invalidTokens.contains(frame.token) {
            guard let lease = try? store.validate(token: frame.token, udid: udid),
                  lease.kind == .human, lease.pid == getpid() else {
                invalidTokens.insert(frame.token)
                leaseLost(frame.token)
                continue
            }
            do {
                try send(frame.sample)
            } catch {
                onError(error)
            }
        }
    }
}
