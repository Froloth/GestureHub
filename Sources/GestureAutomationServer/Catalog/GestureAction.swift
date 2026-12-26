import GestureCore
import HubCatalog

/// The actions of the tool `gesture`.
enum GestureAction: String, CaseIterable, Sendable {
    case tap
    case longPress = "long_press"
    case drag
    case swipe
    case pinch
    case rotate
    case edgeSwipe = "edge_swipe"
    case touch
    case visionTap = "vision_tap"
    case visionDrag = "vision_drag"
    case visionZoom = "vision_zoom"
    case visionHover = "vision_hover"
    case visionCamera = "vision_camera"

    var entry: Entry {
        switch self {
        case .tap: Self.tapEntry
        case .longPress: Self.longPressEntry
        case .drag: Self.dragEntry
        case .swipe: Self.swipeEntry
        case .pinch: Self.pinchEntry
        case .rotate: Self.rotateEntry
        case .edgeSwipe: Self.edgeSwipeEntry
        case .touch: Self.touchEntry
        case .visionTap: Self.visionTapEntry
        case .visionDrag: Self.visionDragEntry
        case .visionZoom: Self.visionZoomEntry
        case .visionHover: Self.visionHoverEntry
        case .visionCamera: Self.visionCameraEntry
        }
    }

    static let sent = "the touches were delivered; not that the app reacted. Use describe true or inspect wait"

    // MARK: One place

    private static func middle(_ name: String) -> Parameter {
        Simulator.position(name, required: false).with { field in
            field.presence = .requiredOn([.legacy, .command])
            field.fallbacks = [.web: 0.5]
        }
    }

