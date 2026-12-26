import SimulatorEngine

/// A one-shot command may leave a finger down for a later invocation. A server
/// connection always closes its controllers, even after these individual actions.
package struct OneShotInput {
    private var held = false

    package init() {}

    package mutating func succeeded(_ command: String, action: String) {
        held = (command == "touch" && ["began", "moved"].contains(action))
            || (command == "pointer" && action.lowercased() == "down")
    }

    package func finish(_ controller: DeviceController) {
        if !held { controller.closeInput() }
    }

    package static func controller(booted: Bool, create: () throws -> DeviceController) rethrows -> DeviceController? {
        booted ? try create() : nil
    }
}
