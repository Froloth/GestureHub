import HubCore
import Testing

@Test func countPermissionRequests() {
    let gate = PermissionGate()
    var asked = 0
    #expect(gate.requestOnce(.accessibility, granted: { true }, ask: { asked += 1 }))
    #expect(gate.promptCount == 0)
    for _ in 0..<2 {
        #expect(!gate.requestOnce(.accessibility, granted: { false }, ask: { asked += 1 }))
        gate.perform(.automation("one")) { asked += 1 }
    }
    #expect(asked == 3)
    #expect(gate.promptCount == 3)
    #expect(gate.count(.automation("two")) == 0)
}
