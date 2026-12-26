import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination

/// The files that some actions take.
enum SimulatorDocument: CaseIterable, Sendable {
    case scenario
    case sensorTimeline

    static let scenarioName = "scenario_file"
    static let timelineName = "sensor_timeline"

    var entry: Entry {
        switch self {
        case .scenario: ScenarioFile.entry
        case .sensorTimeline: Self.timeline
        }
    }

    // MARK: Sensor timeline

    private static func number(_ name: String, _ range: ClosedRange<Double> = 0...SimulatorLimits.open) -> Parameter {
        let amount = ["distanceMeters", "activeEnergyKcal"].contains(name)
        return Parameter(name, .union([.number(range), .null]), amount ? "Total or increment as the app expects it" : "")
    }

    private static let vector: ValueType = .union([.object([
        Parameter("x", .number, required: true), Parameter("y", .number, required: true), Parameter("z", .number, required: true)
    ]), .null])

    /// Every channel, so that a new one does not compile without a description. The rules are those of
    /// SensorReplayStaging.swift, `problem`.
    private static func shape(of channel: SensorReplayChannel) -> Shape {
        switch channel {
        case .motion:
            Shape([
                Parameter("steps", .union([.integer(0...SimulatorLimits.open), .null]), "Step count as the app expects it, total or increment"),
                Parameter("accelerationG", vector),
                Parameter("rotationRate", vector, "Three components in the unit the receiving app expects")
            ], groups: [.some(["steps", "accelerationG", "rotationRate"])])
        case .workout:
            Shape([
                number("heartRateBPM"), number("distanceMeters"), number("activeEnergyKcal"), number("cadenceSPM"),
                Parameter("phase", .union([.choice(["running", "paused", "ended"]), .null]))
            ], groups: [.some(["heartRateBPM", "distanceMeters", "activeEnergyKcal", "cadenceSPM", "phase"])])
        case .location:
            [
                Parameter("latitude", .number(SimulatorLimits.latitude), required: true),
                Parameter("longitude", .number(SimulatorLimits.longitude), required: true),
                number("horizontalAccuracyMeters"), number("verticalAccuracyMeters"), number("speedMPS"),
                Parameter("altitudeMeters", .union([.number, .null])),
                Parameter("courseDegrees", .union([.number(0...360, not: [360]), .null]))
            ]
        case .microphone:
            [
                Parameter("sampleRate", .integer(8000...192_000), required: true),
                Parameter("pcmS16LE", .string, "One channel of 16-bit PCM in base64", required: true)
            ]
        case .camera:
            [Parameter("imageData", .string, "A PNG or JPEG in base64, up to 8192 pixels on each side and 16 megapixels",
                       required: true)]
        }
    }

    private static let channels = SensorReplayChannel.allCases.map { channel in
        Parameter(channel.rawValue, .object(shape(of: channel)))
    }

    private static let event = Shape([
        Parameter("offsetMs", .integer(0...Double(SensorReplayTimeline.maxOffsetMs)), "From the start, never less than the "
            + "event before it", required: true)
    ] + channels, groups: [.one(SensorReplayChannel.allCases.map { [$0.rawValue] })])

    private static let timeline = Entry(timelineName, "", "Sensor values over time for app sensor_replay and physical sensor_replay", [
        Parameter("version", .integer(1...1), required: true),
        Parameter("events", .list(of: .object(event), count: 1...Double(SensorReplayTimeline.maxEvents)), required: true)
    ], kind: .document).with { entry in
        entry.keywords = ["heart", "rate", "steps", "gps", "accelerometer", "json", "format"]
        entry.byteLimit = SensorReplayTimeline.byteLimit
        entry.validation = Validation("offsetMs never goes back, and pcmS16LE and imageData hold what their names say") { _, json in
            _ = try SensorReplayTimeline.validate(JSONSerialization.data(withJSONObject: json, options: .withoutEscapingSlashes))
        }
        entry.limits = [Limit("size", SensorReplayTimeline.byteLimit / 1024 / 1024, "MB")]
        entry.examples = [
            #"{"version":1,"events":[{"offsetMs":0,"workout":{"heartRateBPM":92}},{"offsetMs":1000,"motion":{"steps":2}}]}"#
        ]
    }
}
