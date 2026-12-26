import Foundation
import Darwin
import Security

/// Kernel identity of one Simulator app process: PID, start time, canonical executable and device.
///
/// Reading it is targeted and read-only. It never launches, attaches to, stops or resumes a process,
/// never enumerates other processes and has no fallback when a read is denied.
public struct ViewTargetIdentity: Equatable {
    public let pid: Int32
    /// Process start time as `[seconds, microseconds]`. Together with `pid` it names one process lifetime.
    public let start: [UInt64]
    public let path, deviceID: String
    public static let pathLimit = 4096, argumentLimit = 1_048_576

    public enum Failure: Error, LocalizedError, Equatable, CustomStringConvertible {
        case invalidRequest, identityUnknown, identityChanged, targetUnavailable
        public var description: String {
            switch self {
            case .invalidRequest: "Target identity requires a valid PID/device and a background thread."
            case .identityUnknown: "Cannot read complete target process identity."
            case .identityChanged: "Target lifetime or executable changed while reading identity."
            case .targetUnavailable: "Target device/state does not match, or the target is traced."
            }
        }
        public var errorDescription: String? { description }
    }

    /// Four narrow reads. Tests replace them to check every boundary without real process access.
    public struct Reads {
        public var status: (Int32) throws -> proc_bsdinfo, path: (Int32) throws -> String
        public var arguments: (Int32) throws -> [UInt8], canonicalPath: (String) throws -> String
        public init(status: @escaping (Int32) throws -> proc_bsdinfo, path: @escaping (Int32) throws -> String,
                    arguments: @escaping (Int32) throws -> [UInt8], canonicalPath: @escaping (String) throws -> String) {
            self.status = status; self.path = path; self.arguments = arguments; self.canonicalPath = canonicalPath
        }
        public static let system = Reads(
            status: { pid in
                var info = proc_bsdinfo()
                let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
                return try checkedStatus(info, byteCount: n, pid: pid)
            },
            path: { pid in
                var buf = [UInt8](repeating: 0, count: pathLimit)
                let len = Int(proc_pidpath(pid, &buf, UInt32(buf.count)))
                return try pathString(buf, length: len)
            },
            arguments: { pid in
                var mib = [CTL_KERN, KERN_PROCARGS2, pid], buf = [UInt8](repeating: 0, count: argumentLimit), n = buf.count
                guard sysctl(&mib, 3, &buf, &n, nil, 0) == 0 else { throw Failure.identityUnknown }
                return try argumentBytes(buf, size: n)
            },
            canonicalPath: ViewTargetIdentity.canonicalPath
        )
    }

    public init(pid: Int32, start: [UInt64], path: String, deviceID: String) {
        self.pid = pid; self.start = start; self.path = path; self.deviceID = deviceID
    }

