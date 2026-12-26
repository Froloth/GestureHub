public import ABCore

/// Tracks a gate through human takeover. Only readable observations can confirm that it cleared.
public struct GateProgress: Sendable, Equatable {
    public var sawGate: Bool
    public var liveGate: GateInfo?
    public var liveGateRegion: ViewportRect?
    public var gateCleared = false
    public var confirmedClearCount = 0

    public init(initialGate: GateInfo? = nil, initialRegion: ViewportRect? = nil) {
        sawGate = initialGate != nil
        liveGate = initialGate
        liveGateRegion = initialRegion
    }

    public var isConfirmedCleared: Bool { gateCleared && confirmedClearCount >= 2 }

    /// Remember a known gate even before the first live probe is available.
    public mutating func seed(gate: GateInfo?, region: ViewportRect? = nil) {
        guard let gate else { return }
        self = Self(initialGate: gate, initialRegion: region)
    }

    public mutating func apply(control: ControlStatusResult) {
        if let gate = control.liveGate {
            seed(gate: gate, region: control.liveGateRegion)
            return
        }
        guard control.liveGateChecked != false else { return }
        liveGate = nil
        liveGateRegion = nil
        if sawGate || gateCleared {
            gateCleared = true
            confirmedClearCount += 1
        }
    }
}
