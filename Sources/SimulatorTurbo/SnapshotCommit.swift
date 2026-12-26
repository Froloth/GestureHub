import Darwin
import Foundation
import GestureCore
import SimulatorEngine
import SimulatorCoordination
import SimBridge

/// The staging name contains a space, which can never occur in a checked snapshot name.
/// A crash leaves a recognizable sibling, never a partial destination.
enum SnapshotCommit {
    enum Step: String, CaseIterable, Codable, Sendable { case staging, copied, prepared, published, cleaned }
    static let prefix = ".incomplete "

    private static func stage(in parent: URL) throws -> URL {
        let pid = getpid()
        guard let start = ProcessLiveness.startTime(of: pid) else { throw GestureHubError("Cannot identify the snapshot writer.") }
        return parent.appendingPathComponent("\(prefix)\(pid) \(start) \(UUID().uuidString)", isDirectory: true)
    }

    /// Unknown names are visible for manual recovery, never candidates for automatic removal.
    static func inactive(in parent: URL, sweep: Bool = false) -> [String] {
        let fm = FileManager.default
        let children = (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
        return children.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasPrefix(prefix) else { return nil }
            let fields = name.dropFirst(prefix.count).split(separator: " ", omittingEmptySubsequences: false)
            guard fields.count == 3, let pid = Int32(fields[0]), pid > 0,
                  let start = Double(fields[1]), start.isFinite, start > 0,
                  UUID(uuidString: String(fields[2])) != nil else { return name }
            guard !ProcessLiveness.isAlive(pid: pid, start: start) else { return nil }
            if sweep { try? fm.removeItem(at: url) }
            return name
        }
    }

    static func delete(_ url: URL, afterRename: () throws -> Void = {}) throws {
        let retired = try stage(in: url.deletingLastPathComponent())
        guard renamex_np(url.path, retired.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try afterRename()
        try FileManager.default.removeItem(at: retired)
    }

    static func preflight(_ destination: URL, replace: Bool) throws {
        let parent = destination.deletingLastPathComponent()
        let volume = try parent.resourceValues(forKeys: [.volumeSupportsExclusiveRenamingKey, .volumeSupportsSwapRenamingKey])
        guard volume.volumeSupportsExclusiveRenaming == true, !replace || volume.volumeSupportsSwapRenaming == true else {
            throw GestureHubError("The volume at \(parent.path) cannot install this snapshot atomically.")
        }
    }

    static func waitForDevice(_ id: String, shutdown: Bool, cancel: CancellationFlag?,
                              devices: () -> [GHSimDeviceInfo]) throws -> GHSimDeviceInfo {
        for attempt in 0...20 {
            try cancel?.check()
            if let device = devices().first(where: { $0.udid == id }), !shutdown || device.stateName == "Shutdown" { return device }
            if attempt < 20 { GestureRunner.sleep(for: 0.05, cancel: cancel) }
        }
        throw GestureHubError("Simulator \(id) did not reach \(shutdown ? "Shutdown" : "the device list").")
    }

    /// Both copy directions must still own the device and see Shutdown at publication.
    static func publish(_ id: String, token: String, store: LeaseStore, devices: () -> [GHSimDeviceInfo],
                        source: URL, destination: URL, metadata: Data? = nil, replace: Bool, cancel: CancellationFlag?,
                        validate: () throws -> Void = {}, afterCopy: () throws -> Void = {},
                        restart: () throws -> Void = {}) throws {
        var published = false
        do {
            try install(from: source, to: destination, metadata: metadata, replace: replace, cancel: cancel, verify: {
                try validate()
                _ = try waitForDevice(id, shutdown: true, cancel: cancel, devices: devices)
                try store.authorize(.command, udid: id, intent: .operate, token: token)
            }, after: { step in
                if step == .copied { try afterCopy() }
                if step == .published { published = true }
            })
            try restart()
        } catch {
            let state = devices().first { $0.udid == id }?.stateName ?? "unknown"
            let status = state == "Shutdown" ? "Simulator \(id) is off." : "Simulator \(id) state is \(state)."
            if published {
                let effect = metadata == nil ? "data of \(id) replaced" : "saved copy \(destination.lastPathComponent) written"
                throw PartialChange(applied: [effect, status], cause: error)
            }
            throw GestureHubError("\(error.localizedDescription) The old data are unchanged. \(status)")
        }
    }

    static func install(from source: URL, to destination: URL, metadata: Data? = nil, replace: Bool,
                        cancel: CancellationFlag? = nil, verify: () throws -> Void = {},
                        after: (Step) throws -> Void = { _ in }) throws {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        let stage = try stage(in: parent)
        let item = stage.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        try cancel?.check()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        _ = inactive(in: parent, sweep: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        try after(.staging)
        if metadata != nil { try fm.createDirectory(at: item, withIntermediateDirectories: false) }
        let data = metadata == nil ? item : item.appendingPathComponent("data", isDirectory: true)
        try copy(source, to: data, cancel: cancel)
        try after(.copied)
        try metadata?.write(to: item.appendingPathComponent("metadata.json"), options: .atomic)
        try after(.prepared)
        try cancel?.check()
        try verify()
        try cancel?.check()
        if renamex_np(item.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
            let failure = errno
            guard failure == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
            guard replace else {
                throw GestureHubError("A saved copy named \(destination.lastPathComponent) already exists. Choose another name or explicitly allow replacement.")
            }
            try verify()
            try cancel?.check()
            guard renamex_np(item.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        try after(.published)
        do { try fm.removeItem(at: stage) } catch {
            throw GestureHubError("Installed \(destination.lastPathComponent). Could not remove \(stage.path).")
        }
        try after(.cleaned)
    }

    static func copy(_ source: URL, to data: URL, cancel: CancellationFlag?,
                     run: ([String]) throws -> Void = { _ = try Shell.run("/bin/cp", $0) }) throws {
        try cancel?.check()
        do {
            try run(["-cR", source.path, data.path])
        } catch {
            try cancel?.check()
            if FileManager.default.fileExists(atPath: data.path) { try FileManager.default.removeItem(at: data) }
            try cancel?.check()
            try run(["-R", source.path, data.path])
        }
        try cancel?.check()
    }
}
