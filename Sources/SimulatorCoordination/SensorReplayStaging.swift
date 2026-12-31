import Foundation
import Darwin
import GestureCore
import ImageIO

// 센서 리플레이 타임라인(v1 JSON)을 테스트 앱의 Documents에 올려 두는 스테이저.
//
// - 앱에 넣는 SDK(Packages/SensorReplay, MIT)는 `<prefix><UUID>.json.ready` 표식이 생긴 파일만 가져간다.
//   여기서는 파일을 쓰고 → 다시 읽어 바이트를 대조한 뒤에만 `.ready`를 만든다. 대조가 틀리면 파일을 지운다.
// - 시뮬레이터: 다른 주인이 임대한 기기나(에이전트 요청이면) 보호 기기에는 올리지 않는다.
//   `simctl get_app_container … data`의 Documents가 심볼릭 링크로 컨테이너 밖을 가리키면 거부한다.
// - 실기기: `devicectl device copy to/from`으로 올리고 되받아 대조한다.
// 이 파일은 SDK 패키지를 import하지 않는다(라이선스 경계). 검증 규칙은 SDK와 같게 따로 둔다.

public enum SensorReplayChannel: String, CaseIterable, Sendable, Codable {
    case motion, workout, location, microphone, camera
}

public enum SensorReplayStagingError: LocalizedError, Sendable, Equatable {
    case tooLarge(bytes: Int)
    case invalidJSON(String)
    case unsupportedVersion(Int?)
    case eventCount(Int)
    case invalidOffset(index: Int, offsetMs: Int?)
    case invalidEvent(index: Int, reason: String)
    case invalidPrefix(String)
    case invalidArgument(String)
    case containerNotFound(String)
    case unsafeDocuments(String)
    case readbackMismatch(path: String)
    case tool(String)

    public var errorDescription: String? {
        switch self {
        case .tooLarge(let bytes): return "Timeline is \(bytes) bytes; the limit is 16 MiB."
        case .invalidJSON(let why): return "Timeline is not valid JSON: \(why)"
        case .unsupportedVersion(let v): return "Timeline version must be 1 (found \(v.map(String.init) ?? "none"))."
        case .eventCount(let n): return "Timeline must have 1 to 100000 events (found \(n))."
        case .invalidOffset(let i, let off):
            return "Event \(i): offsetMs \(off.map(String.init) ?? "missing") must be an integer that increases or stays equal, from 0 to 86400000."
        case .invalidEvent(let i, let why): return "Event \(i): \(why)"
        case .invalidPrefix(let p): return "File prefix \"\(p)\" must be letters, digits or '-' and end with '-'."
        case .invalidArgument(let why): return why
        case .containerNotFound(let why): return "App data container not found: \(why)"
        case .unsafeDocuments(let why): return "Refused to stage: \(why)"
        case .readbackMismatch(let path): return "Read-back of \(path) did not match the timeline bytes. No ready marker was sent."
        case .tool(let why): return why
        }
    }
}

/// 검증한 타임라인 요약.
public struct SensorReplayTimelineSummary: Sendable, Equatable, Codable {
    public var eventCount: Int
    public var durationMs: Int
    public var channels: [SensorReplayChannel: Int]
}

/// v1 타임라인 검증(SDK `SensorReplay(data:)`와 같은 규칙).
public enum SensorReplayTimeline {
    public static let byteLimit = 16 * 1024 * 1024
    public static let maxEvents = 100_000
    public static let maxOffsetMs = 86_400_000

