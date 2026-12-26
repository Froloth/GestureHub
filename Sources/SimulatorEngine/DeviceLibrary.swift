import Foundation
import GestureCore
import SimBridge

// 기기 라이브러리: 설치된 런타임·기기 종류 목록, 내려받을 수 있는 런타임, 런타임 설치, 새 기기 만들기.
// 목록은 simctl JSON(별도 프로세스라 늘 최신)으로 읽는다. 셸을 부르므로 메인 스레드에서 부르지 않는다.

/// 시뮬레이터 플랫폼. rawValue는 xcodebuild -downloadPlatform에 주는 이름이다.
public enum SimPlatform: String, Codable, CaseIterable, Sendable, Identifiable {
    case iOS, watchOS, tvOS, visionOS

    public var id: String { rawValue }

    /// com.apple.platform.iphoneos / iphonesimulator / watchos / ... 또는 simctl의 platform 값("iOS", "xrOS").
    public init?(identifier raw: String) {
        let text = raw.lowercased()
        if text.contains("watch") { self = .watchOS }
        else if text.contains("appletv") || text.contains("tvos") { self = .tvOS }
        else if text.contains("xr") || text.contains("vision") { self = .visionOS }
        else if text.contains("iphone") || text == "ios" || text.hasSuffix(".ios") { self = .iOS }
        else { return nil }
    }

    /// 사람이 쓰는 이름(ios, watchos, tv, vision 등)도 받는다.
    public init?(name: String) {
        switch name.lowercased() {
        case "ios", "iphone", "ipad": self = .iOS
        case "watchos", "watch": self = .watchOS
        case "tvos", "tv", "appletv": self = .tvOS
        case "visionos", "xros", "vision": self = .visionOS
        default: return nil
        }
    }

    public var symbol: String {
        switch self {
        case .iOS: return "iphone"
        case .watchOS: return "applewatch"
        case .tvOS: return "appletv"
        case .visionOS: return "visionpro"
        }
    }

    public var families: [DeviceFamily] {
        switch self {
        case .iOS: return [.phone, .pad]
        case .watchOS: return [.watch]
        case .tvOS: return [.tv]
        case .visionOS: return [.vision]
        }
    }
}

/// 설치된 런타임.
public struct SimRuntimeSummary: Codable, Hashable, Sendable, Identifiable {
    public var identifier: String
    public var name: String
    public var version: String
    public var build: String
    public var platform: SimPlatform?
    public var isAvailable: Bool
    /// 이 런타임으로 만들 수 있는 기기 종류 식별자.
    public var supportedDeviceTypes: [String]

    public var id: String { identifier }
}

/// 기기 종류.
public struct SimDeviceTypeSummary: Codable, Hashable, Sendable, Identifiable {
    public var identifier: String
    public var name: String
    public var productFamily: String
    public var modelIdentifier: String
    public var minRuntimeVersion: String
    /// 카탈로그로 정한 기기군.
    public var family: DeviceFamily
    /// 카탈로그로 정한 능력(예: 디지털 크라운, 동작 버튼).
    public var features: [String]
    /// 카탈로그에 기기군 규칙이 있는지(false면 이름으로 짐작한 새 기기군).
    public var knownFamily: Bool

    public var id: String { identifier }
}

/// Apple 목록에 있는, 내려받을 수 있는 런타임.
public struct DownloadableRuntime: Codable, Hashable, Sendable, Identifiable {
    public var identifier: String
    public var name: String
    public var platform: SimPlatform
    public var version: String
    public var build: String
    public var fileSize: Int64
    public var architectures: [String]
    public var isBeta: Bool
    /// 같은 빌드가 이미 설치돼 있는지.
    public var isInstalled: Bool

    public var id: String { identifier }

    public var sizeLabel: String { ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file) }
}

public enum DeviceLibrary {
    /// Xcode가 쓰는 공개 런타임 목록(plist).
    public static let downloadIndexURL = URL(string: "https://devimages-cdn.apple.com/downloads/xcode/simulators/index2.dvtdownloadableindex")!

    // MARK: 목록

