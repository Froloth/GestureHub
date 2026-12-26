import Foundation
import GestureKit
import os
@testable import SimulatorPanel
import Testing

@Test func focusReturnsToTheSavedPreferenceAndDoesNotRestoreAtLaunch() {
    var selection = TrackpadSelection(savedMode: "seamless")
    selection.select(.focus, available: true)
    #expect(selection.mode(available: true) == .focus)
    #expect(selection.savedMode == .seamless)
    selection.exitFocus()
    #expect(selection.mode(available: true) == .seamless)
    #expect(TrackpadSelection(savedMode: "focus").savedMode == .off)
    #expect(TrackpadSelection(savedMode: "unknown").savedMode == .off)
}

@Test func agentLeaseBlocksTrackpadAndRequiresASeparateFocusRequestAfterRelease() {
    var selection = TrackpadSelection(savedMode: "seamless")
    selection.select(.focus, available: true)
    selection.setLeaseBlocked(true)
    #expect(selection.mode(available: true) == .off)
    selection.setLeaseBlocked(false)
    #expect(selection.mode(available: true) == .seamless)

    selection.setLeaseBlocked(true)
    selection.select(.focus, available: true)
    selection.setLeaseBlocked(false)
    #expect(selection.mode(available: true) == .seamless)
    selection.select(.focus, available: false)
    #expect(selection.mode(available: false) == .off)
    #expect(selection.mode(available: true) == .seamless)
}

@Test func onlyTheCurrentHumanLeaseCanDispatchTrackpadFrames() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LeaseStore(directory: directory)
    let human = try store.acquire(.init(udid: "device", owner: "human", kind: .human, pid: getpid()))
    let sent = OSAllocatedUnfairLock(initialState: [TouchPhase]())
    let rejected = OSAllocatedUnfairLock(initialState: [String]())
    let sender = LeaseCheckedTrackpadSender(
        store: store, udid: "device", send: { sample in sent.withLock { $0.append(sample.phase) } },
        leaseLost: { token in rejected.withLock { $0.append(token) } }, onError: { _ in }
    )
    let point = NPoint(0.5, 0.5)
    sender.submit(TouchSample(t: 0, phase: .began, points: [point]), token: human.token)
    sender.flush()
    #expect(sent.withLock { $0 } == [.began])

    let agent = try store.acquire(.init(udid: "device", owner: "agent", kind: .agent, pid: getpid(), force: true))
    sender.submit(TouchSample(t: 1, phase: .moved, points: [point]), token: human.token)
    sender.submit(TouchSample(t: 2, phase: .ended, points: [point]), token: human.token)
    sender.submit(TouchSample(t: 3, phase: .began, points: [point]), token: agent.token)
    sender.flush()
    #expect(sent.withLock { $0 } == [.began])
    #expect(rejected.withLock { Set($0) } == [human.token, agent.token])
}