    public static func validate(_ data: Data) throws -> SensorReplayTimelineSummary {
        guard data.count <= byteLimit else { throw SensorReplayStagingError.tooLarge(bytes: data.count) }
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) } catch {
            throw SensorReplayStagingError.invalidJSON(error.localizedDescription)
        }
        guard let doc = root as? [String: Any] else { throw SensorReplayStagingError.invalidJSON("top level must be an object") }
        let version = integer(doc["version"])
        guard version == 1 else { throw SensorReplayStagingError.unsupportedVersion(version) }
        guard let events = doc["events"] as? [Any] else { throw SensorReplayStagingError.invalidJSON("events must be an array") }
        guard (1...maxEvents).contains(events.count) else { throw SensorReplayStagingError.eventCount(events.count) }

        var previous = 0
        var counts: [SensorReplayChannel: Int] = [:]
        for (i, raw) in events.enumerated() {
            guard let event = raw as? [String: Any] else { throw SensorReplayStagingError.invalidEvent(index: i, reason: "must be an object") }
            let offset = integer(event["offsetMs"])
            guard let offset, (previous...maxOffsetMs).contains(offset) else {
                throw SensorReplayStagingError.invalidOffset(index: i, offsetMs: offset)
            }
            previous = offset
            let keys = event.keys.filter { $0 != "offsetMs" }
            guard keys.count == 1, let key = keys.first else {
                throw SensorReplayStagingError.invalidEvent(index: i, reason: "expected exactly one sensor key")
            }
            guard let channel = SensorReplayChannel(rawValue: key) else {
                throw SensorReplayStagingError.invalidEvent(index: i, reason: "unknown sensor \"\(key)\"")
            }
            guard let payload = event[key] as? [String: Any] else {
                throw SensorReplayStagingError.invalidEvent(index: i, reason: "\(key) must be an object")
            }
            if let why = problem(channel, payload) { throw SensorReplayStagingError.invalidEvent(index: i, reason: why) }
            counts[channel, default: 0] += 1
        }
        return SensorReplayTimelineSummary(eventCount: events.count, durationMs: previous, channels: counts)
    }

    private static func integer(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d == d.rounded(), abs(d) < 1e15 else { return nil }
        return Int(d)
    }

    private static func isAbsent(_ v: Any?) -> Bool { v == nil || v is NSNull }

    private static func number(_ v: Any?) -> Double?? {
        if isAbsent(v) { return .some(nil) }
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return .some(n.doubleValue)
    }

    private static func vectorOK(_ v: Any?) -> Bool {
        if isAbsent(v) { return true }
        guard let d = v as? [String: Any] else { return false }
        return ["x", "y", "z"].allSatisfy { (number(d[$0]) ?? nil) != nil }
    }

    /// nil이면 문제 없음.
    private static func problem(_ channel: SensorReplayChannel, _ p: [String: Any]) -> String? {
        switch channel {
        case .motion:
            guard !isAbsent(p["steps"]) || !isAbsent(p["accelerationG"]) || !isAbsent(p["rotationRate"]) else { return "motion needs steps, accelerationG or rotationRate" }
            if !isAbsent(p["steps"]) { guard let n = integer(p["steps"]), n >= 0 else { return "motion steps must be a non-negative integer" } }
            guard vectorOK(p["accelerationG"]), vectorOK(p["rotationRate"]) else { return "motion vectors need numeric x, y and z" }
        case .workout:
            var metrics: [Double] = []
            for k in ["heartRateBPM", "distanceMeters", "activeEnergyKcal", "cadenceSPM"] {
                guard let n = number(p[k]) else { return "workout \(k) must be a number" }
                if let n { metrics.append(n) }
            }
            let phase = isAbsent(p["phase"]) ? nil : p["phase"]
            guard !metrics.isEmpty || phase != nil else { return "workout needs a metric or a phase" }
            guard metrics.allSatisfy({ $0 >= 0 }) else { return "workout metrics must be zero or more" }
            if let phase { guard let s = phase as? String, ["running", "paused", "ended"].contains(s) else { return "workout phase must be running, paused or ended" } }
        case .location:
            guard let lat = number(p["latitude"]) ?? nil, let lon = number(p["longitude"]) ?? nil,
                  (-90...90).contains(lat), (-180...180).contains(lon) else { return "location needs latitude -90...90 and longitude -180...180" }
            for k in ["horizontalAccuracyMeters", "verticalAccuracyMeters", "speedMPS"] {
                guard let n = number(p[k]), (n ?? 0) >= 0 else { return "location \(k) must be zero or more" }
            }
            guard number(p["altitudeMeters"]) != nil else { return "location altitudeMeters must be a number" }
            guard let course = number(p["courseDegrees"]), course.map({ (0..<360).contains($0) }) ?? true else {
                return "location courseDegrees must be 0 to under 360"
            }
        case .microphone:
            guard let rate = integer(p["sampleRate"]), (8000...192_000).contains(rate) else { return "microphone sampleRate must be 8000...192000" }
            guard let b64 = p["pcmS16LE"] as? String, let pcm = Data(base64Encoded: b64), !pcm.isEmpty, pcm.count.isMultiple(of: 2) else {
                return "microphone pcmS16LE must be non-empty base64 mono 16-bit PCM"
            }
        case .camera:
            guard let b64 = p["imageData"] as? String, let image = Data(base64Encoded: b64),
                  let src = CGImageSourceCreateWithData(image as CFData, nil),
                  let kind = CGImageSourceGetType(src) as String?, ["public.jpeg", "public.png"].contains(kind),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...8192).contains(w), (1...8192).contains(h), w * h <= 16_777_216,
                  CGImageSourceCreateImageAtIndex(src, 0, nil) != nil else {
                return "camera imageData must be a base64 PNG or JPEG up to 16 megapixels"
            }
        }
        return nil
    }
}

