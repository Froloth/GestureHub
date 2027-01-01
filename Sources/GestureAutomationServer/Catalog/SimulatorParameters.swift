import GestureCore
import HubCatalog
import SimulatorEngine

/// The lists that serve the simulator tools, and parameters that several of them share.
enum Simulator {
    static let mcp: Set<ToolList> = [.new, .simulator]
    static let allMCP: Set<ToolList> = [.new, .simulator, .legacy]
    static let old: Set<ToolList> = [.simulator, .legacy]

    static let token = Parameter("token", .string).with { field in
        field.presence = .requiredOn(allMCP)
        field.isLease = true
    }

    /// What `SimulatorAXDeltaStore` gives without `full`.
    static let changes = "what changed since the last describe of your connection, or the whole tree: the first time, after a new screen size, "
        + "when more than 40% changed, or when the changes are not shorter"

    /// Only where the result can really show the change.
    static let describe = Parameter("describe", .boolean, "Adds the accessibility tree \(SimulatorLimits.describeDelay) s after the "
        + "action: \(changes)").with { field in
        field.fallback = false
        field.lists = mcp
    }

    static let fingers = fingers(SimulatorLimits.fingers, 1)
    static let pairedFingers = fingers(SimulatorLimits.pairedFingers, 2)

    private static func fingers(_ range: ClosedRange<Double>, _ fallback: Int) -> Parameter {
        let more = fallback == 1 ? "More than 1 is made for \(names(touched(multi: true)))" : ""
        return Parameter("fingers", .integer(range), more).with { field in
            field.fallback = .integer(fallback)
            field.command = [.option("--fingers")]
        }
    }

    // MARK: Device families

    /// The families whose screen takes touches, from the built-in device catalog. Apple Vision Pro is left out: it is
    /// made for the eyes and hands of the vision actions. Nobody measured what a touch does on the other families, so
    /// this is a text and no refusal.
    static func touched(multi: Bool) -> [DeviceFamily] {
        DeviceCatalog.builtin.families.filter { rule in
            (multi ? rule.capabilities.multiTouch : rule.capabilities.touch) == true
        }.map(\.deviceFamily).filter { $0 != .vision }
    }

    static func names(_ families: [DeviceFamily]) -> String { families.map(\.label).joined(separator: ", ") }

    /// For which devices a touch is made, and the way for the others in the words of each list.
    static func touchNotes(multi: Bool = false) -> [ToolList: String] {
        let made = "Made for \(names(touched(multi: multi)))"
        func note(_ remote: String, _ look: String) -> String {
            "\(made). Apple TV: \(remote). Apple Vision Pro: \(look)"
        }
        let look = multi ? "gesture vision_zoom" : "gesture vision_tap and vision_drag"
        let control = note("input control with control remote", look)
        return [
            .new: control, .simulator: control,
            .legacy: note("device_control with control remote", "\(look), which this list does not have"),
            .command: note("gesturectl remote", multi ? "gesturectl vision zoom" : "gesturectl vision tap and vision drag")
        ]
    }

    // MARK: Positions

    /// Every x and y means the same.
    static let screen = "fraction 0-1 of the portrait screen, not pixels"

    /// The view of an Apple Vision Pro does not turn, so it has no portrait screen.
    static let view = "fraction 0-1 of the view, from the top left, not pixels"

    static func position(_ name: String, _ description: String = "", required: Bool = true) -> Parameter {
        Parameter(name, .number(0...1), description, required: required).with { field in
            field.unit = screen
            field.command = [.argument(name)]
        }
    }

    /// The start of a path. The old lists have two names for it: `x1` on both, and `x` where the key was optional.
    static func start(_ name: String) -> Parameter {
        position(name, "Start").with { field in
            field.old = [OldSpelling(name + "1", on: [.simulator], keepsName: true),
                         OldSpelling(name + "1", on: [.legacy, .web])]
            field.command = [.argument(name + "1")]
        }
    }

