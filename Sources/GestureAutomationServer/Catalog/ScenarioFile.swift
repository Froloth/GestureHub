import Foundation
import GestureCore
import HubCatalog

/// The file that `app scenario` and `gesturectl run` play: the JSON of `Scenario`.
///
/// The decoder asks for every key that is not optional in the type, also when the type has a default for it.
enum ScenarioFile {
    /// One step of each kind. The test encodes them and checks them against the entry.
    static let samples: [StepAction] = [
        .gesture(GestureSpec(kind: .pinchRotate)),
        .touches(TouchSequence(samples: [TouchSample(t: 0, phase: .began, points: [.center], edge: .bottom)])),
        .wait(1), .button(.home, hold: 0.1), .text("a"), .orientation(.portrait), .shake, .appearance(dark: true),
        .openURL("myapp://a"), .launchApp("com.example.app"),
        .expectScreen(name: "home", tolerance: 0.01, region: ScreenRegion(x: 0, y: 0.1, width: 1, height: 0.5)),
        .captureScreenshot(name: "end"), .terminateApp("com.example.app"), .location(latitude: 1, longitude: 2),
        .push(bundleID: "com.example.app", payload: "{}"),
        .privacy(grant: true, service: "photos", bundleID: "com.example.app"),
        .statusBarOverride(true), .contentSize(.large), .increaseContrast(true),
        .control(.hinge(position: 0.5, duration: 0.4)), .control(.crown(steps: 1)), .control(.crownPress(hold: 0.1)),
        .control(.sideButton(hold: 0.1)), .control(.actionButton(hold: 0.1)), .control(.cameraControl),
        .control(.watchGesture(.doubleTap)), .control(.remote(.select)),
        .vision(.tap(at: .center, hold: 0.1)), .vision(.drag(from: .center, to: .center, duration: 0.5, style: .follow)),
        .vision(.zoom(at: .center, scale: 2, rotation: 0, duration: 0.6)), .vision(.camera(.initial)),
        .vision(.cameraMove(right: 1, up: 0, forward: 0)), .vision(.cameraRotate(yaw: 10, pitch: 0)),
        .vision(.cameraOrbit(yaw: 10, pitch: 0, distance: 1.5)), .vision(.cameraReset)
    ]

    /// The key and the content of each kind of step. A new kind does not compile without a description.
    static func field(of action: StepAction) -> Parameter {
        switch action {
        case .gesture: step("gesture", "A gesture. pinchRotate pinches and turns in one movement", [value(.object(gesture))])
        case .touches: step("touches", "Recorded fingers", [value(.object(touches))])
        case .wait: step("wait", "Seconds", [value(rest)])
        case .button: step("button", "A hardware button", [value(.cases(of: HardwareButton.self)), number("hold", seconds)])
        case .text: step("text", "Type text", [value(.text)])
        case .orientation: step("orientation", "Rotate the device", [value(.cases(of: DeviceOrientation.self))])
        case .shake: step("shake", "Shake the device", [])
        case .appearance: step("appearance", "Dark or light mode", [need("dark", .boolean)])
        case .openURL: step("openURL", "Open an address", [value(.string)])
        case .launchApp: step("launchApp", "Start an app by its bundle identifier", [value(.string)])
        case .expectScreen: step("expectScreen", "Compare the screen with the picture <name>.png in the folder "
            + "<file without .json>.baselines. Without that picture it is saved, and the step is recorded, not passed", [
                Parameter("name", .string, "Every sign but letters, digits, - and _ becomes - in the file name", required: true),
                Parameter("tolerance", .number(0...1), "Part of the pixels that may differ", required: true),
                Parameter("region", .union([.object(region), .null]), "Fractions 0-1 of the portrait screen. Without it the top "
                    + "\(SimulatorLimits.compareIgnoredTop) % are not compared; with it the whole region is")
            ])
        case .captureScreenshot: step("captureScreenshot", "Keep a picture as <name>.png in <file without .json>.results, or in the "
                                      + "folder of gesturectl run --artifacts; the name changes as for expectScreen",
                                      [need("name", .string)])
        case .terminateApp: step("terminateApp", "Stop an app by its bundle identifier", [value(.string)])
        default: setting(of: action)
        }
    }

