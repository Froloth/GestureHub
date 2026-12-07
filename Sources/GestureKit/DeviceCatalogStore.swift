import Foundation
import SimBridge

/// 지금 쓰는 기기 카탈로그. 앱에 든 기본 카탈로그와 원격에서 받아 둔 카탈로그 중 revision이 큰 것을 쓴다.
///
/// 캐시 위치: ~/Library/Application Support/GestureHub/Devices/catalog.json
/// (GESTUREHUB_STATE_DIR가 있으면 그 아래 Devices). 원격 주소는 GESTUREHUB_CATALOG_URL로 바꿀 수 있다.
public final class DeviceCatalogStore: @unchecked Sendable {
    /// 원격 카탈로그 기본 주소.
    public static let defaultRemoteURL = URL(string: "https://raw.githubusercontent.com/Froloth/gesturehub-devices/main/catalog.json")!

    public static var remoteURL: URL {
        if let raw = ProcessInfo.processInfo.environment["GESTUREHUB_CATALOG_URL"], !raw.isEmpty {
            return url(from: raw)
        }
        return defaultRemoteURL
    }

    /// "https://…", "file://…" 또는 파일 경로를 URL로.
    public static func url(from raw: String) -> URL {
        if let url = URL(string: raw), url.scheme != nil { return url }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
    }

