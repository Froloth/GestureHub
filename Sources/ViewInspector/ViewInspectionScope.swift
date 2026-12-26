import Foundation
import Darwin

/// A Simulator boot is the kernel lifetime of its own `launchd_sim`, not an object pointer.
public struct ViewInspectorBootIdentity: Equatable {
    public let deviceID: String, pid: Int32, seconds, microseconds: UInt64, executable: String
    /// `device:pid:seconds:microseconds:executable`. The capture helper parses this exact form.
    public var key: String { "\(deviceID):\(pid):\(seconds):\(microseconds):\(executable)" }

    public init(deviceID: String, pid: Int32, seconds: UInt64, microseconds: UInt64, executable: String) {
        self.deviceID = deviceID; self.pid = pid; self.seconds = seconds; self.microseconds = microseconds; self.executable = executable
    }
    public static func deviceID(in bytes: [UInt8]) -> String? { try? ViewTargetIdentity.deviceID(in: bytes) }

    /// Reads one PID and accepts it only when it is a live `launchd_sim` owned by the current user.
    public static func read(pid: Int32) -> Self? {
        let sys = ViewTargetIdentity.Reads.system
        func info() -> proc_bsdinfo? { (try? sys.status(pid)).flatMap { $0.pbi_uid == getuid() && $0.pbi_status != 5 ? $0 : nil } }
        guard pid > 0, let before = info(), let exe = try? sys.path(pid), (exe as NSString).lastPathComponent == "launchd_sim",
              let args = try? sys.arguments(pid), let device = deviceID(in: args), let after = info(),
              before.pbi_start_tvsec == after.pbi_start_tvsec, before.pbi_start_tvusec == after.pbi_start_tvusec else { return nil }
        return Self(deviceID: device, pid: pid, seconds: after.pbi_start_tvsec, microseconds: after.pbi_start_tvusec, executable: exe)
    }
    /// Finds the single `launchd_sim` of the selected device. Zero or several matches return `nil`.
    public static func current(deviceID: String) -> Self? {
        guard let wanted = UUID(uuidString: deviceID)?.uuidString else { return nil }
        let needed = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard needed > 0, needed <= 1_048_576 else { return nil }
        var pids = [Int32](repeating: 0, count: Int(needed) / MemoryLayout<Int32>.size + 128)
        let cap = Int32(pids.count * MemoryLayout<Int32>.size)
        let count = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, cap)
        guard count > 0, count < cap else { return nil }
        let matches = pids.prefix(Int(count) / MemoryLayout<Int32>.size).compactMap { pid -> Self? in
            var name = [CChar](repeating: 0, count: 64)
            guard pid > 0, proc_name(pid, &name, 64) > 0, String(cString: name) == "launchd_sim",
                  let id = read(pid: pid), id.deviceID == wanted else { return nil }
            return id
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

/// What a capture is bound to on the host side: one device boot, one display, one presentation and
/// one runtime. Equal scopes never replace a fresh observation before a capture or an edit.
public struct ViewInspectionScope: Equatable {
    public let deviceID, bootIdentity, displayID, presentation, runtime: String
    /// Advances every time any other field changes for this device (see `ViewInspectionHostLedger`).
    public let generation: UInt64

    public init(deviceID: String, bootIdentity: String, displayID: String, presentation: String, runtime: String, generation: UInt64) {
        self.deviceID = deviceID; self.bootIdentity = bootIdentity; self.displayID = displayID
        self.presentation = presentation; self.runtime = runtime; self.generation = generation
    }

    /// Strict decoder for the scope the helper returns with a capture.
    public init(wire: [String: Any]) throws {
        guard Set(wire.keys) == ["deviceID", "bootIdentity", "displayID", "presentation", "generation", "runtime"],
              let n = wire["generation"] as? NSNumber, !n.isJSONBool, !n.isJSONFloat,
              !n.stringValue.hasPrefix("-"), let generation = UInt64(n.stringValue) else {
            throw ViewInspectorError("Invalid inspection scope generation or fields.")
        }
        func text(_ k: String) throws -> String {
            guard let v = wire[k] as? String, !v.isEmpty, v.utf8.count <= 1024 else { throw ViewInspectorError("Invalid inspection scope identity.") }
            return v
        }
        deviceID = try text("deviceID"); bootIdentity = try text("bootIdentity"); displayID = try text("displayID")
        presentation = try text("presentation"); runtime = try text("runtime"); self.generation = generation
    }

    /// The form sent with a capture request.
    public var wire: [String: Any] {
        ["deviceID": deviceID, "bootIdentity": bootIdentity, "displayID": displayID,
         "presentation": presentation, "generation": generation, "runtime": runtime]
    }
    /// The form sent with a SwiftUI recording preparation request (no display field).
    var recordingWire: [String: Any] {
        ["deviceID": deviceID, "bootIdentity": bootIdentity, "presentation": presentation, "generation": generation, "runtime": runtime]
    }
}

/// Runtime identity helpers. A runtime is named by its identifier and build, never by a display name.
public enum ViewInspectorRuntime {
    public static func fingerprint(identifier: Any?, build: Any?) -> String? {
        func tok(_ raw: Any?, _ max: Int) -> String? {
            guard let s = raw as? String, !s.isEmpty, s.utf8.count < max, !s.contains("|"),
                  s.unicodeScalars.allSatisfy({ $0.isASCII && !CharacterSet.controlCharacters.contains($0) }) else { return nil }
            return s
        }
        guard let id = tok(identifier, 256), let b = tok(build, 64) else { return nil }
        return "\(id)|\(b)"
    }
    /// Reads only the build number under the given runtime root. Anything unexpected returns `nil`.
    public static func build(root: URL) -> (build: String, source: URL)? {
        guard root.isFileURL, root.path.hasPrefix("/") else { return nil }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let src = base.appendingPathComponent("System/Library/CoreServices/SystemVersion.plist").resolvingSymlinksInPath().standardizedFileURL
        guard src.path.hasPrefix(base.path + "/"), let meta = try? src.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              meta.isRegularFile == true, let sz = meta.fileSize, (1...65536).contains(sz),
              let fh = try? FileHandle(forReadingFrom: src) else { return nil }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 65537), (1...65536).contains(data.count),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let build = plist["ProductBuildVersion"] as? String, build.utf8.count < 64,
              build.range(of: #"\A[0-9]+[A-Z][0-9]+[a-z]?\z"#, options: .regularExpression) != nil else { return nil }
        return (build, src)
    }
}

/// Keeps one scope per device and advances its generation when the boot, display, presentation or
/// runtime changes. Generations persist across inspector window close and reopen.
public final class ViewInspectionHostLedger {
    public static let shared = ViewInspectionHostLedger()
    private struct Record: Equatable { let boot, displayID, presentation, runtime: String }
    private let lock = NSLock()
    private var records: [String: Record] = [:], scopes: [String: ViewInspectionScope] = [:], generation: UInt64 = 0

    public init() {}

    public func invalidate(deviceID: String) {
        lock.withLock { records.removeValue(forKey: deviceID); scopes.removeValue(forKey: deviceID) }
    }
    public func current(deviceID: String) -> ViewInspectionScope? { lock.withLock { scopes[deviceID] } }

    /// Records an observation and returns its scope. An unchanged observation keeps its generation.
    public func observe(boot: ViewInspectorBootIdentity, displayID: String, presentation: String, runtime: String) throws -> ViewInspectionScope {
        guard !displayID.isEmpty, !presentation.isEmpty, !runtime.isEmpty else {
            invalidate(deviceID: boot.deviceID); throw ViewInspectorError("Inspection scope identity is incomplete.")
        }
        let record = Record(boot: boot.key, displayID: displayID, presentation: presentation, runtime: runtime)
        return lock.withLock {
            if records[boot.deviceID] != record || scopes[boot.deviceID] == nil {
                generation &+= 1; records[boot.deviceID] = record
                scopes[boot.deviceID] = ViewInspectionScope(deviceID: boot.deviceID, bootIdentity: boot.key, displayID: displayID,
                                                            presentation: presentation, runtime: runtime, generation: generation)
            }
            return scopes[boot.deviceID]!
        }
    }

    /// Observes the selected device from scratch: its `launchd_sim` lifetime and its runtime build.
    /// Call from a background thread. Fails closed when the boot or the runtime cannot be established.
    public func observe(deviceID: String, displayID: String, presentation: String,
                        runtimeIdentifier: String, runtimeRoot: URL) throws -> ViewInspectionScope {
        guard !Thread.isMainThread else { throw ViewInspectorError("Inspection identity requires background dispatch.") }
        guard let boot = ViewInspectorBootIdentity.current(deviceID: deviceID),
              let build = ViewInspectorRuntime.build(root: runtimeRoot),
              let runtime = ViewInspectorRuntime.fingerprint(identifier: runtimeIdentifier, build: build.build) else {
            invalidate(deviceID: deviceID)
            throw ViewInspectorError(String(localized: "시뮬레이터의 현재 부팅 수명과 런타임을 확인할 수 없습니다."))
        }
        return try observe(boot: boot, displayID: displayID, presentation: presentation, runtime: runtime)
    }
}
