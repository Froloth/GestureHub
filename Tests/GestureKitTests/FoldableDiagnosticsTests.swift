import Foundation
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import GestureKit

private func display(_ id: Int, rotation: String, primary: Bool, active: Bool? = nil, backlight: String? = nil) -> [String: Any] {
    var d: [String: Any] = ["displayId": id, "currentOrientation": rotation, "primary": primary, "type": ["integrated": [:] as [String: Any]]]
    if let active { d["active"] = active }
    if let backlight { d["backlightState"] = backlight }
    return d
}

// MARK: - Display routing

@Test func singleScreenWithUnknownBacklightIsRouted() {
    // iOS 26.5 single-screen simulators: no `active`, backlightState "unknown".
    let only = display(1, rotation: "rot0", primary: true, backlight: "unknown")
    #expect(routedIntegratedDisplay([only])?["displayId"] as? Int == 1)
    // A non-primary screen with an unknown backlight is not routed.
    #expect(routedIntegratedDisplay([display(1, rotation: "rot0", primary: false, backlight: "unknown")]) == nil)
    // Two screens with unknown backlight are ambiguous.
    #expect(routedIntegratedDisplay([only, display(2, rotation: "rot90", primary: false, backlight: "unknown")]) == nil)
}

@Test func backlightStateDecidesTheActiveScreen() {
    let outer = display(1, rotation: "rot0", primary: true, backlight: "off")
    let inner = display(2, rotation: "rot90", primary: false, backlight: "activeOn")
    #expect(routedIntegratedDisplay([outer, inner])?["displayId"] as? Int == 2)
    #expect(normalizedSimulatorDisplay(outer)["active"] as? Bool == false)
    #expect(normalizedSimulatorDisplay(display(3, rotation: "rot0", primary: true, backlight: "unknown"))["active"] == nil)
    // An explicit `active` wins over backlightState.
    #expect(normalizedSimulatorDisplay(display(4, rotation: "rot0", primary: true, active: true, backlight: "off"))["active"] as? Bool == true)
}

@Test func observationIgnoresNonIntegratedDisplays() {
    var external = display(9, rotation: "rot0", primary: false, active: true)
    external["type"] = ["external": [:] as [String: Any]]
    #expect(SimulatorRotationObservation.read([external]) == nil)
    let single = SimulatorRotationObservation.read([display(1, rotation: "rot90", primary: true, backlight: "unknown")])
    #expect(single == SimulatorRotationObservation(display: "1", rotation: "rot90", foldable: false, primary: true))
    #expect(single?.inferredOrientation == .landscapeRight)
}

// MARK: - Foldable rotation

@Test func innerScreenRotationIsAQuarterTurnAhead() {
    #expect(DeviceOrientation.portrait.screenRotation(inner: false) == "rot0")
    #expect(DeviceOrientation.portrait.screenRotation(inner: true) == "rot90")
    #expect(DeviceOrientation.landscapeLeft.screenRotation(inner: false) == "rot270")
    #expect(DeviceOrientation.landscapeLeft.screenRotation(inner: true) == "rot0")
    #expect(DeviceOrientation.portraitUpsideDown.screenRotation(inner: true) == "rot270")
}

@Test func duoInnerAndOuterObservationsInferPoses() {
    let outerLit = [display(1, rotation: "rot0", primary: true, active: true), display(2, rotation: "rot90", primary: false, active: false)]
    let outer = SimulatorRotationObservation.read(outerLit)
    #expect(outer?.foldable == true)
    // The outer screen at rot0 is ambiguous on a foldable.
    #expect(outer?.inferredOrientation == nil)

    let innerLit = [display(1, rotation: "rot0", primary: true, active: false), display(2, rotation: "rot90", primary: false, active: true)]
    #expect(SimulatorRotationObservation.read(innerLit)?.inferredOrientation == .portrait)
    let innerLandscape = [display(1, rotation: "rot0", primary: true, active: false), display(2, rotation: "rot180", primary: false, active: true)]
    #expect(SimulatorRotationObservation.read(innerLandscape)?.inferredOrientation == .landscapeRight)
}

