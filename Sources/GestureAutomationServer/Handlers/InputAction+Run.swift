import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

extension InputAction: CatalogAction {
    func run(_ arguments: Arguments, on call: SimulatorCall) throws -> GestureMCPServer.Output {
        let lifting = try self == .pointer && arguments.require("mode", as: String.self) == "up"
        let device = try call.device(arguments, finishing: lifting)
        if self == .keyboardStatus { return Self.keyboards(call, device) }
        return try call.describing(arguments, device, perform(arguments, call, device))
    }

    private func perform(_ arguments: Arguments, _ call: SimulatorCall,
                         _ device: DeviceController) throws -> GestureMCPServer.Output {
        switch self {
        case .button:
            let button: HardwareButton = try arguments.choice("button")
            try device.press(button, hold: arguments.require("hold"), cancel: call.cancel)
            return call.done(.sent, "Pressed \(button.rawValue)", "눌렀습니다: \(button.label)")
        case .control: return try control(arguments, call, device)
        case .orientation: return try orientation(arguments, call, device)
        case .shake:
            try device.shake()
            return call.done(.sent, "Shook the device")
        case .biometric:
            // The new list takes no sensor with enroll and unenroll, and the engine does not use it for them.
            let event: BiometricAction = try arguments.choice("event"), sensor: BiometricKind? = try arguments.option("sensor")
            try SimulatorBiometrics.perform(controller: device, action: event, kind: sensor ?? .face)
            return call.done(.sent, "Biometric \(sensor.map { "\($0.rawValue): " } ?? "")\(event.rawValue)", unchecked: "whether an app was asking for it")
        case .pointer: return try pointer(arguments, call, device)
        case .trackpad:
            let isOn: Bool = try arguments.require("enabled")
            try SimulatorDeterministicTools.setTrackpad(controller: device, enabled: isOn)
            return call.done(.verified, "Trackpad \(isOn ? "on" : "off")")
        case .type, .keyboardStatus, .hardwareKeyboard, .toggleKeyboard, .inputLanguage, .addKeyboard:
            return try keyboard(arguments, call, device)
        }
    }

    // MARK: Keyboards

    private func keyboard(_ arguments: Arguments, _ call: SimulatorCall,
                          _ device: DeviceController) throws -> GestureMCPServer.Output {
        switch self {
        case .type:
            try device.type(arguments.require("text"), mode: arguments.choice("method"), cancel: call.cancel)
            return call.done(.sent, "Typed", "입력했습니다", unchecked: "whether a field had the focus")
        case .hardwareKeyboard:
            let isOn: Bool = try arguments.require("connected")
            try device.setHardwareKeyboard(connected: isOn, cancel: call.cancel)
            return call.done(.sent, isOn ? "Hardware keyboard connected (software keyboard hidden)" : "Software keyboard input",
                             isOn ? "하드웨어 키보드 연결(화면 키보드 숨김)" : "화면 키보드로 입력",
                             unchecked: "whether the software keyboard changed")
        case .toggleKeyboard:
            try device.toggleSoftwareKeyboard(cancel: call.cancel)
            return call.done(.sent, "Toggled the software keyboard", "화면 키보드를 보이거나 숨겼습니다",
                             unchecked: "whether it is shown or hidden now")
        case .inputLanguage:
            try device.setInputLanguage(arguments.require("language"), cancel: call.cancel)
            let current = device.currentKeyboard()
            return call.done(.sent, "Input language: \(current?.identifier ?? "?")", "입력 언어: \(current?.label ?? "?")",
                             unchecked: "the language of the focused field")
        default:
            let identifier = Self.keyboardIdentifier(try arguments.require("keyboard"))
            try device.addKeyboard(identifier)
            let isThere = call.list == .new && device.keyboards().contains { $0.identifier == identifier }
            return call.done(isThere ? .verified : .sent, "Added keyboard \(identifier)",
                             "추가했습니다: \(InputKeyboard(identifier).label)", unchecked: "whether the device has it now")
        }
    }

    /// The whole identifier for a short name such as ko_KR.
    static func keyboardIdentifier(_ name: String) -> String {
        KeyboardCatalog.all.first { $0.identifier == name || $0.identifier.hasPrefix(name + "@") }?.identifier ?? name
    }

    private static func keyboards(_ call: SimulatorCall, _ device: DeviceController) -> GestureMCPServer.Output {
        let current = device.currentKeyboard()
        return call.value([
            "current": current?.identifier ?? NSNull(), "current_label": current?.label ?? NSNull(),
            "keyboards": device.keyboards().map { ["id": $0.identifier, "label": $0.label] }
        ])
    }

    // MARK: Pose

    private func orientation(_ arguments: Arguments, _ call: SimulatorCall,
                             _ device: DeviceController) throws -> GestureMCPServer.Output {
        let wanted: DeviceOrientation = try arguments.choice("orientation")
        try device.setOrientation(wanted, cancel: call.cancel)
        let shown = device.confirms(wanted, cancel: call.cancel)
        let note: String? = switch shown {
        case true?: nil
        case false?: "Sent, but the screen still shows another orientation."
        case nil: "Sent, not checked: the device does not tell its orientation."
        }
        return call.done(shown == true ? .verified : .sent, "Orientation: \(wanted.rawValue)", "방향: \(wanted.label)",
                         unchecked: "whether the device and the app turned", note: note)
    }

