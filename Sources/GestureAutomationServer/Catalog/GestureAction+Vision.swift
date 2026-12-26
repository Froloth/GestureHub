import GestureCore
import HubCatalog

/// The meaning of a sign for the head of Apple Vision Pro. A test compares each text with what `VisionCamera` does.
enum HeadSign {
    static let right = "Negative is left"
    static let up = "Negative is down"
    static let forward = "Negative is back"
    /// The z axis of the scene points to the person: CoreTypes.swift, VisionCamera.forward.
    static let depth = "Negative is ahead of the starting place"
    static let yaw = "Positive looks to the left"
    static let pitch = "Positive looks up"
    static let orbitYaw = "Positive goes to the right"
    static let orbitPitch = "Positive goes up and looks down"
}

/// Apple Vision Pro: eyes, hands and head.
extension GestureAction {
    private static func seen(_ field: Parameter) -> Parameter {
        field.with { $0.unit = Simulator.view }
    }

    private static func vision(_ action: String, _ purpose: String, _ shape: Shape) -> Entry {
        Entry.simulator("gesture", action, purpose, shape).with { entry in
            entry.needs = [.lease, .family([DeviceFamily.vision.label])]
            entry.effect = Effect(proves: "the look and the hands were delivered; not that the app reacted")
        }
    }

    private static let dwell = Limit("look before a pinch", SimulatorLimits.visionDwell, "s")

