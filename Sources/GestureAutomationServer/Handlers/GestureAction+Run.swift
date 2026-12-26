import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine

extension GestureAction: CatalogAction {
    func run(_ arguments: Arguments, on call: SimulatorCall) throws -> GestureMCPServer.Output {
        let lifting = try self == .touch && arguments.require("phase", as: String.self) == "ended"
        let device = try call.device(arguments, finishing: lifting)
        if self == .touch {
            return try device.withInputScope {
                let output = try call.describing(arguments, device, perform(arguments, call, device))
                try call.finishDelivery("touch \(try arguments.require("phase", as: String.self))")
                return output
            }
        }
        return try call.describing(arguments, device, perform(arguments, call, device))
    }

    private func perform(_ arguments: Arguments, _ call: SimulatorCall,
                         _ device: DeviceController) throws -> GestureMCPServer.Output {
        switch self {
        case .tap:
            if let query = try arguments.target() {
                let hit = try device.axTap(query: query, runner: GestureRunner(controller: device), cancel: call.cancel)
                return call.done(.sent, "Tapped [\(hit.index)] \(hit.summaryLine)")
            }
            return try play(arguments, call, device)
        case .longPress, .drag, .swipe, .pinch, .rotate, .edgeSwipe: return try play(arguments, call, device)
        case .touch: return try touch(arguments, call, device)
        case .visionTap, .visionDrag, .visionZoom, .visionHover, .visionCamera:
            return try vision(arguments, call, VisionInput(controller: device))
        }
    }

    private func play(_ arguments: Arguments, _ call: SimulatorCall,
                      _ device: DeviceController) throws -> GestureMCPServer.Output {
        guard let spec = try spec(arguments) else { throw GestureHubError("\(rawValue) plays no gesture") }
        try GestureRunner(controller: device).play(spec.plan(geometry: device.geometry), cancel: call.cancel)
        return call.done(.sent, "Done: \(spec.summary)", "완료: \(spec.summary)", note: Self.rotationNote(device))
    }

    /// The turn that this process sent last. It asks the device nothing, so it costs no time.
    private static func rotationNote(_ device: DeviceController) -> String? {
        guard let sent = device.sentOrientation, sent != .portrait else { return nil }
        return "The device is turned to \(sent.rawValue). x, y, direction and edge belong to the portrait screen."
    }

    private func touch(_ arguments: Arguments, _ call: SimulatorCall,
                       _ device: DeviceController) throws -> GestureMCPServer.Output {
        let sample = try Self.sample(arguments)
        try device.send(sample, cancel: call.cancel)
        let count = sample.points.count
        return call.done(.sent, "Sent \(sample.phase.rawValue) with \(count) finger(s)",
                         "보냄: \(sample.phase.rawValue) \(count)손가락", note: Self.rotationNote(device))
    }

    // MARK: Shared with the commands

    /// One state of the fingers.
    static func sample(_ arguments: Arguments) throws -> TouchSample {
        let points = try arguments.require("points", as: [Arguments].self).map { try $0.point() }
        let edges: [Int: ScreenEdge] = [1: .top, 2: .bottom, 3: .left, 4: .right]
        return TouchSample(t: 0, phase: try arguments.choice("phase"), points: points,
                           edge: edges[try arguments.require("edge")])
    }

    /// The gesture that the arguments describe. nil for an action that plays none.
    func spec(_ arguments: Arguments) throws -> GestureSpec? {
        switch self {
        case .tap: try Self.press(.tap, arguments)
        case .longPress: try Self.press(.longPress, arguments)
        case .drag: try Self.drag(arguments)
        case .swipe: try Self.swipe(arguments)
        case .pinch: try Self.pinch(arguments)
        case .rotate: try Self.turn(arguments)
        case .edgeSwipe: try Self.edge(arguments)
        case .touch, .visionTap, .visionDrag, .visionZoom, .visionHover, .visionCamera: nil
        }
    }

    private static func press(_ kind: GestureKind, _ arguments: Arguments) throws -> GestureSpec {
        var spec = GestureSpec(kind: kind)
        spec.center = try arguments.point()
        spec.fingers = try arguments.require("fingers")
        spec.pressDuration = try arguments.require("seconds")
        spec.spacing = try arguments.require("spacing")
        if kind == .tap { spec.taps = try arguments.require("taps") }
        return spec
    }

    private static func drag(_ arguments: Arguments) throws -> GestureSpec {
        var spec = try movement(.drag, arguments)
        spec.center = try arguments.point()
        spec.end = try arguments.point("x2", "y2")
        spec.fingers = try arguments.require("fingers")
        spec.spacing = try arguments.require("spacing")
        spec.holdBefore = try arguments.require("hold_before_move")
        return spec
    }

    private static func swipe(_ arguments: Arguments) throws -> GestureSpec {
        var spec = try movement(.swipe, arguments)
        spec.direction = try arguments.choice("direction")
        spec.center = try arguments.point()
        spec.distance = try arguments.require("distance")
        spec.fingers = try arguments.require("fingers")
        spec.spacing = try arguments.require("spacing")
        return spec
    }