/// 스테이징 결과.
public struct SensorReplayStagingReceipt: Sendable, Codable, Equatable {
    public enum Platform: String, Sendable, Codable { case simulator, device }
    public var platform: Platform
    public var device: String
    public var bundleID: String
    public var id: UUID
    public var fileName: String
    /// 시뮬레이터는 Mac 쪽 절대 경로, 실기기는 앱 데이터 컨테이너 안 상대 경로(Documents/…).
    public var path: String
    public var readyMarker: String
    public var bytes: Int
    public var summary: SensorReplayTimelineSummary
}

public final class SensorReplayStager: @unchecked Sendable {
    /// 누가 스테이징을 요청하는지. 임대 주인 판별에 쓴다.
    public struct Requester: Sendable {
        public var owner: String
        public var pid: Int32
        /// 이 요청이 쥐고 있는 임대 토큰(있으면 그 임대의 기기만 허용).
        public var leaseToken: String?
        package var ownership: ConnectionLeases?
        /// 에이전트 요청이면 보호 기기를 거부한다. 사람이 앱에서 직접 하면 false.
        public var agentScoped: Bool

        public init(owner: String, pid: Int32 = getpid(), leaseToken: String? = nil, agentScoped: Bool = true) {
            self.owner = owner
            self.pid = pid
            self.leaseToken = leaseToken
            self.agentScoped = agentScoped
        }
    }

    /// 외부 명령 경계(시험에서 바꾼다).
    public struct Backend: Sendable {
        /// 시뮬레이터 앱 데이터 컨테이너 경로(`simctl get_app_container <udid> <bundle> data`).
        public var appDataContainer: @Sendable (_ udid: String, _ bundleID: String) throws -> URL
        /// `xcrun devicectl` 인자를 받아 실행한다.
        public var devicectl: @Sendable (_ arguments: [String]) throws -> Void

        public init(appDataContainer: @escaping @Sendable (String, String) throws -> URL,
                    devicectl: @escaping @Sendable ([String]) throws -> Void) {
            self.appDataContainer = appDataContainer
            self.devicectl = devicectl
        }

        public static let copySeconds = 30
        public static let wallClock = Double(copySeconds) + 10

        public static let live = Backend(
            appDataContainer: { udid, bundleID in
                let out = try Shell.run(Shell.simctl, ["get_app_container", udid, bundleID, "data"])
                let path = out.trimmingCharacters(in: .whitespacesAndNewlines)
                guard path.hasPrefix("/") else { throw SensorReplayStagingError.containerNotFound("\(bundleID) on \(udid)") }
                return URL(fileURLWithPath: path, isDirectory: true)
            },
            devicectl: { args in try Shell.run("/usr/bin/xcrun", ["devicectl"] + args, timeout: wallClock) }
        )
    }

    public static let defaultPrefix = "GestureHubReplay-"
    public static let macPilotPrefix = "MacPilotReplay-"

    public let store: LeaseStore
    public let filePrefix: String
    let backend: Backend

