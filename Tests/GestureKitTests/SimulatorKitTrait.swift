import SimulatorEngine
import Testing

private let simulatorHubLoads = (try? SimulatorHub()) != nil

extension Trait where Self == ConditionTrait {
    /// For tests that need a `SimulatorHub`. SimBridge finds SimulatorKit only in `Contents/SharedFrameworks` of Xcode.
    static var needsSimulatorKit: Self {
        .enabled(if: simulatorHubLoads, "SimulatorKit of this Xcode was not found")
    }
}