    // MARK: Controls

    private func control(_ arguments: Arguments, _ call: SimulatorCall,
                         _ device: DeviceController) throws -> GestureMCPServer.Output {
        let name: String = try arguments.require("control")
        if name == "hinge", try Self.hingePosition(arguments) == nil {
            guard call.list != .legacy else { throw GestureHubError("value 값이 필요합니다") }
            guard let angle = device.hingeReading(cancel: call.cancel) else {
                throw GestureHubError("No hinge angle: this device has no hinge, or does not tell its angle")
            }
            return call.value(Self.angle(angle), summary: Self.warning(angle))
        }
        let control = try Self.deviceControl(arguments)
        try device.apply(control, cancel: call.cancel)
        guard call.list != .legacy, case .hinge(let position, _) = control else {
            return call.done(.sent, call.list == .new ? "Did \(name)" : "Done: \(control)", "완료: \(control.summary)")
        }
        let target = (position * 1800).rounded() / 10
        let angle = device.hingeReading(cancel: call.cancel)
        var data: [String: Any] = angle.map(Self.angle) ?? ["hinge_degrees": NSNull()]
        data["hinge_target_degrees"] = target
        data["display"] = device.currentDisplayRole ?? NSNull()
        let isThere = angle.map { $0.source == .motion && HingeSensorSync.agrees(target: target, observed: $0.degrees) } ?? false
        return call.done(isThere ? .verified : .sent, "Hinge \(target)°", "", data, unchecked: "whether the hinge is at the target",
                         note: angle.flatMap(Self.warning))
    }

    private static func angle(_ reading: HingeReading) -> [String: Any] {
        ["hinge_degrees": (reading.degrees * 10).rounded() / 10, "source": reading.source.rawValue]
    }

    private static func warning(_ reading: HingeReading) -> String? {
        reading.source == .motion ? nil : "The angle was not read. hinge_degrees is the last position that was sent."
    }

    /// 0 closed to 1 open, from a posture, an angle, or the one argument of the command. nil when there is none of them.
    private static func hingePosition(_ arguments: Arguments) throws -> Double? {
        if let posture: HingePosture = try arguments.option("posture") { return posture.position }
        if let degrees: Double = try arguments.value("angle_degrees") { return degrees / 180 }
        guard let text: String = try arguments.value("position") else { return nil }
        if let posture = HingePosture(rawValue: text) { return posture.position }
        let position = text.hasSuffix("deg") ? Double(text.dropLast(3)).map { $0 / 180 } : Double(text)
        guard let position, (0...1).contains(position) else {
            throw GestureHubError("The position must be closed, book, open, a number from 0 to 1, or an angle from 0 to 180 such as 90deg: \(text)")
        }
        return position
    }

    /// What the arguments ask for. Shared with the commands.
    static func deviceControl(_ arguments: Arguments) throws -> DeviceControl {
        switch try arguments.require("control", as: String.self) {
        case "hinge":
            guard let position = try hingePosition(arguments) else { throw GestureHubError("hinge needs a position") }
            return .hinge(position: position, duration: try arguments.require("seconds"))
        case "crown": return .crown(steps: Double(try arguments.require("steps", as: Int.self)))
        case "crown_press": return .crownPress(hold: try arguments.require("hold"))
        case "side_button": return .sideButton(hold: try arguments.require("hold"))
        case "action_button": return .actionButton(hold: try arguments.require("hold"))
        case "camera_control": return .cameraControl
        case "remote": return .remote(try arguments.choice("remote"))
        case "double_tap": return .watchGesture(.doubleTap)
        case "wrist_flick": return .watchGesture(.wristFlick)
        case let other: throw GestureHubError("Unknown control \(other)")
        }
    }

    // MARK: Pointer

    private func pointer(_ arguments: Arguments, _ call: SimulatorCall,
                         _ device: DeviceController) throws -> GestureMCPServer.Output {
        let mode: String = try arguments.require("mode")
        let place = try Self.movePointer(arguments, device, call.cancel)
        return call.done(.sent, "Pointer \(mode)", "", ["pointer": mode, "x": place.x, "y": place.y],
                         note: Self.pointerNote(mode))
    }

    /// Shared with the command.
    static func movePointer(_ arguments: Arguments, _ device: DeviceController, _ cancel: CancellationFlag?) throws -> NPoint {
        let mode: String = try arguments.require("mode")
        return switch mode {
        case "at", "click", "down":
            try SimulatorDeterministicTools.pointer(controller: device, action: mode, nx: arguments.value("x"),
                                                    ny: arguments.value("y"), cancel: cancel)
        case "move", "scroll":
            try SimulatorDeterministicTools.pointer(controller: device, action: mode, dx: arguments.value("dx"),
                                                    dy: arguments.value("dy"), cancel: cancel)
        default:
            try SimulatorDeterministicTools.pointer(controller: device, action: mode, cancel: cancel)
        }
    }

    /// The simulator has no pointer.
    static func pointerNote(_ mode: String) -> String {
        ["at", "move", "remove"].contains(mode) ? "Only the stored position changed. Nothing was sent to the device."
            : "Sent as a touch at the stored position. No pointer moved."
    }
}
