import Foundation
import GestureCore
import Testing
@testable import SimulatorEngine
@testable import SimulatorTurbo

private let badNames = ["", " ", ".", ".."]

/// A saved state is one folder directly below the base folder.
private struct SavedFolder {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("saved-names-\(UUID().uuidString)", isDirectory: true)
    var base: URL { parent.appendingPathComponent("saved_states", isDirectory: true) }
    var hasCopy: Bool { FileManager.default.fileExists(atPath: base.appendingPathComponent("kept/data").path) }

    init() throws {
        try FileManager.default.createDirectory(at: base.appendingPathComponent("kept/data"), withIntermediateDirectories: true)
    }

    func refuses(_ call: () throws -> Void) {
        let error = #expect(throws: GestureHubError.self) { try call() }
        #expect(error?.localizedDescription.contains("snapshot name") == true)
        #expect(hasCopy)
    }
}

@Test(arguments: badNames) func savedStatesNeedAName(_ name: String) throws {
    let folder = try SavedFolder(), store = connectionStore()
    defer {
        try? FileManager.default.removeItem(at: folder.parent)
        try? FileManager.default.removeItem(at: store.directory)
    }
    folder.refuses { try SimulatorSavedStates.delete(name: name, baseDirectory: folder.base) }
    folder.refuses {
        _ = try SimulatorSavedStates.restoreChecked(
            name: name, destination: "A", replace: true, bootAfter: false, baseDirectory: folder.base, store: store, caller: .web,
            devices: { Issue.record("Looked for a simulator"); return [] }, create: { _, _ in "" }, data: { _ in folder.base },
            shutdown: { _ in }, boot: { _ in })
    }
}

@Test(.needsSimulatorKit, arguments: badNames) func savingNeedsAName(_ name: String) throws {
    let folder = try SavedFolder(), store = connectionStore()
    defer {
        try? FileManager.default.removeItem(at: folder.parent)
        try? FileManager.default.removeItem(at: store.directory)
    }
    // The device is unknown, so the call cannot reach a simulator.
    let hub = try SimulatorHub()
    folder.refuses {
        _ = try SimulatorSavedStates.save(udid: "unknown-\(UUID().uuidString)", name: name, replace: true, hub: hub,
                                          baseDirectory: folder.base, store: store)
    }
}

@Test func savedStateNamesKeepDots() throws {
    #expect(try SimulatorSavedStates.checkedName("before 1.2") == "before_1.2")
    #expect(try SimulatorSavedStates.checkedName("...") == "...")
}