    /// Reads the identity twice around the path and environment reads, so PID reuse cannot go unnoticed.
    /// Call from a background thread.
    public static func read(pid: Int32, deviceID: String, reads: Reads = .system) throws -> Self {
        guard !Thread.isMainThread, pid > 0, let wanted = UUID(uuidString: deviceID)?.uuidString else { throw Failure.invalidRequest }
        let sz = Int32(MemoryLayout<proc_bsdinfo>.size)
        let before = try checkedStatus(reads.status(pid), byteCount: sz, pid: pid)
        let path = try reads.canonicalPath(reads.path(pid))
        let observed = try self.deviceID(in: reads.arguments(pid))
        let finalPath = try reads.canonicalPath(reads.path(pid))
        let after = try checkedStatus(reads.status(pid), byteCount: sz, pid: pid)
        guard before.pbi_start_tvsec == after.pbi_start_tvsec,
              before.pbi_start_tvusec == after.pbi_start_tvusec, path == finalPath else { throw Failure.identityChanged }
        guard observed == wanted, after.pbi_status == 2 || after.pbi_status == 3,
              after.pbi_flags & UInt32(PROC_FLAG_TRACED) == 0 else { throw Failure.targetUnavailable }
        return Self(pid: pid, start: [after.pbi_start_tvsec, after.pbi_start_tvusec], path: path, deviceID: wanted)
    }
    public static func checkedStatus(_ info: proc_bsdinfo, byteCount: Int32, pid: Int32) throws -> proc_bsdinfo {
        guard pid > 0, byteCount == MemoryLayout<proc_bsdinfo>.size, info.pbi_pid == UInt32(pid),
              info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000 else { throw Failure.identityUnknown }
        return info
    }
    public static func pathString(_ bytes: [UInt8], length: Int) throws -> String {
        guard length > 0, length < pathLimit, length < bytes.count, bytes[length] == 0, !bytes.prefix(length).contains(0),
              let s = String(bytes: bytes.prefix(length), encoding: .utf8), s.hasPrefix("/") else { throw Failure.identityUnknown }
        return s
    }
    public static func canonicalPath(_ path: String) throws -> String {
        guard path.hasPrefix("/"), path.utf8.count < pathLimit, !path.utf8.contains(0) else { throw Failure.identityUnknown }
        var out = [CChar](repeating: 0, count: pathLimit)
        guard path.withCString({ Darwin.realpath($0, &out) }) != nil, let end = out.firstIndex(of: 0), end > 0,
              let s = String(bytes: out.prefix(end).map(UInt8.init(bitPattern:)), encoding: .utf8), s.hasPrefix("/") else {
            throw Failure.identityUnknown
        }
        return s
    }
    public static func argumentBytes(_ bytes: [UInt8], size: Int) throws -> [UInt8] {
        guard size >= 5, size <= argumentLimit, size <= bytes.count else { throw Failure.identityUnknown }
        return Array(bytes.prefix(size))
    }
    /// Parses only `SIMULATOR_UDID=` from the environment that follows `argc` argument strings
    /// (little-endian hosts). A matching string inside argv grants nothing.
    public static func deviceID(in bytes: [UInt8]) throws -> String {
        guard bytes.count >= 5, bytes.count <= argumentLimit else { throw Failure.identityUnknown }
        let argc = UInt32(littleEndian: bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard argc > 0, argc < 65536, let execEnd = bytes[4...].firstIndex(of: 0), execEnd > 4 else { throw Failure.identityUnknown }
        var i = execEnd + 1, fields: [ArraySlice<UInt8>] = []
        while i < bytes.count, bytes[i] == 0 { i += 1 }
        while i < bytes.count {
            guard let end = bytes[i...].firstIndex(of: 0) else { throw Failure.identityUnknown }
            fields.append(bytes[i..<end]); i = end + 1
        }
        let key = Array("SIMULATOR_UDID=".utf8)
        let hits = fields.count >= Int(argc) ? fields.dropFirst(Int(argc)).filter { $0.starts(with: key) } : []
        guard hits.count == 1, hits[0].count == key.count + 36,
              let raw = String(bytes: hits[0].dropFirst(key.count), encoding: .ascii),
              let norm = UUID(uuidString: raw)?.uuidString, raw.uppercased() == norm else { throw Failure.identityUnknown }
        return norm
    }
}

/// Decides whether a process may be inspected at all. It runs before any helper, debugger or
/// `debugserver` process exists, and every refusal is a typed value.
///
/// Admitted: a running, untraced arm64 process owned by the current user, whose executable is the
/// main executable of an app installed in a Simulator device's app container and whose code
/// signature carries the debug entitlement (`com.apple.security.get-task-allow`).
public enum ViewTargetEligibility {
    public static let debugEntitlement = "com.apple.security.get-task-allow"

