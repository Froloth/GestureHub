import Foundation
@testable import SimulatorTurbo
import Testing

struct SavedCopyNameTests {
    /// The app asks before it replaces a copy, so the name on disk decides, not the typed one.
    @Test func aTakenNameIsFoundUnderTheNameOnDisk() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(try SimulatorSavedStates.existingCopy(for: "a b", baseDirectory: base) == nil)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("a_b"), withIntermediateDirectories: true)
        #expect(try SimulatorSavedStates.existingCopy(for: "a b", baseDirectory: base) == "a_b")
        #expect(try SimulatorSavedStates.existingCopy(for: "a_b", baseDirectory: base) == "a_b")
        #expect(try SimulatorSavedStates.existingCopy(for: "a", baseDirectory: base) == nil)
        #expect(throws: (any Error).self) { try SimulatorSavedStates.existingCopy(for: "..", baseDirectory: base) }
    }
}