    private static func setting(of action: StepAction) -> Parameter {
        switch action {
        case .location: step("location", "Set the place", [
            number("latitude", .number(SimulatorLimits.latitude)), number("longitude", .number(SimulatorLimits.longitude))
        ])
        case .push: step("push", "Send a notification; payload is JSON text", [need("bundleID", .string), need("payload", .string)])
        case .privacy: step("privacy", "Give or take a permission", [
            need("grant", .boolean), need("service", .string), need("bundleID", .string)
        ])
        case .statusBarOverride: step("statusBarOverride", "Fix the status bar at 9:41", [value(.boolean)])
        case .contentSize: step("contentSize", "Text size", [value(.cases(of: ContentSize.self))])
        case .increaseContrast: step("increaseContrast", "Increase Contrast", [value(.boolean)])
        case .control: step("control", "Hinge, crown, side buttons, TV remote, Watch gestures", [value(.object(control))])
        case .vision: step("vision", "Eyes, hands and head on Apple Vision Pro", [value(.object(vision))])
        case .gesture, .touches, .wait, .button, .text, .orientation, .shake, .appearance, .openURL, .launchApp, .expectScreen,
             .captureScreenshot, .terminateApp: field(of: action)
        }
    }

    // MARK: Building blocks

    /// The compiler writes a case as an object with one key. A value without a name is `_0`.
    private static func step(_ name: String, _ description: String, _ fields: [Parameter]) -> Parameter {
        Parameter(name, .object(Shape(fields)), description)
    }

    private static func value(_ type: ValueType) -> Parameter { Parameter("_0", type, required: true) }
    private static func need(_ name: String, _ type: ValueType) -> Parameter { Parameter(name, type, required: true) }
    private static func number(_ name: String, _ type: ValueType = .number) -> Parameter { need(name, type) }
    private static func viewed(_ name: String) -> Parameter { need(name, .number).with { $0.unit = Simulator.view } }

    private static let rest: ValueType = .number(0...SimulatorLimits.longestStep)
    private static let seconds: ValueType = .number(0...SimulatorLimits.longestInputDuration)
    private static let length: ValueType = .number(0...SimulatorLimits.open)

    private static let point: Shape = [
        Parameter("x", .number, "Fraction 0-1 of the portrait screen, also after a rotation", required: true), need("y", .number)
    ]

    /// For the eyes and hands. It has no portrait screen.
    private static let visionPoint: Shape = [viewed("x"), viewed("y")]

    private static let region: Shape = [number("x"), number("y"), number("width"), number("height")]

    private static let gesture: Shape = [
        Parameter("kind", .cases(of: GestureKind.self), "A key that this kind does not use has no effect", required: true),
        need("center", .object(point)),
        need("end", .object(point)),
        need("fingers", .integer(SimulatorLimits.fingers)),
        number("spacing", length),
        need("taps", .integer(SimulatorLimits.taps)),
        number("tapInterval", seconds), number("pressDuration", seconds), number("holdBefore", seconds),
        number("duration", seconds), number("holdAfter", seconds),
        need("direction", .cases(of: SwipeDirection.self)),
        number("distance", length), number("startRadius", length), number("endRadius", length),
        Parameter("rotation", .number, "Degrees, positive is clockwise", required: true),
        need("edge", .cases(of: ScreenEdge.self)),
        need("easing", .cases(of: Easing.self))
    ]

    private static let sample: Shape = [
        Parameter("t", seconds, "Seconds from the start", required: true),
        need("phase", .choice(["began", "moved", "ended"])),
        need("points", .list(of: .object(point), count: SimulatorLimits.fingers)),
        Parameter("edge", .union([.cases(of: ScreenEdge.self), .null]))
    ]

    private static let touches: Shape = [need("samples", .list(of: .object(sample)))]

    private static let control = oneOf([
        step("hinge", "0 is closed, 1 is open", [number("position", .number(0...1)), number("duration", seconds)]),
        step("crown", "Negative turns down", [number("steps", .whole(Bounds(SimulatorLimits.crownSteps, not: [0])))]),
        step("crownPress", "", [number("hold", seconds)]),
        step("sideButton", "", [number("hold", seconds)]),
        step("actionButton", "", [number("hold", seconds)]),
        step("cameraControl", "", []),
        step("watchGesture", "", [value(.cases(of: WatchHandGesture.self))]),
        step("remote", "", [value(.cases(of: RemoteButton.self))])
    ])

