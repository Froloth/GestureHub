import Foundation
import GestureKit
@testable import SimulatorPanel
@testable import SimulatorTurbo
import Testing

struct RunOutcomeTests {
    private func monkey(crashed: Bool, cutShort: Bool) -> MonkeyReport {
        MonkeyReport(seed: 1, executed: 3, crashed: crashed, crashLog: nil, reproduction: Scenario(name: "m", steps: []), cutShort: cutShort)
    }

    private func lab(_ passed: Bool, cutShort: Bool = false) -> LabTestResult {
        LabTestResult(name: UUID().uuidString, passed: passed, missing: [], observed: [], cutShort: cutShort)
    }

    @Test func aMonkeyRunThatWasCutShortIsNoPass() {
        #expect(RunOutcome(monkey(crashed: false, cutShort: false)) == .passed)
        #expect(RunOutcome(monkey(crashed: false, cutShort: true)) == .cutShort)
        #expect(RunOutcome(monkey(crashed: true, cutShort: true)) == .failed)
        #expect(RunOutcome.monkeyTitle(monkey(crashed: false, cutShort: true)) != RunOutcome.monkeyTitle(monkey(crashed: false, cutShort: false)))
    }

    @Test func aSuiteThatWasCutShortIsNoPass() {
        #expect(RunOutcome([lab(true), lab(true)], asked: 2) == .passed)
        #expect(RunOutcome([lab(true)], asked: 2) == .cutShort)
        #expect(RunOutcome([LabTestResult](), asked: 2) == .cutShort)
        #expect(RunOutcome([lab(true), lab(false, cutShort: true)], asked: 2) == .cutShort)
        #expect(RunOutcome([lab(false), lab(false, cutShort: true)], asked: 3) == .failed)
    }
}