    static let visionTapEntry = vision("vision_tap", "On Apple Vision Pro, look at a point and pinch once", [
        seen(Simulator.position("x")), seen(Simulator.position("y")),
        Simulator.seconds("Time of the pinch; 0.5 and more is a long press", SimulatorLimits.visionTapSeconds).with { field in
            let time: ValueType = .number(SimulatorLimits.leastVisionTap...SimulatorLimits.longestInputDuration)
            field.old = [OldSpelling("seconds", on: [.new], type: time).saying(field.description, unit: field.unit)]
            field.command = [.option("--hold")]
        },
        Simulator.describe
    ]).with { entry in
        entry.keywords += ["gaze", "eye", "select", "press", "click"]
        entry.limits = [dwell]
        entry.examples = [#"{"action":"vision_tap","token":"T","x":0.5,"y":0.5}"#]
        entry.commands = [CommandUse("vision tap", example: ["0.5", "0.5", "--hold", "0.1"])]
    }

    static let visionDragEntry = vision("vision_drag", "On Apple Vision Pro, look at a point, pinch and move the hand: windows, objects, lists", [
        seen(Simulator.start("x")), seen(Simulator.start("y")), seen(Simulator.end("x")), seen(Simulator.end("y")),
        Parameter("scroll", .boolean, "true moves the hand so that a list follows; false so that a window or object does")
            .with { field in
                field.fallback = false
                field.command = [.flag("--scroll", saying: "moves the hand so that a list follows. Without it a window or "
                    + "object does")]
            },
        Simulator.seconds("Time of the movement", SimulatorLimits.visionDragSeconds).with { field in
            field.command = [.option("--duration")]
        },
        Simulator.describe
    ]).with { entry in
        entry.keywords += ["scroll", "move", "window", "gaze", "hand"]
        entry.limits = [dwell]
        entry.examples = [#"{"action":"vision_drag","token":"T","x":0.5,"y":0.7,"x2":0.5,"y2":0.4,"scroll":true}"#]
        entry.commands = [CommandUse("vision drag", example: ["0.5", "0.7", "0.5", "0.4", "--scroll"])]
    }

    static let visionZoomEntry = vision("vision_zoom", "On Apple Vision Pro, pinch with both hands to zoom", [
        seen(Simulator.position("x")), seen(Simulator.position("y")),
        Parameter("scale", .number(0...SimulatorLimits.open, not: [0]), "2 doubles the size", required: true).with { field in
            let factor: ValueType = .number(SimulatorLimits.leastVisionScale...SimulatorLimits.open)
            field.old = [OldSpelling("scale", on: [.new], type: factor).saying(field.description, unit: "factor")]
            field.unit = "factor"
            field.command = [.argument("scale")]
        },
        Parameter("degrees", .number, "Turns the hands too, positive is clockwise. Not confirmed: "
            + "no test has shown that an app turns with it").with { field in
            field.unit = "degrees"
            field.fallback = 0
            field.command = [.argument("degrees")]
        },
        Simulator.seconds("Time of the movement", SimulatorLimits.visionZoomSeconds).with { field in
            field.command = [.option("--duration")]
        },
        Simulator.describe
    ]).with { entry in
        entry.keywords += ["pinch", "scale", "two", "hands", "magnify", "rotate", "rotation"]
        entry.limits = [dwell]
        entry.effect.unproved = "two-hand rotation on Vision Pro is not confirmed"
        entry.examples = [#"{"action":"vision_zoom","token":"T","x":0.5,"y":0.5,"scale":1.5}"#]
        entry.commands = [CommandUse("vision zoom", example: ["0.5", "0.5", "1.5"])]
    }

    static let visionHoverEntry = vision("vision_hover", "On Apple Vision Pro, look at a point without a pinch, to show the highlight", [
        seen(Simulator.position("x")), seen(Simulator.position("y")), Simulator.describe
    ]).with { entry in
        entry.keywords += ["gaze", "eye", "look", "highlight", "focus"]
        entry.examples = [#"{"action":"vision_hover","token":"T","x":0.5,"y":0.5}"#]
        entry.commands = [CommandUse("vision hover", example: ["0.5", "0.5"])]
    }

    // MARK: Head

    private static func meters(_ name: String, _ old: OldSpelling, _ description: String) -> Parameter {
        Parameter(name, .number, description).with { field in
            field.unit = "meters"
            field.old = [old]
            field.command = [.argument(name)]
        }
    }

    private static func angle(_ name: String, _ description: String) -> Parameter {
        Parameter(name, .number, description).with { field in
            field.unit = "degrees"
            field.command = [.argument(name)]
        }
    }

    /// `set` needs every value on MCP. The command takes the two angles as 0 when they are missing, as before.
    private static let place = [
        meters("right_m", "x", "From the starting place. \(HeadSign.right)").with { $0.presence = .required },
        meters("up_m", "y", "From the starting place. \(HeadSign.up)").with { $0.presence = .required },
        meters("forward_m", OldSpelling("z", on: [.simulator], .scaled(-1))
                .saying("\(HeadSign.depth), unlike z of move", unit: "meters"),
               "From the starting place. \(HeadSign.forward). The old z and the z of the command have the other sign")
            .with { field in
            field.presence = .required
            field.command = []
        },
        meters("z", "z", "\(HeadSign.depth), unlike forward_m of move").with { field in
            field.presence = .required
            field.lists = [.command]
        },
        angle("degrees", HeadSign.yaw).with { field in
            field.presence = .required
            field.fallbacks = [.command: 0]
        },
        angle("pitch", HeadSign.pitch).with { field in
            field.presence = .required
            field.fallbacks = [.command: 0]
        }
    ]

    private static let step = [
        meters("right_m", "x", HeadSign.right).with { $0.fallback = 0 },
        meters("up_m", "y", HeadSign.up).with { $0.fallback = 0 },
        meters("forward_m", "z", HeadSign.forward).with { $0.fallback = 0 }
    ]

    private static func turn(_ degrees: String, _ pitch: String) -> [Parameter] {
        [angle("degrees", degrees).with { $0.fallback = 0 }, angle("pitch", pitch).with { $0.fallback = 0 }]
    }

    private static let cameraShape = Shape(by: .selector("op", default: "show"), [
        Variant("show", "Gives the last pose that was sent, not one that was read from the device"),
        Variant("reset", "Back to the starting pose"),
        Variant("set", "A place and a direction in the room", place),
        Variant("move", "A step, seen from the head and level with the floor", step,
                groups: [.some(["right_m", "up_m", "forward_m"])]),
        Variant("turn", "Turn the head in place", turn(HeadSign.yaw, HeadSign.pitch),
                groups: [.some(["degrees", "pitch"])]),
        Variant("orbit", "Go around the point ahead and keep looking at it",
                turn(HeadSign.orbitYaw, HeadSign.orbitPitch) + [
                    Parameter("distance", .number(SimulatorLimits.leastOrbitDistance...SimulatorLimits.open),
                              "To the point ahead").with { field in
                        field.unit = "meters"
                        field.fallback = .number(SimulatorLimits.orbitDistance)
                        field.command = [.option("--distance")]
                    }
                ], groups: [.some(["degrees", "pitch"])])
    ])

    static let visionCameraEntry = vision("vision_camera", "On Apple Vision Pro, move or turn the head in the room", cameraShape).with { entry in
        entry.shape.fields.append(Simulator.describe)
        entry.keywords += ["head", "pose", "position", "viewpoint", "walk", "look", "camera", "around", "left", "right"]
        entry.limits = [Limit("pitch after turn and orbit, up and down", SimulatorLimits.cameraPitch, "degrees")]
        entry.effect = Effect(changes: "a pose that was sent stays until the next one, also in the next session",
                              proves: "the pose was delivered", unproved: "the pose of the device cannot be read")
        entry.examples = [
            #"{"action":"vision_camera","token":"T"}"#,
            #"{"action":"vision_camera","token":"T","op":"move","forward_m":0.5}"#,
            #"{"action":"vision_camera","token":"T","op":"turn","degrees":-30}"#,
            #"{"action":"vision_camera","token":"T","op":"orbit","degrees":45,"distance":2}"#,
            #"{"action":"vision_camera","token":"T","op":"set","right_m":0,"up_m":0.1,"forward_m":0.5,"degrees":20,"pitch":0}"#,
            #"{"action":"vision_camera","token":"T","op":"reset"}"#
        ]
        entry.commands = [
            camera("show"),
            CommandUse("vision camera", preset: ["op": "show"]),
            camera("reset"),
            camera("set", ["0", "0", "0.5", "20", "0"]),
            camera("move", ["0", "0", "0.5"]),
            camera("turn", ["-30"]),
            camera("orbit", ["45", "--distance", "1.5"])
        ]
    }

    private static func camera(_ op: String, _ example: [String] = []) -> CommandUse {
        CommandUse("vision camera \(op)", example: example, preset: ["op": .string(op)])
    }
}