    public init(store: LeaseStore = .shared, filePrefix: String = SensorReplayStager.defaultPrefix, backend: Backend = .live) throws {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        guard filePrefix.count >= 2, !filePrefix.hasPrefix("-"), filePrefix.hasSuffix("-"), filePrefix.count <= 64,
              filePrefix.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) }) else {
            throw SensorReplayStagingError.invalidPrefix(filePrefix)
        }
        self.store = store
        self.filePrefix = filePrefix
        self.backend = backend
    }

    public func fileName(id: UUID) -> String { "\(filePrefix)\(id.uuidString).json" }

    // MARK: 임대 확인

    /// 다른 주인이 임대 중이거나(에이전트 요청이면) 보호 기기면 LeaseError를 던진다.
    public func checkAccess(device: String, requester: Requester) throws {
        if requester.agentScoped, let p = store.protections().first(where: { $0.udid.caseInsensitiveCompare(device) == .orderedSame }) {
            throw LeaseError.protected(p)
        }
        if let token = requester.leaseToken {
            let matching = store.leases().first(where: { $0.udid.caseInsensitiveCompare(device) == .orderedSame })
            try store.validate(token: token, udid: matching?.udid ?? device)
            return
        }
        if let lease = store.leases().first(where: { $0.udid.caseInsensitiveCompare(device) == .orderedSame }) {
            let pidMatches = lease.pid == 0 || lease.pid == requester.pid
            let mine = lease.pid == 0 ? lease.owner == requester.owner
                : requester.ownership?.owns(lease) ?? (lease.owner == requester.owner && pidMatches)
            if !mine { throw LeaseError.busy(lease) }
        }
    }

    // MARK: 시뮬레이터

    @discardableResult
    public func stageSimulator(udid: String, bundleID: String, timeline data: Data, requester: Requester,
                               id: UUID = UUID()) throws -> SensorReplayStagingReceipt {
        try Self.checkIdentifiers(device: udid, bundleID: bundleID)
        guard udid.caseInsensitiveCompare("booted") != .orderedSame else {
            throw SensorReplayStagingError.invalidArgument("Use an explicit simulator UDID instead of \"booted\".")
        }
        let summary = try SensorReplayTimeline.validate(data)
        try checkAccess(device: udid, requester: requester)

        let container = try backend.appDataContainer(udid, bundleID)
        let (documents, dirFD) = try Self.openVerifiedDocuments(in: container)
        defer { Darwin.close(dirFD) }
        let name = fileName(id: id)
        let readyName = name + ".ready"
        let file = documents.appendingPathComponent(name)
        let ready = documents.appendingPathComponent(readyName)

        // openat + O_CREAT|O_EXCL|O_NOFOLLOW on verified directory FD prevents Documents symlink TOCTOU.
        try Self.writeExclusive(data, dirFD: dirFD, name: name)
        do {
            let back = try Self.readVerifiedRegularFile(dirFD: dirFD, name: name, displayPath: file.path)
            guard back == data else { throw SensorReplayStagingError.readbackMismatch(path: file.path) }
            try Self.writeExclusive(Data(), dirFD: dirFD, name: readyName)
        } catch {
            _ = unlinkat(dirFD, name, 0)
            throw error
        }
        return SensorReplayStagingReceipt(platform: .simulator, device: udid, bundleID: bundleID, id: id, fileName: name,
                                          path: file.path, readyMarker: ready.path, bytes: data.count, summary: summary)
    }

    /// 컨테이너 안 Documents가 진짜 디렉터리이고 컨테이너 밖으로 새지 않는지 확인하고, O_NOFOLLOW 디렉터리 FD를 연다.
    static func verifiedDocuments(in container: URL) throws -> URL {
        let (url, fd) = try openVerifiedDocuments(in: container)
        Darwin.close(fd)
        return url
    }

    private static func openVerifiedDocuments(in container: URL) throws -> (URL, Int32) {
        let documents = container.appendingPathComponent("Documents", isDirectory: true)
        var st = stat()
        if lstat(documents.path, &st) != 0 {
            guard errno == ENOENT else { throw SensorReplayStagingError.unsafeDocuments("cannot inspect \(documents.path): \(String(cString: strerror(errno)))") }
            do { try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: false) } catch {
                throw SensorReplayStagingError.containerNotFound("\(container.path): \(error.localizedDescription)")
            }
        }
        let dirFD = Darwin.open(documents.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard dirFD >= 0 else {
            let err = errno
            if err == ELOOP { throw SensorReplayStagingError.unsafeDocuments("\(documents.path) is a symbolic link") }
            if err == ENOTDIR { throw SensorReplayStagingError.unsafeDocuments("\(documents.path) is not a directory") }
            throw SensorReplayStagingError.unsafeDocuments("cannot open \(documents.path): \(String(cString: strerror(err)))")
        }
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(dirFD, F_GETPATH, &pathBuf) == 0 else {
            Darwin.close(dirFD)
            throw SensorReplayStagingError.unsafeDocuments("cannot resolve \(documents.path)")
        }
        let resolved = String(cString: pathBuf)
        var rootBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let rootFD = Darwin.open(container.path, O_RDONLY | O_DIRECTORY)
        guard rootFD >= 0 else {
            Darwin.close(dirFD)
            throw SensorReplayStagingError.containerNotFound("\(container.path)")
        }
        let gotRoot = fcntl(rootFD, F_GETPATH, &rootBuf) == 0
        Darwin.close(rootFD)
        guard gotRoot else {
            Darwin.close(dirFD)
            throw SensorReplayStagingError.unsafeDocuments("cannot resolve \(container.path)")
        }
        let root = String(cString: rootBuf)
        guard resolved == root + "/Documents" else {
            Darwin.close(dirFD)
            throw SensorReplayStagingError.unsafeDocuments("\(documents.path) resolves outside the app container (\(resolved))")
        }
        return (URL(fileURLWithPath: resolved, isDirectory: true), dirFD)
    }

    private static func writeExclusive(_ data: Data, dirFD: Int32, name: String) throws {
        let fd = openat(dirFD, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: "Cannot create \(name): \(String(cString: strerror(errno)))"])
        }
        defer { Darwin.close(fd) }
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, base + off, raw.count - off)
                if n > 0 { off += n }
                else if n < 0 && errno == EINTR { continue }
                else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                                  userInfo: [NSLocalizedDescriptionKey: "Write failed for \(name): \(String(cString: strerror(errno)))"])
                }
            }
        }
    }

    private static func readVerifiedRegularFile(dirFD: Int32, name: String, displayPath: String) throws -> Data {
        let fd = openat(dirFD, name, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            throw SensorReplayStagingError.unsafeDocuments("cannot reopen \(displayPath): \(String(cString: strerror(errno)))")
        }
        defer { Darwin.close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            throw SensorReplayStagingError.unsafeDocuments("\(displayPath) is not a regular file")
        }
        guard st.st_size >= 0 && st.st_size <= Int64(SensorReplayTimeline.byteLimit) else {
            throw SensorReplayStagingError.tooLarge(bytes: Int(min(st.st_size, Int64(Int.max))))
        }
        var out = Data()
        out.reserveCapacity(Int(st.st_size))
        var buf = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 { out.append(buf, count: n) }
            else if n == 0 { break }
            else if errno == EINTR { continue }
            else { throw SensorReplayStagingError.unsafeDocuments("readback failed for \(displayPath): \(String(cString: strerror(errno)))") }
        }
        return out
    }

    private static func checkIdentifiers(device: String, bundleID: String) throws {
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        for (label, value) in [("device", device), ("bundle ID", bundleID)] {
            guard !value.isEmpty, value != ".", value != "..", !value.hasPrefix("-"),
                  value.unicodeScalars.allSatisfy({ $0.isASCII && ok.contains($0) }) else {
                throw SensorReplayStagingError.invalidArgument("Invalid \(label) \"\(value)\".")
            }
        }
    }

    // MARK: 실기기

    /// devicectl로 앱 데이터 컨테이너 Documents에 올리고, 되받아 대조한 뒤 .ready를 올린다.
    /// - Parameter beforeCopy: 복사할 때마다 바로 앞에서 부른다. 앞선 복사가 있었으면 `hasBegun`이 참이다.
    @discardableResult
    public func stageDevice(identifier: String, bundleID: String, timeline data: Data, requester: Requester,
                            id: UUID = UUID(), beforeCopy: (_ hasBegun: Bool) throws -> Void = { _ in }) throws -> SensorReplayStagingReceipt {
        try Self.checkIdentifiers(device: identifier, bundleID: bundleID)
        let summary = try SensorReplayTimeline.validate(data)
        try checkAccess(device: identifier, requester: requester)

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("gesturehub-sensor-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }

        let name = fileName(id: id)
        let remote = "Documents/\(name)"
        let local = work.appendingPathComponent(name)
        let back = work.appendingPathComponent("readback.json")
        let marker = work.appendingPathComponent(name + ".ready")
        try data.write(to: local, options: .withoutOverwriting)
        try Data().write(to: marker, options: .withoutOverwriting)

        func copy(_ direction: String, source: String, destination: String, hasBegun: Bool = true) throws {
            try beforeCopy(hasBegun)
            try backend.devicectl(["device", "copy", direction, "--timeout", "\(Backend.copySeconds)", "--device", identifier,
                                   "--domain-type", "appDataContainer", "--domain-identifier", bundleID,
                                   "--source", source, "--destination", destination])
        }
        try copy("to", source: local.path, destination: remote, hasBegun: false)
        try copy("from", source: remote, destination: back.path)
        guard (try? Data(contentsOf: back)) == data else {
            throw SensorReplayStagingError.readbackMismatch(path: remote)
        }
        try copy("to", source: marker.path, destination: remote + ".ready")
        return SensorReplayStagingReceipt(platform: .device, device: identifier, bundleID: bundleID, id: id, fileName: name,
                                          path: remote, readyMarker: remote + ".ready", bytes: data.count, summary: summary)
    }
}