    private static func signed(_ name: String, _ unit: String, _ sign: String) -> Parameter {
        Parameter(name, .number, sign, required: true).with { $0.unit = unit }
    }

    private static let pose: Shape = [
        signed("x", "meters", HeadSign.right), signed("y", "meters", HeadSign.up), signed("z", "meters", HeadSign.depth),
        signed("yaw", "degrees", HeadSign.yaw), signed("pitch", "degrees", HeadSign.pitch)
    ]

    private static let vision = oneOf([
        step("tap", "", [need("at", .object(visionPoint)), number("hold", seconds)]),
        step("drag", "", [need("from", .object(visionPoint)), need("to", .object(visionPoint)), number("duration", seconds),
                          need("style", .cases(of: VisionDragStyle.self))]),
        step("zoom", "", [need("at", .object(visionPoint)), number("scale"), signed("rotation", "degrees", "Positive is clockwise"),
                          number("duration", seconds)]),
        step("camera", "A pose, from the starting place", [value(.object(pose))]),
        step("cameraMove", "A step, seen from the head", [
            signed("right", "meters", HeadSign.right), signed("up", "meters", HeadSign.up),
            signed("forward", "meters", HeadSign.forward)
        ]),
        step("cameraRotate", "Turn the head in place", [
            signed("yaw", "degrees", HeadSign.yaw), signed("pitch", "degrees", HeadSign.pitch)
        ]),
        step("cameraOrbit", "Go around the point ahead", [
            signed("yaw", "degrees", HeadSign.orbitYaw), signed("pitch", "degrees", HeadSign.orbitPitch),
            Parameter("distance", length, "To the point ahead", required: true).with { $0.unit = "meters" }
        ]),
        step("cameraReset", "Back to the starting pose", [])
    ])

    private static func oneOf(_ fields: [Parameter]) -> Shape { Shape(fields, groups: [.one(fields.map { [$0.name] })]) }

    private static let actions: Shape = {
        var names: Set<String> = []
        return oneOf(samples.map(field).filter { names.insert($0.name).inserted })
    }()

    private static let steps: Shape = [
        Parameter("id", .string, "A different UUID for each step", required: true),
        need("action", .object(actions)),
        Parameter("enabled", .boolean, "false skips the step", required: true),
        Parameter("pauseAfter", rest, "Rest after the step", required: true).with { $0.unit = "seconds" }
    ]

    /// The text of the system for this error only says that the format is wrong.
    private static func text(_ error: DecodingError) -> String {
        let context: DecodingError.Context? = switch error {
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .keyNotFound(_, let context),
             .dataCorrupted(let context): context
        @unknown default: nil
        }
        guard let context else { return "the file is not a scenario" }
        let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? "." + $0.stringValue }.joined()
        return "\(path.drop { $0 == "." }): \(context.debugDescription)"
    }

    static let entry = Entry(
        SimulatorDocument.scenarioName, "", "Steps for app scenario and gesturectl run. Every key is needed, also in a gesture. "
            + "gesturectl example <file> writes a complete one", [
            need("name", .string), need("steps", .list(of: .object(steps)))
        ], kind: .document).with { entry in
        entry.validation = Validation("every id is a UUID, and a step with its pause takes at most \(Int(SimulatorLimits.longestStep)) seconds") { _, json in
            do {
                let scenario = try JSONDecoder().decode(Scenario.self, from: JSONSerialization.data(withJSONObject: json))
                try SimulatorLimits.checkStepDurations(scenario)
            } catch let error as DecodingError {
                throw GestureHubError(text(error))
            }
        }
        entry.keywords = ["json", "format", "script", "test", "steps", "macro"]
        entry.examples = [#"""
            {"name":"Demo","steps":[{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","enabled":true,"pauseAfter":0.6,\#
            "action":{"launchApp":{"_0":"com.example.app"}}},{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FE","enabled":true,\#
            "pauseAfter":0,"action":{"expectScreen":{"name":"home","tolerance":0.01}}}]}
            """#]
    }
}