    /// 설치된 런타임(simctl list -j runtimes).
    public static func runtimes() throws -> [SimRuntimeSummary] {
        try parseRuntimes(Data(Shell.run(Shell.simctl, ["list", "-j", "runtimes"]).utf8))
    }

    public static func parseRuntimes(_ data: Data) throws -> [SimRuntimeSummary] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["runtimes"] as? [[String: Any]] else {
            throw GestureHubError(String(localized: "simctl 런타임 목록을 읽지 못했습니다"))
        }
        return list.map { r in
            let identifier = r["identifier"] as? String ?? ""
            let types = (r["supportedDeviceTypes"] as? [[String: Any]] ?? []).compactMap { $0["identifier"] as? String }
            return SimRuntimeSummary(identifier: identifier, name: r["name"] as? String ?? identifier,
                                     version: r["version"] as? String ?? "", build: r["buildversion"] as? String ?? "",
                                     platform: (r["platform"] as? String).flatMap(SimPlatform.init(identifier:))
                                         ?? SimPlatform(identifier: identifier),
                                     isAvailable: r["isAvailable"] as? Bool ?? true, supportedDeviceTypes: types)
        }
        .sorted { a, b in
            if a.platform != b.platform { return (a.platform?.rawValue ?? "~") < (b.platform?.rawValue ?? "~") }
            return a.version.compare(b.version, options: .numeric) == .orderedDescending
        }
    }

    /// 기기 종류(simctl list -j devicetypes). 기기군과 능력은 카탈로그로 정한다.
    public static func deviceTypes(store: DeviceCatalogStore = .shared) throws -> [SimDeviceTypeSummary] {
        try parseDeviceTypes(Data(Shell.run(Shell.simctl, ["list", "-j", "devicetypes"]).utf8), store: store)
    }

    public static func parseDeviceTypes(_ data: Data, store: DeviceCatalogStore = .shared) throws -> [SimDeviceTypeSummary] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["devicetypes"] as? [[String: Any]] else {
            throw GestureHubError(String(localized: "simctl 기기 종류 목록을 읽지 못했습니다"))
        }
        return list.map { t in
            let identifier = t["identifier"] as? String ?? ""
            let name = t["name"] as? String ?? identifier
            let productFamily = t["productFamily"] as? String ?? ""
            let model = t["modelIdentifier"] as? String ?? ""
            let profile = store.resolve(DeviceDescriptor(productFamily: productFamily, deviceTypeIdentifier: identifier,
                                                         deviceTypeName: name, modelIdentifier: model))
            var minVersion = t["minRuntimeVersionString"] as? String ?? ""
            // "27.1.0" → "27.1", "27.0.0" → "27.0"
            let parts = minVersion.split(separator: ".")
            if parts.count == 3, parts[2] == "0" { minVersion = parts.prefix(2).joined(separator: ".") }
            return SimDeviceTypeSummary(identifier: identifier, name: name, productFamily: productFamily, modelIdentifier: model,
                                        minRuntimeVersion: minVersion, family: profile.family, features: profile.featureLabels,
                                        knownFamily: profile.matchedFamilyRule)
        }
    }

    /// Apple 목록에서 내려받을 수 있는 런타임. 네트워크를 쓴다.
    public static func downloadableRuntimes(installedBuilds: Set<String>, timeout: TimeInterval = 30) throws -> [DownloadableRuntime] {
        let data = try DeviceCatalogStore.fetch(downloadIndexURL, timeout: timeout)
        return try parseDownloadableIndex(data, installedBuilds: installedBuilds)
    }

    /// dvtdownloadableindex(plist)를 읽는다. Xcode 26 이후 방식(mobileAsset) 항목만, 같은 빌드는 하나로 합친다.
    public static func parseDownloadableIndex(_ data: Data, installedBuilds: Set<String>,
                                              hostArchitecture: String = DeviceLibrary.hostArchitecture) throws -> [DownloadableRuntime] {
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let list = root["downloadables"] as? [[String: Any]] else {
            throw GestureHubError(String(localized: "런타임 목록 형식을 읽지 못했습니다"))
        }
        var byBuild: [String: DownloadableRuntime] = [:]
        for item in list {
            guard (item["category"] as? String ?? "simulator") == "simulator",
                  item["downloadMethod"] as? String == "mobileAsset",
                  let platformID = item["platform"] as? String, let platform = SimPlatform(identifier: platformID),
                  let sim = item["simulatorVersion"] as? [String: Any],
                  let version = sim["version"] as? String, let build = sim["buildUpdate"] as? String else { continue }
            let architectures = item["architectures"] as? [String] ?? []
            // 다른 CPU 전용 항목은 뺀다(아키텍처가 비면 범용).
            if !architectures.isEmpty, !architectures.contains(hostArchitecture) { continue }
            let name = item["name"] as? String ?? "\(platform.rawValue) \(version)"
            let lower = name.lowercased()
            let entry = DownloadableRuntime(identifier: item["identifier"] as? String ?? "\(platform.rawValue)-\(build)",
                                            name: name.replacingOccurrences(of: " Simulator Runtime", with: ""),
                                            platform: platform, version: version, build: build,
                                            fileSize: (item["fileSize"] as? NSNumber)?.int64Value ?? 0,
                                            architectures: architectures,
                                            isBeta: lower.contains("beta") || lower.contains("release candidate") || lower.contains("seed"),
                                            isInstalled: installedBuilds.contains(build))
            // 같은 빌드면 이 Mac 전용(arm64만) 항목을 고른다(크기가 작다).
            if let existing = byBuild[build], existing.architectures.count <= architectures.count, !existing.architectures.isEmpty { continue }
            byBuild[build] = entry
        }
        return byBuild.values.sorted { a, b in
            if a.platform != b.platform { return SimPlatform.allCases.firstIndex(of: a.platform)! < SimPlatform.allCases.firstIndex(of: b.platform)! }
            let v = a.version.compare(b.version, options: .numeric)
            if v != .orderedSame { return v == .orderedDescending }
            if a.isBeta != b.isBeta { return !a.isBeta }
            return a.build.compare(b.build, options: .numeric) == .orderedDescending
        }
    }

    public static var hostArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    // MARK: 설치

    /// 런타임 내려받기·설치 명령(xcodebuild -downloadPlatform). build를 비우면 이 Xcode에 맞는 최신 런타임.
    public static func installCommand(platform: SimPlatform, build: String? = nil, architectures: [String] = []) -> [String] {
        var args = ["/usr/bin/xcrun", "xcodebuild", "-downloadPlatform", platform.rawValue]
        if let build, !build.isEmpty { args += ["-buildVersion", build] }
        if architectures == ["arm64"] { args += ["-architectureVariant", "arm64"] }
        return args
    }

    public static func installCommand(for runtime: DownloadableRuntime) -> [String] {
        installCommand(platform: runtime.platform, build: runtime.build, architectures: runtime.architectures)
    }

    /// 내려받아 둔 런타임 디스크 이미지(.dmg)를 추가하는 명령.
    public static func addImageCommand(path: String) -> [String] {
        ["/usr/bin/xcrun", "simctl", "runtime", "add", path]
    }

    // MARK: 기기 만들기

    /// 새 기기를 만들고 UDID를 돌려준다. 런타임이 그 기기 종류를 지원하는지 먼저 확인한다.
    @discardableResult
    public static func createDevice(name: String, deviceType: String, runtime: String,
                                    runtimes known: [SimRuntimeSummary]? = nil) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GestureHubError(String(localized: "기기 이름을 정하세요")) }
        let list = try known ?? runtimes()
        if let rt = list.first(where: { $0.identifier == runtime }) {
            guard rt.isAvailable else { throw GestureHubError(String(localized: "\(rt.name) 런타임을 지금 쓸 수 없습니다")) }
            if !rt.supportedDeviceTypes.isEmpty, !rt.supportedDeviceTypes.contains(deviceType) {
                throw GestureHubError(String(localized: "\(rt.name)에서는 이 기기 종류를 만들 수 없습니다: \(deviceType)"))
            }
        }
        let output = try Shell.run(Shell.simctl, ["create", trimmed, deviceType, runtime])
        let udid = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { UUID(uuidString: $0) != nil }
        guard let udid else { throw GestureHubError(String(localized: "기기를 만들었지만 UDID를 읽지 못했습니다: \(output)")) }
        return udid
    }

    public static func family(_ name: String) throws -> DeviceFamily {
        switch name.lowercased() {
        case "iphone", "phone", "폰": return .phone
        case "ipad", "pad", "패드": return .pad
        case "watch", "apple watch", "워치": return .watch
        case "tv", "apple tv", "appletv", "티비": return .tv
        case "vision", "apple vision pro", "apple vision", "vision pro", "비전": return .vision
        default: throw GestureHubError("Unknown family \(name). Choose iPhone, iPad, watch, tv or vision.")
        }
    }

    public static func descriptor(_ query: String, in types: [SimDeviceTypeSummary]) throws -> DeviceDescriptor {
        guard !query.isEmpty, let type = resolveDeviceType(query, in: types) else {
            let wanted = query.lowercased().prefix(128)
            let near = types.map { ($0.name, $0.name.lowercased().difference(from: wanted).count) }
                .sorted { $0.1 < $1.1 }.prefix(3).map { $0.0 }
            throw GestureHubError("Unknown device_type '\(query)'. Near models: \(near.joined(separator: ", ")). Choose an identifier from the list of device types.")
        }
        return DeviceDescriptor(productFamily: type.productFamily, deviceTypeIdentifier: type.identifier,
                                deviceTypeName: type.name, modelIdentifier: type.modelIdentifier)
    }

    /// 사람이 쓴 기기 종류(식별자, 이름, 식별자 끝부분)를 식별자로 바꾼다.
    public static func resolveDeviceType(_ query: String, in types: [SimDeviceTypeSummary]) -> SimDeviceTypeSummary? {
        types.first { $0.identifier == query }
            ?? types.first { $0.name.caseInsensitiveCompare(query) == .orderedSame }
            ?? types.first { $0.identifier.hasSuffix("." + query) }
            ?? types.first { $0.identifier.lowercased().hasSuffix(query.lowercased().replacingOccurrences(of: " ", with: "-")) }
    }

    /// 사람이 쓴 런타임(식별자, "iOS 27.0", "iOS-27-0", 플랫폼 이름만 쓰면 그 플랫폼 최신)을 찾는다.
    public static func resolveRuntime(_ query: String, in runtimes: [SimRuntimeSummary], allowsSuffix: Bool = true) -> SimRuntimeSummary? {
        if let exact = runtimes.first(where: { $0.identifier == query || $0.name.caseInsensitiveCompare(query) == .orderedSame }) {
            return exact
        }
        if allowsSuffix, let r = runtimes.first(where: { $0.identifier.lowercased().hasSuffix("." + query.lowercased()) }) { return r }
        if let platform = SimPlatform(name: query) {
            return runtimes.filter { $0.platform == platform && $0.isAvailable }
                .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
        }
        return nil
    }
}

