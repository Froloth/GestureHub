import Foundation
import GestureCore
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo

extension GestureRunner {
    /// The token is issued afresh on acquisition. Never switch to a later lease for the same UDID.
    func leasedTest(_ scenario: Scenario, context: ScenarioRunContext, store: LeaseStore, token: String?,
                    cancel: CancellationFlag?, now: @escaping @Sendable () -> Date = { Date() },
                    onResult: ((StepResult) -> Void)? = nil, onReport: (ScenarioReport) -> Void = { _ in }) throws -> ScenarioReport {
        try controller.withInputScope(releaseAtEnd: true) {
            var deadline: Date?
            let report = try trySteps(scenario, context: context, cancel: cancel, onResult: onResult, onReport: onReport) { index in
                do {
                    guard let token else { throw GestureHubError("Missing lease") }
                    let step = scenario.steps[index]
                    let limit = SimulatorLimits.leaseDuration(SimulatorLimits.declaredTime(step.action) + step.pauseAfter)
                    let expires = now().addingTimeInterval(limit)
                    try store.authorize(.command, udid: controller.udid, intent: .operate, token: token)
                    let lease = try store.validate(token: token, udid: controller.udid, extend: limit)
                    let end = min(expires, lease.expiresAt)
                    guard now() < end else { throw GestureHubError("Lease expired") }
                    deadline = end
                    return CancellationFlag(parent: cancel, until: end, now: now)
                } catch {
                    throw GestureHubError("Stopped before step \(index + 1) (\(scenario.steps[index].action.summary)): \(error.localizedDescription)")
                }
            }
            if let deadline, now() >= deadline {
                throw GestureHubError("Lease expired during step \((report.results.last?.index ?? 0) + 1)")
            }
            if cancel?.isCancelled == true { throw GestureHubError("Cancelled during step \(report.results.count). Earlier steps may have run.", code: "unconfirmed") }
            return report
        }
    }
}