    public enum Refusal: Error, LocalizedError, Equatable, CustomStringConvertible {
        /// The process identity could not be established (see `ViewTargetIdentity.Failure`).
        case identity(ViewTargetIdentity.Failure)
        /// The process belongs to another user.
        case notUserOwned
        /// The host or the process is not arm64.
        case unsupportedArchitecture
        /// A `com.apple.*` app, or an executable inside the Simulator runtime or another system location.
        case systemProcess
        /// Not the main executable of an app in a Simulator device's app container.
        case notAnInstalledApp
        /// Another debugger is attached (`P_TRACED`).
        case alreadyDebugged
        /// The code signature is unreadable or invalid.
        case unreadableSignature
        /// The signature does not carry `com.apple.security.get-task-allow`.
        case missingDebugEntitlement
        /// The helper inspected the main thread and found a startup path it does not support
        /// (anything but a C `main` → `UIApplicationMain` app or the standard SwiftUI `App.main()` startup).
        case unsupportedEntryPath(String)

        public var description: String {
            switch self {
            case .identity(let failure): failure.description
            case .notUserOwned: "The target process belongs to another user."
            case .unsupportedArchitecture: "Only arm64 Simulator processes on an Apple silicon Mac are supported."
            case .systemProcess: "System apps and Simulator runtime processes cannot be inspected."
            case .notAnInstalledApp: "The target is not an app installed in a Simulator device."
            case .alreadyDebugged: "Another debugger is attached to the target app."
            case .unreadableSignature: "The target app's code signature could not be read."
            case .missingDebugEntitlement: "The target app is not debug-signed (get-task-allow is missing)."
            case .unsupportedEntryPath(let detail): "The target app's startup path is not supported: \(detail)"
            }
        }
        public var errorDescription: String? { description }
    }

    /// What the guard established about an admitted target.
    public struct Admission: Equatable {
        public let identity: ViewTargetIdentity
        public let bundleID, appPath: String
        public init(identity: ViewTargetIdentity, bundleID: String, appPath: String) {
            self.identity = identity; self.bundleID = bundleID; self.appPath = appPath
        }
    }

