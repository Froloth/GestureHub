import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

/// The commands of the tools gesture and input.
extension SimulatorCommandLine {
    func run(_ action: GestureAction, _ target: SimulatorTarget) throws {
        let device = try device(target)
        switch action {
        case .tap where try arguments.target() != nil:
            guard let query = try arguments.target() else { return }
            if let seconds: Double = try arguments.value("timeout") {
                _ = try device.axWait(query: query, timeout: seconds, cancel: cancel)
            }
            let hit = try device.axTap(query: query, runner: GestureRunner(controller: device), cancel: cancel)
            try done("[\(hit.index)] \(hit.summaryLine)")
        case .tap, .longPress, .drag, .swipe, .pinch, .rotate, .edgeSwipe:
            guard let spec = try action.spec(arguments) else { return }
            let plan = spec.plan(geometry: device.geometry)
            try GestureRunner(controller: device).play(plan, cancel: cancel)
            try done("완료: \(spec.summary) (\(plan.samples.count)개 샘플, \(String(format: "%.2f", plan.duration))초)")
        case .touch:
            let sample = try GestureAction.sample(arguments)
            try device.send(sample)
            try done("보냄: \(sample.phase.rawValue) \(sample.points)")
        case .visionTap, .visionDrag, .visionZoom, .visionHover, .visionCamera:
            try vision(action, VisionInput(controller: device))
        }
    }

    private func vision(_ action: GestureAction, _ input: VisionInput) throws {
        switch action {
        case .visionTap:
            let place = try arguments.point()
            try input.tap(at: place, hold: arguments.require("seconds"), cancel: cancel)
            try done("보고 집기: \(place)")
        case .visionDrag:
            let (start, end) = (try arguments.point(), try arguments.point("x2", "y2"))
            input.dragStyle = try arguments.require("scroll") ? .scroll : .follow
            try input.drag(from: start, to: end, duration: arguments.require("seconds"), cancel: cancel)
            try done("집어서 끌기(\(input.dragStyle.label)): \(start) → \(end)")
        case .visionZoom:
            let (scale, turn): (Double, Double) = (try arguments.require("scale"), try arguments.require("degrees"))
            try input.zoom(at: arguments.point(), scale: scale, rotation: turn, duration: arguments.require("seconds"), cancel: cancel)
            try done(String(format: "양손 핀치: %.2f배, %.0f°", scale, turn))
        case .visionHover:
            let place = try arguments.point()
            try input.hover(at: place, cancel: cancel)
            try done("시선: \(place)")
        default:
            try GestureAction.moveCamera(arguments, input)
            try done("보낸 시점(기기에서 읽은 값이 아님): " + input.cameraState.summary)
        }
    }

    // MARK: Buttons and settings of the input

    func run(_ action: InputAction, _ target: SimulatorTarget) throws {
        if action == .trackpad { return try trackpad(target) }
        let device = try device(target)
        switch action {
        case .button:
            let button: HardwareButton = try arguments.choice("button")
            try device.press(button, hold: arguments.require("hold"), cancel: cancel)
            try done("눌렀습니다: \(button.label)")
        case .control: try control(device)
        case .orientation:
            let wanted: DeviceOrientation = try arguments.choice("orientation")
            try device.setOrientation(wanted, cancel: cancel)
            let note = switch device.confirms(wanted, cancel: cancel) {
            case true?: ""
            case false?: " (보냈지만 화면은 아직 다른 방향입니다)"
            case nil: " (보냈습니다. 기기가 방향을 알려 주지 않아 확인하지 못했습니다)"
            }
            try done("화면 방향: \(wanted.label)\(note)")
        case .shake:
            try device.shake()
            try done("흔들었습니다")
        case .biometric:
            let (event, sensor): (BiometricAction, BiometricKind) = (try arguments.choice("event"), try arguments.choice("sensor"))
            try SimulatorBiometrics.perform(controller: device, action: event, kind: sensor)
            try done(["udid": device.udid, "kind": sensor.rawValue, "action": event.rawValue], "\(sensor.label): \(event.label)")
        case .pointer:
            let mode: String = try arguments.require("mode")
            let place = try InputAction.movePointer(arguments, device, cancel)
            let note = InputAction.pointerNote(mode)
            try done(["ok": true, "udid": device.udid, "action": mode, "x": place.x, "y": place.y, "note": note],
                     String(format: "포인터 %@ → (%.3f, %.3f). ", mode, place.x, place.y) + note)
        case .type, .keyboardStatus, .hardwareKeyboard, .toggleKeyboard, .inputLanguage, .addKeyboard, .trackpad:
            try keyboard(action, device)
        }
    }

    private func trackpad(_ target: SimulatorTarget) throws {
        let isOn: Bool = try arguments.require("enabled")
        if let device = target.device {
            try SimulatorDeterministicTools.setTrackpad(controller: device, enabled: isOn)
        } else {
            try SimulatorDeterministicTools.changeTrackpad(udid: target.udid, enabled: isOn)
        }
        try done(["ok": true, "udid": target.udid, "trackpad": isOn], "iPadOS 트랙패드 시뮬레이션: \(isOn ? "켬" : "끔")")
    }

    private func keyboard(_ action: InputAction, _ device: DeviceController) throws {
        switch action {
        case .type:
            try device.type(arguments.require("text"), mode: arguments.choice("method"), cancel: cancel)
            try done("입력했습니다")
        case .hardwareKeyboard:
            let isOn: Bool = try arguments.require("connected")
            try device.setHardwareKeyboard(connected: isOn, cancel: cancel)
            try done(isOn ? "Mac 키보드를 하드웨어 키보드로 연결했습니다(화면 키보드 숨김)" : "하드웨어 키보드 연결을 끊었습니다(화면 키보드로 입력)")
        case .toggleKeyboard:
            try device.toggleSoftwareKeyboard(cancel: cancel)
            try done("화면 키보드를 보이거나 숨겼습니다")
        case .inputLanguage:
            let wanted: String = try arguments.require("language")
            try device.setInputLanguage(wanted, cancel: cancel)
            try done("입력 언어: \(device.currentKeyboard()?.label ?? wanted)")
        case .addKeyboard:
            let identifier = InputAction.keyboardIdentifier(try arguments.require("keyboard"))
            try device.addKeyboard(identifier)
            try done("추가했습니다: \(InputKeyboard(identifier).label)")
        default:
            let current = device.currentKeyboard()
            try done("입력 언어: \(current?.label ?? "알 수 없음")")
            for keyboard in device.keyboards() {
                host.write("  \(keyboard.identifier == current?.identifier ? "▸" : " ") \(keyboard.label)\t\(keyboard.identifier)")
            }
        }
    }

    private func control(_ device: DeviceController) throws {
        let control = try InputAction.deviceControl(arguments)
        try device.apply(control, cancel: cancel)
        guard case .hinge(let position, _) = control else { return try done(control.summary) }
        let angle = switch device.hingeReading(cancel: cancel) {
        case let reading? where reading.source == .motion: String(format: "실제 %.1f°", reading.degrees)
        default: "각도를 읽지 못해 확인하지 못했습니다"
        }
        let screen = device.displays.first(where: \.isCurrent)?.name ?? "?"
        try done(String(format: "힌지 %.0f° · %@ · 켜진 화면: %@ (%@)", position * 180, angle, device.currentDisplayRole ?? "?", screen))
    }
}