    private static func pinch(_ arguments: Arguments) throws -> GestureSpec {
        var spec = try movement(.pinch, arguments)
        spec.center = try arguments.point()
        spec.startRadius = try arguments.require("from")
        spec.endRadius = try arguments.require("to")
        spec.fingers = try arguments.require("fingers")
        return spec
    }

    private static func turn(_ arguments: Arguments) throws -> GestureSpec {
        var spec = try movement(.rotate, arguments)
        spec.center = try arguments.point()
        spec.rotation = try arguments.require("degrees")
        spec.startRadius = try arguments.value("radius") ?? spec.startRadius
        spec.endRadius = spec.startRadius
        spec.fingers = try arguments.require("fingers")
        return spec
    }

    private static func edge(_ arguments: Arguments) throws -> GestureSpec {
        var spec = try movement(.edgeSwipe, arguments)
        spec.edge = try arguments.choice("edge")
        let place: Double = try arguments.require("at")
        spec.center = [.top, .bottom].contains(spec.edge) ? NPoint(place, 0.5) : NPoint(0.5, place)
        spec.distance = try arguments.require("distance")
        return spec
    }

    private static func movement(_ kind: GestureKind, _ arguments: Arguments) throws -> GestureSpec {
        var spec = GestureSpec(kind: kind)
        spec.duration = try arguments.require("seconds")
        if let easing: Easing = try arguments.option("easing") { spec.easing = easing }
        return spec
    }

    // MARK: Apple Vision Pro

    private func vision(_ arguments: Arguments, _ call: SimulatorCall,
                        _ input: VisionInput) throws -> GestureMCPServer.Output {
        switch self {
        case .visionTap:
            let place = try arguments.point()
            try input.tap(at: place, hold: arguments.require("seconds"), cancel: call.cancel)
            return call.done(.sent, "Looked and pinched at \(place)")
        case .visionDrag:
            let (start, end) = (try arguments.point(), try arguments.point("x2", "y2"))
            let style: VisionDragStyle = try arguments.require("scroll") ? .scroll : .follow
            input.dragStyle = style
            try input.drag(from: start, to: end, duration: arguments.require("seconds"), cancel: call.cancel)
            return call.done(.sent, "Pinch-dragged (\(style.rawValue)) \(start) → \(end)")
        case .visionZoom:
            let scale: Double = try arguments.require("scale")
            try input.zoom(at: arguments.point(), scale: scale, rotation: arguments.require("degrees"),
                           duration: arguments.require("seconds"), cancel: call.cancel)
            return call.done(.sent, String(format: "Two-hand pinch %.2fx", scale))
        case .visionHover:
            let place = try arguments.point()
            try input.hover(at: place, cancel: call.cancel)
            return call.done(.sent, "Gaze at \(place)")
        default: return try camera(arguments, call, input)
        }
    }

    private func camera(_ arguments: Arguments, _ call: SimulatorCall,
                        _ input: VisionInput) throws -> GestureMCPServer.Output {
        try Self.moveCamera(arguments, input)
        let pose = input.cameraState
        guard call.list == .new else {
            return .object(["x": pose.x, "y": pose.y, "z": pose.z, "yaw": pose.yaw, "pitch": pose.pitch])
        }
        let place: [String: Any] = ["right_m": pose.x, "up_m": pose.y, "forward_m": -pose.z,
                                    "degrees": pose.yaw, "pitch": pose.pitch]
        let isRead = try arguments.require("op") == "show"
        if isRead, !input.hasSentPose {
            return call.value(place.merging(["source": "none"]) { $1 },
                              summary: "No pose was sent yet. This is the starting pose: \(GestureMCPServer.summarize(place))")
        }
        let text = "Last pose sent: \(GestureMCPServer.summarize(place))"
        if isRead { return call.value(place.merging(["source": "last_command"]) { $1 }, summary: text) }
        return call.done(.sent, text, "", place, unchecked: "the pose, which the device cannot tell")
    }

    /// Does the operation of the arguments; `show` moves nothing.
    static func moveCamera(_ arguments: Arguments, _ input: VisionInput) throws {
        switch try arguments.require("op", as: String.self) {
        case "reset": try input.resetCamera()
        case "set":
            // The z axis of the scene points to the person.
            let ahead: Double? = try arguments.value("forward_m")
            let z = try ahead.map { -$0 } ?? arguments.require("z")
            try input.setCamera(VisionCamera(x: arguments.require("right_m"), y: arguments.require("up_m"), z: z,
                                             yaw: arguments.require("degrees"), pitch: arguments.require("pitch")))
        case "move":
            try input.moveCamera(right: arguments.require("right_m"), up: arguments.require("up_m"),
                                 forward: arguments.require("forward_m"))
        case "turn": try input.rotateCamera(yaw: arguments.require("degrees"), pitch: arguments.require("pitch"))
        case "orbit":
            try input.orbitCamera(yaw: arguments.require("degrees"), pitch: arguments.require("pitch"),
                                  distance: arguments.require("distance"))
        default: break
        }
    }
}