    /// All observations the guard needs. Tests replace them; nothing here needs a macOS privacy permission.
    public struct Reads {
        public var identity: ViewTargetIdentity.Reads
        /// CPU type of the process (`CPU_TYPE_ARM64` for an admitted target).
        public var cpuType: (Int32) throws -> cpu_type_t
        /// The parsed `Info.plist` of the app bundle at the given path.
        public var bundleInfo: (String) throws -> [String: Any]
        /// Entitlements in the valid code signature of the bundle at the given path, or `nil` when it has none.
        public var entitlements: (String) throws -> [String: Any]?
        public var currentUser: () -> uid_t
        public var hostIsARM64: () -> Bool
        public init(identity: ViewTargetIdentity.Reads, cpuType: @escaping (Int32) throws -> cpu_type_t,
                    bundleInfo: @escaping (String) throws -> [String: Any],
                    entitlements: @escaping (String) throws -> [String: Any]?,
                    currentUser: @escaping () -> uid_t, hostIsARM64: @escaping () -> Bool) {
            self.identity = identity; self.cpuType = cpuType; self.bundleInfo = bundleInfo
            self.entitlements = entitlements; self.currentUser = currentUser; self.hostIsARM64 = hostIsARM64
        }
        public static let system = Reads(
            identity: .system,
            cpuType: { pid in
                var info = proc_archinfo()
                let size = Int32(MemoryLayout<proc_archinfo>.size)
                guard proc_pidinfo(pid, PROC_PIDARCHINFO, 0, &info, size) == size else { throw Refusal.identity(.identityUnknown) }
                return info.p_cputype
            },
            bundleInfo: { appPath in
                let url = URL(fileURLWithPath: appPath).appendingPathComponent("Info.plist")
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...1_048_576).contains(size),
                      let data = try? Data(contentsOf: url),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                    throw Refusal.notAnInstalledApp
                }
                return plist
            },
            entitlements: { appPath in
                var code: SecStaticCode?
                guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: appPath) as CFURL, [], &code) == errSecSuccess, let code,
                      SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else { throw Refusal.unreadableSignature }
                var info: CFDictionary?
                guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSRequirementInformation), &info) == errSecSuccess,
                      let dict = info as? [String: Any] else { throw Refusal.unreadableSignature }
                return dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
            },
            currentUser: { getuid() },
            hostIsARM64: {
                #if arch(arm64)
                true
                #else
                false
                #endif
            }
        )
    }

    /// Path fragments that mark an executable as part of the OS, Xcode or a Simulator runtime.
    static let systemPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/", "/Library/Developer/", "/Applications/Xcode"]
    static let systemFragments = ["/RuntimeRoot/", ".simruntime/", "/CoreSimulator/Profiles/", "/CoreSimulator/Volumes/", "/CoreSimulator/Cryptex/"]
    static let appContainerFragment = "/data/Containers/Bundle/Application/"

    public static func isSystemPath(_ path: String) -> Bool {
        systemPrefixes.contains(where: path.hasPrefix) || systemFragments.contains(where: path.contains)
    }

    /// Applies every admission rule in a fixed order and returns the first refusal.
    /// Call from a background thread. No process is created and nothing is attached.
    public static func admit(pid: Int32, deviceID: String, reads: Reads = .system) throws -> Admission {
        guard reads.hostIsARM64() else { throw Refusal.unsupportedArchitecture }
        guard !Thread.isMainThread, pid > 0, UUID(uuidString: deviceID) != nil else { throw Refusal.identity(.invalidRequest) }
        let status: proc_bsdinfo
        do { status = try ViewTargetIdentity.checkedStatus(reads.identity.status(pid), byteCount: Int32(MemoryLayout<proc_bsdinfo>.size), pid: pid) }
        catch let failure as ViewTargetIdentity.Failure { throw Refusal.identity(failure) }
        guard status.pbi_uid == reads.currentUser() else { throw Refusal.notUserOwned }
        guard status.pbi_flags & UInt32(PROC_FLAG_TRACED) == 0 else { throw Refusal.alreadyDebugged }
        let identity: ViewTargetIdentity
        do { identity = try ViewTargetIdentity.read(pid: pid, deviceID: deviceID, reads: reads.identity) }
        catch let failure as ViewTargetIdentity.Failure { throw Refusal.identity(failure) }
        guard try reads.cpuType(pid) == CPU_TYPE_ARM64 else { throw Refusal.unsupportedArchitecture }
        guard !isSystemPath(identity.path) else { throw Refusal.systemProcess }
        let executable = URL(fileURLWithPath: identity.path), app = executable.deletingLastPathComponent()
        guard app.pathExtension == "app", identity.path.contains(appContainerFragment) else { throw Refusal.notAnInstalledApp }
        let info = try reads.bundleInfo(app.path)
        guard info["CFBundleExecutable"] as? String == executable.lastPathComponent,
              let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { throw Refusal.notAnInstalledApp }
        guard !bundleID.lowercased().hasPrefix("com.apple.") else { throw Refusal.systemProcess }
        guard let entitlements = try reads.entitlements(app.path),
              (entitlements[debugEntitlement] as? NSNumber)?.isJSONBool == true,
              entitlements[debugEntitlement] as? Bool == true else { throw Refusal.missingDebugEntitlement }
        return Admission(identity: identity, bundleID: bundleID, appPath: app.path)
    }

    /// Maps a helper result to the entry-path refusal. The helper is the only place that can see the
    /// main thread's stack, so this refusal arrives after its bounded bootstrap, before any capture or edit runs.
    public static func entryPathRefusal(in content: [String: Any]) -> Refusal? {
        let status = content["status"] as? String, reason = content["reasonCode"] as? String
        guard status == "unsafeEntry" || (status == "unsupported" && reason == "unsupportedMainEntry") else { return nil }
        return .unsupportedEntryPath(content["message"] as? String ?? reason ?? "unsupported main entry")
    }
}