/// 런타임 설치처럼 오래 걸리는 명령을 뒤에서 돌리며 진행률을 알린다. 취소할 수 있다.
public final class LibraryJob: @unchecked Sendable {
    public struct Update: Sendable, Equatable {
        /// 0~1. 진행률을 모르면 nil.
        public var fraction: Double?
        /// 마지막 출력 한 줄.
        public var message: String
        public var finished: Bool
        public var succeeded: Bool
        public var cancelled: Bool
    }

    public let command: [String]
    public let dryRun: Bool
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    private var lastFraction: Double?

    public var commandLine: String {
        command.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
    }

    public init(command: [String], dryRun: Bool = false) {
        self.command = command
        self.dryRun = dryRun
    }

    /// 출력 한 줄에서 진행률(0~1)을 읽는다. 예: "Downloading iOS 27.2 Simulator (24B114): 12.5% (1.0 GB of 8.3 GB)".
    public static func parseProgress(_ line: String) -> Double? {
        guard let range = line.range(of: #"([0-9]{1,3}(?:\.[0-9]+)?)\s?%"#, options: .regularExpression) else { return nil }
        let number = line[range].replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Double(number), value >= 0, value <= 100 else { return nil }
        return value / 100
    }

    /// 출력 덩어리를 줄로 나눈다(진행률은 \r로 같은 줄을 덮어쓰는 경우가 많다).
    public static func lines(in chunk: String) -> [String] {
        chunk.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 명령을 시작한다. onUpdate는 뒤 스레드에서 불린다.
    public func start(onUpdate: @escaping @Sendable (Update) -> Void) {
        if dryRun {
            onUpdate(Update(fraction: 1, message: String(localized: "실행하지 않음(dry run): \(commandLine)"), finished: true, succeeded: true, cancelled: false))
            return
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: command[0])
        task.arguments = Array(command.dropFirst())
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        env["NSUnbufferedIO"] = "YES"
        task.environment = env
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        // 출력 읽기(readabilityHandler)와 종료 처리(terminationHandler)는 서로 다른 스레드에서 불린다.
        // 둘 다 이 직렬 큐 안에서만 파이프를 읽고 tail·finished를 만지며 onUpdate를 부른다. 그래서 마지막 줄이 섞이지 않고,
        // 끝난 뒤(finished == true)에는 진행 알림이 더 나가지 않는다.
        final class OutputState: @unchecked Sendable {
            let queue = DispatchQueue(label: "gesturehub.library-job.output")
            var tail = ""
            var finished = false
        }
        let state = OutputState()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            state.queue.sync {
                guard !state.finished else { return }
                let data = handle.availableData
                guard let self, !data.isEmpty else { return }
                for line in Self.lines(in: String(decoding: data, as: UTF8.self)) {
                    state.tail = line
                    let fraction = Self.parseProgress(line)
                    self.lock.lock()
                    if let fraction { self.lastFraction = fraction }
                    let current = self.lastFraction
                    self.lock.unlock()
                    onUpdate(Update(fraction: current, message: line, finished: false, succeeded: false, cancelled: false))
                }
            }
        }
        task.terminationHandler = { [weak self] process in
            pipe.fileHandleForReading.readabilityHandler = nil
            state.queue.sync {
                guard !state.finished else { return }
                let rest = pipe.fileHandleForReading.readDataToEndOfFile()
                if let line = Self.lines(in: String(decoding: rest, as: UTF8.self)).last { state.tail = line }
                state.finished = true
                var cancelled = false
                var fraction: Double?
                if let self {
                    self.lock.lock()
                    cancelled = self.cancelled
                    fraction = self.lastFraction
                    self.process = nil
                    self.lock.unlock()
                }
                let ok = process.terminationStatus == 0 && !cancelled
                let message = cancelled ? String(localized: "취소했습니다")
                    : (ok ? String(localized: "끝났습니다")
                          : String(localized: "실패했습니다 (종료 코드 \(process.terminationStatus)): \(state.tail)"))
                onUpdate(Update(fraction: ok ? 1 : fraction, message: message, finished: true, succeeded: ok, cancelled: cancelled))
            }
        }
        do {
            lock.lock()
            process = task
            lock.unlock()
            try task.runTool()
            let started = Update(fraction: nil, message: String(localized: "시작: \(commandLine)"), finished: false, succeeded: false, cancelled: false)
            state.queue.sync { if !state.finished { onUpdate(started) } }
        } catch {
            onUpdate(Update(fraction: nil, message: String(localized: "시작하지 못했습니다: \(error.localizedDescription)"), finished: true, succeeded: false, cancelled: false))
        }
    }

    /// 실행 중이면 멈춘다(SIGINT, 3초 뒤에도 남아 있으면 SIGTERM).
    public func cancel() {
        lock.lock()
        cancelled = true
        let task = process
        lock.unlock()
        guard let task, task.isRunning else { return }
        task.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if task.isRunning { task.terminate() }
        }
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return process?.isRunning ?? false
    }

    /// 끝날 때까지 기다리며 진행을 출력한다(CLI용).
    public func runBlocking(onUpdate: @escaping @Sendable (Update) -> Void) -> Update {
        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var last = Update(fraction: nil, message: "", finished: false, succeeded: false, cancelled: false) }
        let box = Box()
        start { update in
            onUpdate(update)
            if update.finished {
                box.last = update
                semaphore.signal()
            }
        }
        semaphore.wait()
        return box.last
    }
}