@Test func rotationStateTransitions() {
    let innerPortrait = SimulatorRotationObservation(display: "2", rotation: "rot90", foldable: true, primary: false)
    let innerLandscape = SimulatorRotationObservation(display: "2", rotation: "rot180", foldable: true, primary: false)
    var state = SimulatorRotationState()
    #expect(state.nextClockwise == .landscapeRight)

    state.observe(innerPortrait)
    #expect(state.reference == .portrait)

    // A guest-only send waits for the guest to confirm before observations move the reference again.
    state.sent(.landscapeRight, after: innerPortrait, presentsDevice: false)
    #expect(state.pendingGuest == .landscapeRight)
    #expect(state.presentation == nil)
    #expect(state.nextClockwise == .portraitUpsideDown)
    state.observe(innerLandscape)
    #expect(state.pendingGuest == nil)
    #expect(state.reference == .landscapeRight)

    // A presented send keeps its pose even when a stale observation arrives.
    state.sent(.landscapeLeft, after: innerLandscape)
    #expect(state.presentation == .landscapeLeft)
    state.observe(innerPortrait)
    #expect(state.reference == .landscapeLeft)
    #expect(state.nextClockwise == .portrait)
}

@Test func orientationMapsToVendorPicker() {
    #expect(DeviceOrientation.portrait.vendorPickerValue == "portrait")
    #expect(DeviceOrientation.landscapeLeft.vendorPickerValue == "landscape-left")
    #expect(DeviceOrientation.landscapeRight.vendorPickerValue == "landscape-right")
    #expect(DeviceOrientation.portraitUpsideDown.vendorPickerValue == "pud")
}

// MARK: - Logs

@Test func executableIsReadFromInfoPlist() throws {
    let xml = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Sample App", "CFBundleIdentifier": "org.example.sample"],
                                                 format: .xml, options: 0)
    #expect(SimulatorDiagnostics.executableName(infoPlist: xml) == "Sample App")
    let binary = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Sample"], format: .binary, options: 0)
    #expect(SimulatorDiagnostics.executableName(infoPlist: binary) == "Sample")
    let empty = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": ""], format: .xml, options: 0)
    #expect(SimulatorDiagnostics.executableName(infoPlist: empty) == nil)
    #expect(SimulatorDiagnostics.executableName(infoPlist: Data("not a plist".utf8)) == nil)
}

@Test func logLinesAreFiltered() {
    #expect(!SimulatorDiagnostics.shouldEmit("getpwuid_r did not find a match for uid 501", filter: nil))
    #expect(SimulatorDiagnostics.shouldEmit("2026-12-07 Df Sample[123:abc] loaded", filter: nil))
    #expect(SimulatorDiagnostics.shouldEmit("2026-12-07 Df Sample[123:abc] Network OK", filter: "network"))
    #expect(!SimulatorDiagnostics.shouldEmit("2026-12-07 Df Sample[123:abc] loaded", filter: "network"))
    #expect(SimulatorDiagnostics.shouldEmit("anything", filter: ""))
}

@Test func logStreamArgumentsQuoteTheProcess() {
    #expect(SimulatorDiagnostics.logPredicate(process: "Sample App") == "process == \"Sample App\"")
    #expect(SimulatorDiagnostics.logPredicate(process: "a\"b") == "process == \"a\\\"b\"")
    let args = SimulatorDiagnostics.logStreamArguments(udid: "UDID", process: "Sample", includeDebug: true)
    #expect(args == ["spawn", "UDID", "log", "stream", "--style", "compact", "--predicate", "process == \"Sample\"", "--level", "debug"])
    #expect(!SimulatorDiagnostics.logStreamArguments(udid: "UDID", process: "Sample", includeDebug: false).contains("--level"))
}

@Test func photosAreBatched() {
    let paths = (0..<7).map { "/tmp/p\($0).jpg" }
    #expect(SimulatorDiagnostics.photoBatches(paths, size: 3).map(\.count) == [3, 3, 1])
    #expect(SimulatorDiagnostics.photoBatches(paths, size: 0).count == 7)
    #expect(SimulatorDiagnostics.photoBatches([], size: 50).isEmpty)
}

// MARK: - Capabilities

