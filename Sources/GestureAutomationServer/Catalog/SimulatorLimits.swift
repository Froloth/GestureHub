import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorEngine

/// Limits and defaults of the simulator tools. The entries show them, the parser checks them, and the handlers get the
/// checked value; the numbers of the engine come from `SimulatorDefault`.
enum SimulatorLimits {
    static let open = Double.infinity
    static let seedRange = Validation("--seed is an integer from 0 to \(UInt64.max)") { input, _ in _ = try seed(input) }

    static let linkLifetime = Validation("--ttl is a whole number of seconds, or a number with s, m, h or d, from 30s to 7d") { input, _ in
        guard let text: String = try input.value("ttl"), GestureWebHub.linkSeconds(text) == nil else { return }
        throw GestureHubError("--ttl: expected seconds or a time such as 45s, 30m, 12h or 7d, from 30s to 7d, got \"\(text)\"")
    }

    static func seed(_ input: Arguments) throws -> UInt64? {
        guard let text: String = try input.value("seed") else { return nil }
        guard let seed = UInt64(text) else {
            throw GestureHubError("--seed: expected an integer from 0 to \(UInt64.max)")
        }
        return seed
    }

    private static func bounds(_ range: ClosedRange<Int>) -> ClosedRange<Double> {
        Double(range.lowerBound)...Double(range.upperBound)
    }

    /// How long a command waits for a device of another agent.
    static let leaseWait = 30.0

    private static let leaseReserve = LeaseStore.commandReserve
    static let longestStep = LeaseStore.ttlRange.upperBound - leaseReserve

    static func leaseDuration(_ seconds: Double) -> Double { min(LeaseStore.ttlRange.upperBound, seconds + leaseReserve) }

    /// Time requested by the caller. Setup and delivery use the extra time in leaseDuration.
    static func declaredTime(_ action: StepAction, mode: TextInputMode = .auto) -> Double {
        switch action {
        case .gesture(let spec):
            switch spec.kind {
            case .tap:
                return Double(spec.taps) * max(spec.pressDuration, 0.016) + Double(spec.taps - 1) * spec.tapInterval
            case .longPress: return spec.pressDuration + 0.05
            default: return spec.holdBefore + spec.duration + spec.holdAfter
            }
        case .touches(let sequence): return sequence.duration
        case .text(let text): return DeviceController.typingTime(text, mode: mode)
        case .wait(let time), .button(_, let time), .control(.hinge(_, let time)),
             .control(.crownPress(let time)), .control(.sideButton(let time)), .control(.actionButton(let time)):
            return time
        case .control(.crown(let steps)): return abs(steps) * SimulatorDefault.crownStepInterval
        case .vision(.tap(_, let time)), .vision(.drag(_, _, let time, _)), .vision(.zoom(_, _, _, let time)):
            return time + visionDwell
        default: return 0
        }
    }

    static func checkStepDurations(_ scenario: Scenario) throws {
        for (index, step) in scenario.steps.enumerated() {
            guard declaredTime(step.action) + step.pauseAfter <= longestStep else {
                throw GestureHubError("step \(index + 1): action and pause exceed \(Int(longestStep)) seconds")
            }
        }
    }

    static let leaseWaitRange = LeaseStore.waitRange
    static let longestInputDuration = SimulatorDefault.longestInputDuration
    static let crownSteps = bounds(-SimulatorDefault.largestCrownSteps...SimulatorDefault.largestCrownSteps)
    static let leastVisionTap = SimulatorDefault.leastVisionTap
    static let leastVisionScale = SimulatorDefault.leastVisionScale
    static let leastJPEGQuality = SimulatorDefault.leastJPEGQuality
    static let leastGridStep = SimulatorDefault.leastGridStep
    static let gridLines = SimulatorDefault.gridLines

    /// Starting the helper and pressing, together: `DeviceController.preparedDown`.
    static let pressSeconds = 10.0

    // Gestures
    static let fingers = 1.0...10.0
    static let pairedFingers = 2.0...10.0
    static let taps = 1.0...20.0
    static let longPressSeconds = 1.0
    static let describeDelay = 0.25
    static let visionTapSeconds = 0.1
    static let visionDragSeconds = 0.5
    static let visionZoomSeconds = 0.6
    static let visionDwell = SimulatorDefault.visionDwell
    static let orbitDistance = SimulatorDefault.orbitDistance
    static let leastOrbitDistance = SimulatorDefault.leastOrbitDistance
    static let cameraPitch = SimulatorDefault.cameraPitch

    /// The page plays a drag and a fold at once.
    static let webDragSeconds = 0.28
    static let webHingeSeconds = 0.35

    // Input
    static let buttonHold = 0.1
    static let leastHold = SimulatorDefault.leastHold
    static let hingeSeconds = 0.4
    static let scrollPixels = Int(SimulatorDefault.scrollPixels)

    // Inspect
    static let imageSide = 64.0...8192.0
    static let legacyImageSide = 1024
    static let jpegQuality = 0.72
    static let dualSettle = SimulatorDefault.dualSettle
    static let leastDualSettle = SimulatorDefault.leastDualSettle
    static let treeElements = SimulatorDefault.treeElements
    static let treeDepth = SimulatorDefault.treeDepth
    static let axIndex = 0.0...100_000.0
    static let waitSeconds = 0.0...60.0
    static let waitDefault = 10.0
    static let logSeconds = 0.5...15.0
    static let logDefault = 3.0
    static let consoleCommandSeconds = 10.0
    static let logLines = 200
    static let profileSeconds = 1.0...60.0
    static let profileCommandSeconds = bounds(SimulatorDefault.profileSeconds)
    static let profileDefault = 3
    static let profileCommandDefault = 5
    static let benchmarkSamples = bounds(SimulatorDefault.benchmarkSamples)
    static let benchmarkDefault = 3
    static let benchmarkCommandDefault = 5
    static let compareTolerance = SimulatorDefault.compareTolerance
    static let compareThreshold = SimulatorDefault.compareThreshold
    static let compareIgnoredTop = Int((SimulatorDefault.compareIgnoredTop * 100).rounded())
    static let compareWidth = SimulatorDefault.compareWidth

    // App
    static let networkEvents = SimulatorDefault.networkEvents
    static let mockStatus = bounds(SimulatorDefault.mockStatus)
    static let mockFailures = SimulatorDefault.mockFailures
    static let latitude = -90.0...90.0
    static let longitude = -180.0...180.0
}

/// The defaults of a gesture, read from the type that plays it.
enum GestureDefault {
    static let tap = GestureSpec(kind: .tap)
    static let longPress = GestureSpec(kind: .longPress)
    static let drag = GestureSpec(kind: .drag)
    static let swipe = GestureSpec(kind: .swipe)
    static let pinch = GestureSpec(kind: .pinch)
    static let rotate = GestureSpec(kind: .rotate)
    static let edgeSwipe = GestureSpec(kind: .edgeSwipe)
}
