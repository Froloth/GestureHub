import Darwin
import Foundation
import GestureCore
import SimulatorCoordination
import SimulatorEngine
@testable import SimulatorTurbo
import Testing

@Suite(.watchdog) struct SnapshotCommitTests {
    private func metadata(_ id: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(SimulatorSavedState(name: "snapshot", sourceUDID: id, sourceDeviceName: "fixture",
                                                      deviceTypeIdentifier: "model", runtimeIdentifier: "runtime", createdAt: Date()))
    }

    @Test(arguments: SnapshotCommit.Step.allCases, [true, false])
    func interruptedPublish(_ step: SnapshotCommit.Step, save: Bool) async throws {
        let fm = FileManager.default
        let metadata = save ? try self.metadata("new") : nil
        for terminate in [false, true] {
            let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? fm.removeItem(at: base) }
            let source = base.appendingPathComponent("source")
            let target = base.appendingPathComponent(save ? "snapshot" : "data")
            try fm.createDirectory(at: source, withIntermediateDirectories: true)
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            if save {
                try fm.createDirectory(at: target.appendingPathComponent("data"), withIntermediateDirectories: false)
                try self.metadata("old").write(to: target.appendingPathComponent("metadata.json"))
            }
            try Data("original".utf8).write(to: target.appendingPathComponent("old"))
            try Data("complete".utf8).write(to: source.appendingPathComponent("new"))
            if terminate {
                await #expect(processExitsWith: .exitCode(19)) { [source = source as URL, target = target as URL, metadata = metadata as Data?, step] in
                    try SnapshotCommit.install(from: source, to: target, metadata: metadata, replace: true, after: {
                        if $0 == step { _exit(19) }
                    })
                }
            } else {
                #expect(throws: CancellationError.self) {
                    try SnapshotCommit.install(from: source, to: target, metadata: metadata, replace: true, after: {
                        if $0 == step { throw CancellationError() }
                    })
                }
            }
            if step == .published || step == .cleaned {
                let data = save ? target.appendingPathComponent("data") : target
                #expect(try Data(contentsOf: data.appendingPathComponent("new")) == Data("complete".utf8))
                if save { #expect(try Data(contentsOf: target.appendingPathComponent("metadata.json")) == metadata) }
                #expect(!fm.fileExists(atPath: target.appendingPathComponent("old").path))
            } else {
                #expect(try Data(contentsOf: target.appendingPathComponent("old")) == Data("original".utf8))
            }
            #expect(SimulatorSavedStates.incomplete(in: base).count == (terminate && step != .cleaned ? 1 : 0))
            let expected = step == .published || step == .cleaned ? "new" : "old"
            #expect(SimulatorSavedStates.list(baseDirectory: base).map(\.sourceUDID) == (save ? [expected] : []))
        }
    }

    @Test func save45RetiredCopiesAndOrphanStages() async throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let source = base.appendingPathComponent("source"), target = base.appendingPathComponent("snapshot")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let unknown = base.appendingPathComponent(".incomplete unrecognized")
        try fm.createDirectory(at: unknown, withIntermediateDirectories: false)
        try SnapshotCommit.install(from: source, to: target, metadata: metadata("new"), replace: false, after: { _ in
            #expect(SimulatorSavedStates.incomplete(in: base) == [unknown.lastPathComponent])
        })
        #expect(SimulatorSavedStates.list(baseDirectory: base).count == 1)
        await #expect(processExitsWith: .exitCode(19)) { [target = target as URL] in
            try SnapshotCommit.delete(target) { _exit(19) }
        }
        #expect(SimulatorSavedStates.list(baseDirectory: base).isEmpty)
        #expect(!fm.fileExists(atPath: target.path))
        let abandoned = try #require(SimulatorSavedStates.incomplete(in: base).first { $0 != unknown.lastPathComponent })
        let device = base.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: device, withIntermediateDirectories: false)
        try fm.copyItem(at: base.appendingPathComponent(abandoned), to: device.appendingPathComponent(abandoned))
        #expect(SimulatorSavedStates.incomplete(in: base, devices: base).count == 3)
        try SnapshotCommit.install(from: source, to: target, metadata: metadata("again"), replace: false)
        #expect(SimulatorSavedStates.incomplete(in: base) == [unknown.lastPathComponent])
        #expect(fm.fileExists(atPath: unknown.path))
    }

    @Test func competingPublishAndCancelledClone() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let source = base.appendingPathComponent("source"), target = base.appendingPathComponent("copy")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let winner = Data("winner".utf8)
        #expect(throws: GestureHubError.self) {
            try SnapshotCommit.install(from: source, to: target, metadata: Data(), replace: false, after: { step in
                if step == .prepared { try SnapshotCommit.install(from: source, to: target, metadata: winner, replace: false) }
            })
        }
        #expect(try Data(contentsOf: target.appendingPathComponent("metadata.json")) == winner)
        let cancel = CancellationFlag()
        var calls = 0
        #expect(throws: CancellationError.self) {
            try SnapshotCommit.copy(source, to: target, cancel: cancel) { _ in
                calls += 1
                cancel.cancel()
                throw GestureHubError("clone failed")
            }
        }
        #expect(calls == 1)
    }
}
