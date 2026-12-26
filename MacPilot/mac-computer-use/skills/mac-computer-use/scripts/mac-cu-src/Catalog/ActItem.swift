import Foundation
#if canImport(HubCatalog)
import HubCatalog
#endif

/// The kinds of `actions` in `act`.
enum ActItem: String, CaseIterable, Sendable {
    case click
    case setValue = "set_value"
    case typeText = "type_text"
    case pressKey = "press_key"
    case selectText = "select_text"
    case scroll
    case perform
    case menu
    case clickAt = "click_at"
    case drag
    case wait

    static let shape = Shape(by: .selector("type"), allCases.map(\.variant))

    private var variant: Variant {
        switch self {
        case .click: item("""
            Press an element by its accessibility action, or select its row. With count 2 and the left button, and \
            for an element that has no such action or refuses it, mouse events go to its middle. They are refused \
            when it is scrolled out of view: scroll its area first. When the app does not answer the action in \
            time, the answer says sent, and no other way of clicking is tried. The next actions still run. Read the \
            window before you click again
            """, [Self.element, Self.count, Self.button])
        case .setValue: item("""
            Replace the whole value of a field at once. In the background it is read back where the app \
            allows it: the old value still there is an error, another value is only reported and the next action goes on
            """, [
            Self.element, Parameter("text", .text, required: true)
        ])
        case .typeText: item("""
            Type into the field that has the keyboard focus, key by key. Click or select the field first
            """, [
            Parameter("text", .text, "A line break is the key Return", required: true)
        ])
        case .pressKey: item("Press one key, alone or with modifiers", [Self.key]).with { $0.notes = [.new: """
            Behind another app macOS turns off Copy, Paste, Save and others. When a menu says so and the focus is not \
            in a web page, nothing is sent; in auto, with a receipt, error foreground_readback_required. Else only the \
            sending is known
            """] }
        case .selectText: item("Select the first place in a field that has this text", [
            Self.element, Parameter("text", .string, "Capitals count", required: true)
        ]).with { $0.notes = [.new: "It is read back where the app allows it, and another selection is an error"] }
        case .scroll: item("""
            Scroll the area around an element. When it has a scroll bar and all is visible, that is an error. At its \
            end there is none: the answer has the same number twice, or says only that a wheel event was sent
            """, [
            Self.element, Self.direction, Self.pages
        ]).with { $0.notes = [.macCU: "There the answer nothing to scroll says it, and the next action goes on"] }
        case .perform: item("Do any accessibility action of an element", [
            Self.element,
            Parameter("action", .string, """
                Its name in the brackets [ ] of the tree, with or without AX, such as Increment. Every element may \
                also have ShowMenu and ScrollToVisible, which the tree does not show
                """, required: true)
        ])
        case .menu: item("Choose an item of the menu bar, without a click on the screen", [
            Parameter("path", .list(of: .string, count: 1...MacLimits.open), """
                Titles in the language of the app, from the menu bar down. Whole titles with their …, in any case
                """, required: true)
        ]).with { $0.notes = [.new: "An item that says it is off is an error"] }
        case .clickAt: item("Click a place in the front window with mouse events. \(Self.places)", [
            Self.position("x_px"), Self.position("y_px"), Self.count, Self.button, Self.capture
        ])
        case .drag: item("""
            Drag with the left button in \(MacLimits.dragSteps) quick steps, without a hold and without modifier keys. \
            Both places are in the same front window, and they count as in click_at
            """, [
                Self.position("x_px"), Self.position("y_px"), Self.position("to_x_px"), Self.position("to_y_px"),
                Self.capture.with { $0.description = "As in click_at" }
            ])
        case .wait: item("Rest for a fixed time. It does not look for anything", [
            Parameter("seconds", .number(MacLimits.waitSeconds)).with { field in
                field.unit = "seconds"
                field.fallback = .number(MacLimits.waitDefault)
            }
        ])
        }
    }

    private func item(_ purpose: String, _ fields: [Parameter]) -> Variant {
        Variant(Choice(rawValue), purpose, fields)
    }

    // MARK: Fields

    private static let element = MacTool.element("Its number in the latest tree of this app")

    private static let count = Parameter("count", .integer(1...MacLimits.open), """
        2 is a double click with the left button
        """).with { $0.fallback = 1 }

    private static let button = Parameter("button", .choice(["left", "right"]), "right opens the context menu")
        .with { $0.fallback = "left" }

    /// Alphabetical, so that the text does not change from start to start.
    static let keyNames = namedKeys.keys.sorted { ($0.count, $0) < ($1.count, $1) }
    static let modifierNames = modifierFlags.keys.sorted()

    private static let keyList = keyNames.joined(separator: ", ")
    private static let modifierList = modifierNames.joined(separator: ", ")

    private static let key = Parameter("key", .string, """
        One character, or one of: \(keyList). In front of it, with +, any of: \(modifierList). For example \
        cmd+shift+s. delete is the key Backspace, forwarddelete deletes to the right. Capitals of the names do not count
        """, required: true)

    private static let direction = Parameter("direction", .choice(["up", "down", "left", "right"]), """
        down shows what is further down
        """)
        .with { field in
            field.fallback = "down"
            field.ignoresCase = true
        }

    private static let pages = Parameter("pages", .number(MacLimits.leastPages...MacLimits.open), "How far. Without a usable scroll bar the size of the element counts")
        .with { field in
            field.unit = "visible heights or widths of the area"
            field.fallback = .number(MacLimits.pages)
        }

    /// Accessibility.swift sets the scale and uses it. It belongs to the window of its picture, mac-R17.
    private static let places = """
        Places are pixels of the latest picture of this window. Without one, or after a later answer with guides \
        and no picture, they are points of the window
        """

    /// The old names are those that the code reads.
    private static func position(_ name: String) -> Parameter {
        Parameter(name, .number(0...MacLimits.open), required: true).with { field in
            field.unit = "pixels or points from the top left"
            field.old = [OldSpelling(name.replacingOccurrences(of: "_px", with: ""))]
        }
    }

    private static let capture = Parameter("capture_id", .string, """
        From the answer with the picture of the place. The action is refused when the window moved, changed its size, \
        is another one, or was read or used again. New content alone is not noticed
        """)
}