private func json(_ text: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

@Test func capabilityMatrixForFoldable() throws {
    let details = try json("""
    {"info": {"outcome": "success"}, "result": {"capabilities": [
      {"featureIdentifier": "com.apple.coredevice.feature.remote.hid.vendordefined", "name": "Vendor HID"},
      {"featureIdentifier": "com.apple.coredevice.feature.monitormotion", "name": "Motion"},
      {"featureIdentifier": "com.apple.coredevice.feature.remote.hid.digitizer", "name": "Digitizer"},
      {"featureIdentifier": "com.apple.coredevice.feature.capturescreenshot", "name": "Screenshot"}
    ]}}
    """)
    let displays = try json("""
    {"result": {"displays": [
      {"displayId": 1, "primary": true, "type": {"integrated": {}}, "currentOrientation": "rot0"},
      {"displayId": 2, "primary": false, "type": {"integrated": {}}, "currentOrientation": "rot90"},
      {"displayId": 3, "type": {"external": {}}}
    ]}}
    """)
    let matrix = SimulatorDiagnostics.capabilityMatrix(details: details, displays: displays)
    #expect(matrix["integratedDisplays"] as? Int == 2)
    #expect(matrix["foldable"] as? Bool == true)
    #expect(matrix["rotationRoute"] as? String == "vendorPicker")
    #expect(matrix["features"] as? [String] == ["capturescreenshot", "monitormotion", "remote.hid.digitizer", "remote.hid.vendordefined"])
    let supports = try #require(matrix["supports"] as? [String: Bool])
    #expect(supports["hinge"] == true)
    #expect(supports["hingeAngle"] == true)
    #expect(supports["touch"] == true)
    #expect(supports["faceID"] == false)
}

@Test func capabilityMatrixForSingleScreenWithoutDisplays() throws {
    // The `result` object alone is accepted too; hinge rows need two integrated screens.
    let details = try json("""
    {"capabilities": [
      {"featureIdentifier": "com.apple.coredevice.feature.remote.hid.vendordefined"},
      {"featureIdentifier": "com.apple.coredevice.feature.remote.devicecontrol.orientation"},
      {"featureIdentifier": "com.apple.coredevice.feature.simulatefaceid"}
    ]}
    """)
    let matrix = SimulatorDiagnostics.capabilityMatrix(details: details, displays: nil)
    #expect(matrix["integratedDisplays"] as? Int == 0)
    #expect(matrix["foldable"] as? Bool == false)
    #expect(matrix["rotationRoute"] as? String == "devicectl")
    let supports = try #require(matrix["supports"] as? [String: Bool])
    #expect(supports["hinge"] == false)
    #expect(supports["orientation"] == true)
    #expect(supports["faceID"] == true)
}

// MARK: - Hinge sensor sync

@Test func hingeSensorDegreesFollowThePosition() {
    #expect(HingeSensorSync.source == "hinge-slider-control")
    #expect(HingeSensorSync.degrees(position: 0) == 0)
    #expect(HingeSensorSync.degrees(position: 0.55) == 99)
    #expect(HingeSensorSync.degrees(position: 1) == 180)
    // Out-of-range and non-finite positions are clamped instead of being sent to the device.
    #expect(HingeSensorSync.degrees(position: 1.4) == 180)
    #expect(HingeSensorSync.degrees(position: -0.2) == 0)
    #expect(HingeSensorSync.degrees(position: .nan) == 0)
}

@Test func hingeSensorReadbackMustAgree() {
    // Values measured on an iPhone Duo (iOS 27.2) after a slider report: the sensor stops near the request.
    #expect(HingeSensorSync.agrees(target: 60, observed: 58.5))
    #expect(HingeSensorSync.agrees(target: 100, observed: 94.9))
    #expect(HingeSensorSync.agrees(target: 40, observed: 46.2))
    // The defect this guards: the posture moved to open, the sensor stayed at 0.
    #expect(!HingeSensorSync.agrees(target: 180, observed: 0))
    #expect(!HingeSensorSync.agrees(target: 99, observed: nil))
    #expect(!HingeSensorSync.agrees(target: 99, observed: .nan))
    #expect(HingeSensorSync.attempts == 2)
}