    static func end(_ name: String) -> Parameter { position(name + "2", "End") }

    // MARK: Options that only the command has

    static func onlyCommand(_ field: Parameter) -> Parameter { field.with { $0.lists = [.command] } }

    /// Languages for reading text in a picture. The default differs by action.
    static func languages(_ fallback: String) -> Parameter {
        Parameter("languages", .list(of: .string, count: 1...SimulatorLimits.open),
                  "Languages to read, such as de or zh-Hans, in order of preference. A wrong one lists all. " + fallback)
            .with { $0.lists = [.new] }
    }

    /// The default differs by gesture.
    static func easing(_ spec: GestureSpec, _ note: String = "") -> Parameter {
        let text = "Speed curve of the movement" + (note.isEmpty ? "" : ". \(note)")
        return onlyCommand(Parameter("easing", .cases(of: Easing.self), text).with { field in
            field.fallback = .string(spec.easing.rawValue)
            field.command = [.option("--easing")]
        })
    }

    static func spacing(_ spec: GestureSpec) -> Parameter {
        onlyCommand(Parameter("spacing", .number(0...SimulatorLimits.open), "Between fingers side by side").with { field in
            field.unit = "fraction of the screen width"
            field.fallback = .number(spec.spacing)
            field.command = [.option("--spacing")]
        })
    }

    /// The time of the movement, where only the command can set it.
    static func movement(_ spec: GestureSpec) -> Parameter {
        onlyCommand(seconds("Time of the movement", spec.duration).with { $0.command = [.option("--duration")] })
    }

    static func seconds(_ description: String, _ fallback: Double) -> Parameter {
        Parameter("seconds", .number(0...SimulatorLimits.longestInputDuration), description).with { field in
            field.unit = "seconds"
            field.fallback = .number(fallback)
        }
    }

    // MARK: An element

    private static func condition(_ name: String, _ description: String) -> Parameter {
        Parameter(name, .string, description).with { $0.command = [.option("--\(name)")] }
    }

    /// The keys of `SimulatorAXQuery`.
    static let element = Shape([
        condition("label", ""),
        condition("identifier", ""),
        condition("value", ""),
        condition("role", "With or without AX, such as Button"),
        condition("text", "In label, identifier or value"),
        Parameter("index", .integer(SimulatorLimits.axIndex), "The number in the tree of elements, which has at most "
            + "\(SimulatorLimits.treeElements)").with { field in
            field.command = [.option("--index")]
        },
        Parameter("exact", .boolean, "Whole text instead of a part. Case never counts").with { field in
            field.fallback = false
            field.command = [.flag("--exact", saying: "whole texts instead of parts. Case never counts")]
        }
    ], groups: [.some(["label", "identifier", "value", "role", "text", "index"])])

    static let target = Parameter("target", .object(element), "An element of the accessibility tree. All fields that are given must match, "
        + "and a match wholly on the screen is taken before one partly visible").with { field in
        field.lists = [.new, .simulator, .command]
        field.command = [.inside]
    }

    static let requiredTarget = target.with { $0.presence = .required }

    static let bundleID = Parameter("bundle_id", .string, "Bundle identifier of the app", required: true).with { field in
        field.command = [.argument("bundle-id")]
    }
}

extension Entry {
    /// An action on a leased simulator. `legacy` is its name among the 41 old tools.
    static func simulator(_ tool: String, _ action: String, _ purpose: String, _ shape: Shape = [],
                          legacy: String? = nil) -> Entry {
        var shape = shape
        shape.fields.insert(Simulator.token, at: 0)
        return Entry(tool, action, purpose, shape).with { entry in
            entry.lists = legacy == nil ? Simulator.mcp : Simulator.allMCP
            entry.old = legacy.map { [OldName($0, on: [.legacy])] } ?? []
            entry.needs = [.lease]
            entry.keywords = ["iPhone", "iPad", "Apple Watch", "simulator"]
        }
    }
}