    private static let tapEntry = Entry.simulator("gesture", "tap", "Touch a point or an element, once or repeatedly, including a double tap", Shape([
        middle("x"), middle("y"),
        Simulator.target,
        Simulator.onlyCommand(Parameter("timeout", .number(0...SimulatorLimits.open), "Wait up to this long for the element before tapping. Without it tap immediately").with { field in
            field.unit = "seconds"
            field.command = [.option("--timeout")]
        }),
        Simulator.fingers.with { $0.excludes = ["target"] },
        Parameter("taps", .integer(SimulatorLimits.taps), "2 is a double tap").with { field in
            field.fallback = 1
            field.excludes = ["target"]
            field.command = [.option("--taps")]
        },
        Simulator.seconds("Time on the screen", GestureDefault.tap.pressDuration).with { $0.excludes = ["target"] },
        Simulator.spacing(GestureDefault.tap),
        Simulator.describe
    ], groups: [.one([["x", "y"], ["target"]])]), legacy: "tap").with { entry in
        entry.lists.insert(.web)
        entry.old.append(OldName("tap", on: [.web], takes: ["x", "y", "fingers"]))
        entry.keywords += ["press", "click", "button", "select", "choose", "changed", "coordinates", "point"]
        entry.effect = Effect(proves: sent)
        entry.notes = Simulator.touchNotes()
        entry.distinctions = [Distinction("inspect ax_action", "presses an element without a touch, also outside the screen")]
        entry.examples = [#"{"action":"tap","token":"T","target":{"label":"Continue"},"describe":true}"#,
                          #"{"action":"tap","token":"T","x":0.5,"y":0.9}"#]
        entry.commands = [
            CommandUse("tap", example: ["0.5", "0.9", "--taps", "2"], takes: ["x", "y", "fingers", "taps", "spacing"]),
            CommandUse("ax tap", example: ["--label", "Continue"], takes: ["target", "timeout"])
        ]
    }

    private static let longPressEntry = Entry.simulator("gesture", "long_press", "Touch a point and hold", [
        Simulator.position("x"), Simulator.position("y"),
        Simulator.seconds("Time on the screen", SimulatorLimits.longPressSeconds).with { $0.command = [.option("--duration")] },
        Simulator.fingers,
        Simulator.spacing(GestureDefault.longPress),
        Simulator.describe
    ], legacy: "long_press").with { entry in
        entry.keywords += ["hold", "context", "menu", "longpress"]
        entry.effect = Effect(proves: sent)
        entry.notes = Simulator.touchNotes()
        entry.examples = [#"{"action":"long_press","token":"T","x":0.5,"y":0.4,"seconds":1.5}"#]
        entry.commands = [CommandUse("longpress", example: ["0.5", "0.4", "--duration", "1.5"])]
    }

    // MARK: Paths

    private static let dragEntry = Entry.simulator("gesture", "drag", "Move fingers from one point to another", [
        Simulator.start("x").with { $0.fallbacks = [.web: 0.5] }, Simulator.start("y").with { $0.fallbacks = [.web: 0.7] },
        Simulator.end("x").with { $0.fallbacks = [.web: 0.5] }, Simulator.end("y").with { $0.fallbacks = [.web: 0.3] },
        Simulator.fingers,
        Simulator.seconds("Time of the movement", GestureDefault.drag.duration).with { field in
            field.fallbacks = [.web: .number(SimulatorLimits.webDragSeconds)]
            field.command = [.option("--duration")]
        },
        Parameter("hold_before_move", .number(0...SimulatorLimits.longestInputDuration), "Holds first, which picks up an item").with { field in
            field.unit = "seconds"
            field.fallback = .number(GestureDefault.drag.holdBefore)
            field.lists = [.new, .command]
            field.command = [.option("--hold")]
        },
        Simulator.spacing(GestureDefault.drag),
        Simulator.easing(GestureDefault.drag),
        Simulator.describe
    ], legacy: "drag").with { entry in
        entry.lists.insert(.web)
        entry.old.append(OldName("drag", on: [.web], takes: ["x", "y", "x2", "y2", "fingers"]))
        entry.keywords += ["pan", "move", "slider", "drop", "reorder", "pick", "item"]
        entry.effect = Effect(proves: sent)
        entry.notes = Simulator.touchNotes()
        entry.limits = [Limit("rest at the end, so that a list does not go on by itself", GestureDefault.drag.holdAfter, "s")]
        entry.examples = [
            #"{"action":"drag","token":"T","x":0.5,"y":0.7,"x2":0.5,"y2":0.3}"#,
            #"{"action":"drag","token":"T","x":0.3,"y":0.4,"x2":0.7,"y2":0.6,"hold_before_move":0.8}"#
        ]
        entry.commands = [CommandUse("drag", example: ["0.5", "0.7", "0.5", "0.3", "--hold", "0.8"])]
    }

    private static let swipeEntry = Entry.simulator("gesture", "swipe", "Flick in a direction, to scroll or turn a page", Shape([
        Parameter("direction", .cases(of: SwipeDirection.self), "Where the finger moves on the portrait screen, also "
            + "after a rotation. up shows what is further down", required: true).with { field in
            field.command = [.argument("direction")]
        },
        middle("x", 0, GestureDefault.swipe.center.x),
        middle("y", 1, GestureDefault.swipe.center.y),
        distance(GestureDefault.swipe),
        Simulator.fingers,
        Simulator.movement(GestureDefault.swipe),
        Simulator.spacing(GestureDefault.swipe),
        Simulator.easing(GestureDefault.swipe),
        Simulator.describe
    ], groups: [.together(["x", "y"])]), legacy: "swipe").with { entry in
        entry.keywords += ["scroll", "flick", "page", "list"]
        entry.effect = Effect(proves: sent)
        entry.notes = Simulator.touchNotes()
        entry.examples = [#"{"action":"swipe","token":"T","direction":"up"}"#]
        entry.commands = [CommandUse("swipe", example: ["up", "--at", "0.5", "0.6", "--distance", "0.4"])]
    }

    private static func middle(_ name: String, _ index: Int, _ fallback: Double) -> Parameter {
        Simulator.position(name, "Middle of the path, not its start", required: false).with { field in
            field.fallback = .number(fallback)
            field.command = [.part("--at", index)]
        }
    }

    private static func distance(_ spec: GestureSpec) -> Parameter {
        Parameter("distance", .number(0...SimulatorLimits.open), "Length of the path, also up and down").with { field in
            field.unit = "fraction of the screen width"
            field.fallback = .number(spec.distance)
            field.command = [.option("--distance")]
        }
    }

    private static let edgeSwipeEntry = Entry.simulator(
        "gesture", "edge_swipe", "Swipe in from an edge of the screen: home, Notification Center, back", [
            Parameter("edge", .cases(of: ScreenEdge.self), "Where the finger starts on the portrait screen, also after a "
                + "rotation", required: true).with { field in
                field.command = [.argument("edge")]
            },
            Parameter("at", .number(0...1), "Place along the edge, from the left or the top").with { field in
                field.unit = "fraction of the edge"
                field.fallback = .number(GestureDefault.edgeSwipe.center.x)
                field.lists = [.new, .command]
                field.command = [.option("--at")]
            },
            distance(GestureDefault.edgeSwipe).with { $0.lists = [.new, .command] },
            Simulator.movement(GestureDefault.edgeSwipe),
            Simulator.easing(GestureDefault.edgeSwipe, "The system ignores a swipe that is slow at the end"),
            Simulator.describe
        ], legacy: "edge_swipe").with { entry in
        entry.keywords += ["home", "back", "notification", "control", "center", "system"]
        entry.effect = Effect(proves: sent)
        entry.notes = Simulator.touchNotes()
        entry.notes[.new, default: ""] += ". The app switcher does not open this way: use input button home twice. On an iPhone or iPad a person can "
            + "click 앱 전환기 in the device tab of GestureHub"
        entry.examples = [#"{"action":"edge_swipe","token":"T","edge":"bottom"}"#]
        entry.commands = [CommandUse("edge", example: ["top", "--at", "0.9", "--distance", "0.5"])]
    }

    // MARK: Two fingers

    private static func radius(_ name: String, _ description: String, _ fallback: Double) -> Parameter {
        Parameter(name, .number(0...SimulatorLimits.open), description, required: true).with { field in
            field.unit = "distance of each finger from the middle, fraction of the screen width"
            field.fallbacks = [.command: .number(fallback)]
            field.lists = [.new, .simulator, .legacy, .command]
            field.command = [.option("--\(name)")]
        }
    }

    private static let pinchEntry = Entry.simulator("gesture", "pinch", "Pinch to zoom", [
        Simulator.position("x", "Middle").with { $0.fallbacks = [.web: 0.5] },
        Simulator.position("y", "Middle").with { $0.fallbacks = [.web: 0.5] },
        // The page has one number for a pinch.
        Parameter("scale", .number(0...SimulatorLimits.open, not: [0]), "1 and more zooms in").with { field in
            field.fallbacks = [.web: 1.5]
            field.lists = [.web]
        },
        radius("from", "At the start", GestureDefault.pinch.startRadius),
        radius("to", "At the end. Larger than from zooms in", GestureDefault.pinch.endRadius),
        Simulator.pairedFingers,
        Simulator.movement(GestureDefault.pinch),
        Simulator.easing(GestureDefault.pinch),
        Simulator.describe
    ], legacy: "pinch").with { entry in
        entry.lists.insert(.web)
        entry.old.append(OldName("pinch", on: [.web], takes: ["x", "y", "fingers", "scale"]))
        entry.keywords += ["zoom", "scale", "magnify", "two"]
        entry.effect = Effect(proves: sent)
        entry.notes = Simulator.touchNotes(multi: true)
        entry.examples = [#"{"action":"pinch","token":"T","x":0.5,"y":0.5,"from":0.08,"to":0.28}"#]
        entry.commands = [CommandUse("pinch", example: ["0.5", "0.5", "--from", "0.28", "--to", "0.08"])]
    }

    private static let rotateEntry = Entry.simulator("gesture", "rotate", "Turn two fingers", [
        Simulator.position("x", "Middle"), Simulator.position("y", "Middle"),
        Parameter("degrees", .number, "Positive is clockwise", required: true).with { field in
            field.unit = "degrees"
            field.fallbacks = [.command: .number(GestureDefault.rotate.rotation)]
            field.command = [.option("--degrees")]
        },
        Simulator.pairedFingers,
        Simulator.onlyCommand(radius("radius", "", GestureDefault.rotate.startRadius)),
        Simulator.movement(GestureDefault.rotate),
        Simulator.easing(GestureDefault.rotate),
        Simulator.describe
    ], legacy: "rotate_gesture").with { entry in
        entry.keywords += ["rotation", "turn", "twist", "two"]
        entry.effect = Effect(proves: sent)
        entry.notes = Simulator.touchNotes(multi: true)
        entry.examples = [#"{"action":"rotate","token":"T","x":0.5,"y":0.5,"degrees":90}"#]
        entry.commands = [CommandUse("rotate", example: ["0.5", "0.5", "--degrees", "90"])]
    }

    // MARK: Raw touches

    private static let touchEntry = Entry.simulator(
        "gesture", "touch", "Send one state of the fingers, to build a path that no other action has", [
            Parameter("phase", .choice(["began", "moved", "ended"]), "began, then moved, then ended", required: true).with { field in
                field.command = [.argument("phase")]
            },
            Parameter("points", .list(of: .object([Simulator.position("x"), Simulator.position("y")]),
                                      count: SimulatorLimits.fingers), "One for each finger. More than 1 is made for "
                + Simulator.names(Simulator.touched(multi: true)), required: true).with { field in
                field.command = [.rest("x,y")]
                field.separator = ","
            },
            Simulator.onlyCommand(Parameter("edge", .integer(0...4), "0 none, 1 top, 2 bottom, 3 left, 4 right").with { field in
                field.fallback = 0
                field.command = [.option("--edge-raw")]
            }),
            Simulator.describe
        ], legacy: "touch").with { entry in
        entry.keywords += ["raw", "finger", "custom", "path", "multitouch"]
        entry.effect = Effect(changes: "the fingers stay on the screen until ended", proves: sent)
        entry.notes = Simulator.touchNotes()
        entry.examples = [#"{"action":"touch","token":"T","phase":"began","points":[{"x":0.4,"y":0.5},{"x":0.6,"y":0.5}]}"#]
        entry.notes[.command, default: ""] += " For a hold across commands, give the same --udid or --lease each time."
        entry.commands = [CommandUse("touch", example: ["began", "0.4,0.5", "0.6,0.5"])]
    }
}
