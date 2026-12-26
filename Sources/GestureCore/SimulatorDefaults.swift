/// Limits and defaults of the simulator engine. The code reads them here and the capability catalog shows them, so a text
/// about a limit cannot differ from the limit.
public enum SimulatorDefault {
    // Input
    public static let longestInputDuration = 3_600.0
    package static func checkInputDuration(_ value: Double) throws {
        guard (0...longestInputDuration).contains(value) else {
            throw GestureHubError("Expected a duration from 0 to \(Int(longestInputDuration)) seconds")
        }
    }
    public static let crownStepInterval = 0.03
    /// The engine posts one detent every 30 ms, so an hour of input fits 120,000 detents.
    public static let largestCrownSteps = Int(longestInputDuration / crownStepInterval)
    public static let leastVisionTap = 0.03
    public static let leastVisionScale = 0.05
    public static let leastJPEGQuality = 0.05
    public static let leastGridStep = 4.0
    public static let gridLines = 200
    /// A button that is down for a shorter time is not always seen.
    public static let leastHold = 0.05
    /// Without this look visionOS has no target when the pinch comes.
    public static let visionDwell = 0.3
    public static let orbitDistance = 1.5
    public static let leastOrbitDistance = 0.1
    /// Up and down, after a turn or an orbit.
    public static let cameraPitch = 85.0
    public static let scrollPixels = -180.0

    // Accessibility tree
    public static let treeElements = 600
    public static let treeDepth = 40

    // Comparing pictures
    public static let compareTolerance = 0.01
    public static let compareThreshold = 24
    /// The status bar.
    public static let compareIgnoredTop = 0.06
    public static let compareWidth = 360

    // Pictures of both screens of a foldable
    public static let dualSettle = 1.2
    public static let leastDualSettle = 0.2

    // Measuring
    public static let profileSeconds = 1...120
    public static let benchmarkSamples = 1...20

    // Network
    public static let networkEvents = 200
    public static let mockStatus = 100...599
    public static let mockSuccess = 200
    public static let mockFailures = ["timeout", "offline", "dns", "reset", "tls", "refused"]
}