    public static var defaultDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true).appendingPathComponent("Devices", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("GestureHub/Devices", isDirectory: true)
    }

    public static let shared = DeviceCatalogStore(directory: DeviceCatalogStore.defaultDirectory)

    /// 카탈로그가 바뀌면(받기·캐시 지우기) 보내는 알림.
    public static let didChangeNotification = Notification.Name("GestureHubDeviceCatalogDidChange")

    public enum Source: String, Sendable {
        case builtin, downloaded
        public var label: String { self == .builtin ? String(localized: "앱 기본값") : String(localized: "내려받은 카탈로그") }
    }

    public struct Status: Sendable {
        public var source: Source
        public var revision: Int
        public var updated: String?
        public var builtinRevision: Int
        /// 마지막으로 원격을 확인한 때.
        public var lastChecked: Date?
        public var remoteURL: URL
        public var profileCount: Int
    }

    public enum UpdateResult: Sendable, Equatable {
        /// 새 카탈로그를 받아 적용했다.
        case updated(from: Int, to: Int)
        /// 이미 같은 revision이다.
        case unchanged(Int)
        /// 받은 것이 앱 기본값보다 오래돼 쓰지 않는다.
        case olderThanBuiltin(remote: Int, builtin: Int)

        public var message: String {
            switch self {
            case .updated(let from, let to): return String(localized: "카탈로그를 업데이트했습니다 (revision \(from) → \(to))")
            case .unchanged(let rev): return String(localized: "이미 최신입니다 (revision \(rev))")
            case .olderThanBuiltin(let remote, let builtin): return String(localized: "원격 카탈로그(revision \(remote))가 앱 기본값(\(builtin))보다 오래돼 앱 기본값을 씁니다")
            }
        }
    }

    public let directory: URL
    public let builtin: DeviceCatalog
    private let lock = NSLock()
    private var current: DeviceCatalog
    private var source: Source = .builtin
    private var cache: [DeviceDescriptor: ResolvedDeviceProfile] = [:]

    public var cacheURL: URL { directory.appendingPathComponent("catalog.json") }
    private var checkedURL: URL { directory.appendingPathComponent("last-check") }

    public init(directory: URL, builtin: DeviceCatalog = .builtin) {
        self.directory = directory
        self.builtin = builtin
        self.current = builtin
        reloadFromDisk()
    }

    public var catalog: DeviceCatalog {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    public var status: Status {
        lock.lock(); defer { lock.unlock() }
        let checked = (try? FileManager.default.attributesOfItem(atPath: checkedURL.path))?[.modificationDate] as? Date
        return Status(source: source, revision: current.revision, updated: current.updated, builtinRevision: builtin.revision,
                      lastChecked: checked, remoteURL: Self.remoteURL, profileCount: current.profiles.count)
    }

    /// 기기에 맞는 프로필(결과는 기기 종류·런타임별로 기억한다).
    public func resolve(_ descriptor: DeviceDescriptor) -> ResolvedDeviceProfile {
        lock.lock()
        if let hit = cache[descriptor] { lock.unlock(); return hit }
        let catalog = current
        lock.unlock()
        let resolved = catalog.resolve(descriptor)
        lock.lock()
        cache[descriptor] = resolved
        lock.unlock()
        return resolved
    }

    /// 캐시 파일을 다시 읽는다. 없거나 깨졌거나 기본값보다 오래되면 기본값을 쓴다.
    public func reloadFromDisk() {
        var chosen = builtin
        var chosenSource = Source.builtin
        if let data = try? Data(contentsOf: cacheURL), let cached = try? DeviceCatalog.decode(data), cached.revision > builtin.revision {
            chosen = cached
            chosenSource = .downloaded
        }
        apply(chosen, source: chosenSource)
    }

    /// 받은 JSON을 검사하고 캐시에 저장한 뒤 적용한다.
    @discardableResult
    public func install(data: Data) throws -> UpdateResult {
        let incoming = try DeviceCatalog.decode(data)
        let before = catalog.revision
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: cacheURL, options: .atomic)
        if incoming.revision <= builtin.revision {
            // 앱 기본값과 같거나 오래된 카탈로그는 기본값을 쓴다.
            reloadFromDisk()
            return incoming.revision == builtin.revision
                ? .unchanged(builtin.revision)
                : .olderThanBuiltin(remote: incoming.revision, builtin: builtin.revision)
        }
        apply(incoming, source: .downloaded)
        return incoming.revision == before ? .unchanged(before) : .updated(from: before, to: incoming.revision)
    }

    /// 원격 카탈로그를 받아 적용한다. 네트워크를 쓰므로 메인 스레드에서 부르지 않는다.
    @discardableResult
    public func update(from url: URL? = nil, timeout: TimeInterval = 20) throws -> UpdateResult {
        let target = url ?? Self.remoteURL
        // 실패해도 확인한 때를 남긴다(updateIfStale이 실패한 주소를 계속 두드리지 않게).
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: checkedURL.path, contents: Data(ISO8601DateFormatter().string(from: Date()).utf8))
        let data = try Self.fetch(target, timeout: timeout)
        return try install(data: data)
    }

    /// 마지막 확인이 interval보다 오래됐으면 원격을 확인한다(실패는 무시). 앱이 켜질 때 뒤에서 부른다.
    public func updateIfStale(interval: TimeInterval = 24 * 3600) {
        if let last = status.lastChecked, Date().timeIntervalSince(last) < interval { return }
        _ = try? update()
    }

    /// 받아 둔 카탈로그를 지우고 앱 기본값으로 돌아간다.
    public func clearCache() {
        try? FileManager.default.removeItem(at: cacheURL)
        reloadFromDisk()
    }

    private func apply(_ catalog: DeviceCatalog, source: Source) {
        lock.lock()
        let changed = catalog != current || source != self.source
        current = catalog
        self.source = source
        cache.removeAll()
        lock.unlock()
        if changed { NotificationCenter.default.post(name: Self.didChangeNotification, object: self) }
    }

    static func fetch(_ url: URL, timeout: TimeInterval) throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var result: Result<Data, Error> = .failure(GestureHubError(String(localized: "응답이 없습니다"))) }
        let box = Box()
        let task = session.dataTask(with: url) { data, response, error in
            if let error {
                box.result = .failure(GestureHubError(String(localized: "카탈로그를 받지 못했습니다: \(error.localizedDescription)")))
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                box.result = .failure(GestureHubError(String(localized: "카탈로그를 받지 못했습니다: HTTP \(http.statusCode) (\(url.absoluteString))")))
            } else {
                box.result = .success(data ?? Data())
            }
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + timeout + 5) == .timedOut {
            task.cancel()
            throw GestureHubError(String(localized: "카탈로그 받기가 \(Int(timeout))초 안에 끝나지 않았습니다"))
        }
        return try box.result.get()
    }
}

extension DeviceFamily {
    /// 카탈로그로 정한 기기군. 카탈로그에 없으면 이름으로 짐작한다.
    public init(descriptor: DeviceDescriptor, store: DeviceCatalogStore = .shared) {
        self = store.resolve(descriptor).family
    }
}

extension GHSimDeviceInfo {
    /// 카탈로그로 정한 이 기기의 프로필.
    public var profile: ResolvedDeviceProfile { DeviceCatalogStore.shared.resolve(DeviceDescriptor(device: self)) }
}
