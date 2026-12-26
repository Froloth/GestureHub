import ABCore
import ABProtocol
import Testing

@Suite struct GateProgressTests {
    private let gate = GateInfo(kind: .captcha, marker: "data-ab-gate", tab: .first)
    private let region = ViewportRect(x: 1, y: 2, width: 100, height: 50)
    private let clear = ControlStatusResult(session: .default, state: .agentControl, liveGateChecked: true)
    private let unread = ControlStatusResult(session: .default, state: .agentControl, liveGateChecked: false)

    @Test func unreadableSamplesPreserveTheGateAndClearCount() {
        var progress = GateProgress(initialGate: gate, initialRegion: region)
        let seeded = progress
        progress.apply(control: unread)
        #expect(progress == seeded)
        progress.apply(control: clear)
        #expect(progress.sawGate && progress.gateCleared && !progress.isConfirmedCleared)
        #expect(progress.liveGate == nil && progress.liveGateRegion == nil)
        progress.apply(control: unread)
        #expect(progress.confirmedClearCount == 1)
        progress.apply(control: clear)
        #expect(progress.isConfirmedCleared)
        var visible = unread
        visible.liveGate = gate
        visible.liveGateRegion = region
        progress.apply(control: visible)
        #expect(progress == seeded)
    }

    @Test func aHandoffCanSeedALegacyStatus() throws {
        var progress = GateProgress()
        let offered = ControlStatusResult(session: .default, state: .handoffRequested(.gateDetected(gate)))
        let legacy = try JSONValue(encoding: offered)
        #expect(legacy["liveGateRegion"] == nil)
        let status = try JSONCoding.decode(ControlStatusResult.self, from: JSONCoding.encode(legacy))
        progress.apply(control: status)
        #expect(progress == GateProgress())
        progress.seed(gate: status.gate, region: region)
        #expect(progress == GateProgress(initialGate: gate, initialRegion: region))
        progress.apply(control: status)
        #expect(progress.confirmedClearCount == 1)
        var detected = clear
        detected.liveGate = gate
        detected.liveGateRegion = region
        #expect(try JSONCoding.decode(ControlStatusResult.self, from: JSONCoding.encode(detected)) == detected)
        progress.apply(control: detected)
        #expect(progress == GateProgress(initialGate: gate, initialRegion: region))
    }
}
