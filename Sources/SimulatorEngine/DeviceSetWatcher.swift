import Foundation
import GestureCore
import SimBridge

/// 기기 세트·런타임·기기 종류가 바뀌면 곧바로 알린다. 앱을 다시 켜지 않아도 새 기기·런타임이 보이게 한다.
///
/// - 기기 추가·삭제·이름 변경·부팅 상태: CoreSimulator SimDeviceSet 알림(registerNotificationHandlerOnQueue:handler:).
///   알림을 못 받는 환경이면 기기 목록 지문을 주기적으로 비교한다(셸 없이 프로세스 안에서).
/// - 런타임·기기 종류: 런타임 이미지·프로필 폴더를 파일 시스템 이벤트로 지켜보고,
///   프로세스 안의 목록 지문도 가끔 비교한다.
/// 모든 확인은 뒤 큐에서 하고, handler는 main 큐에서 짧게 모아(debounce) 부른다.
public final class DeviceSetWatcher: @unchecked Sendable {
    public enum Change: Sendable, Equatable {
        /// 기기 목록이 바뀌었다(kind: device_added, device_removed, device_renamed, device_state, poll 등).
        case devices(kind: String, udid: String?)
        /// 런타임·기기 종류 목록이 바뀌었을 수 있다.
        case library
    }

    public let hub: SimulatorHub
    /// 알림으로 받고 있는지(false면 주기 확인만 한다).
    public private(set) var usesNotifications = false

    private let queue = DispatchQueue(label: "gesturehub.device-watcher", qos: .utility)
    private let handler: @MainActor (Change) -> Void
    private var timer: DispatchSourceTimer?
    private var sources: [DispatchSourceFileSystemObject] = []
    private var deviceSignature = ""
    private var librarySignature = ""
    private var pendingDevices: Change?
    private var pendingLibrary = false
    private var flushScheduled = false
    private var tick = 0
    private var running = false

    /// 런타임 이미지·기기 종류 프로필이 놓이는 폴더.
    public static var libraryPaths: [String] {
        var paths = [
            "/Library/Developer/CoreSimulator/Images",
            "/Library/Developer/CoreSimulator/Volumes",
            "/Library/Developer/CoreSimulator/Profiles/Runtimes",
            "/Library/Developer/CoreSimulator/Profiles/DeviceTypes",
            NSHomeDirectory() + "/Library/Developer/CoreSimulator/Profiles/Runtimes",
            NSHomeDirectory() + "/Library/Developer/CoreSimulator/Profiles/DeviceTypes",
        ]
        if let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !developer.isEmpty {
            paths.append(developer + "/Platforms")
        }
        return paths
    }

    public init(hub: SimulatorHub, handler: @escaping @MainActor (Change) -> Void) {
        self.hub = hub
        self.handler = handler
    }

    deinit { stop() }

    public func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            deviceSignature = hub.service.deviceSetSignature()
            librarySignature = hub.service.librarySignature()
            usesNotifications = hub.service.startObservingDeviceSet(on: queue) { [weak self] kind, udid in
                self?.enqueue(.devices(kind: kind, udid: udid))
            }
            watchLibraryFolders()
            // 알림이 있으면 3초, 없으면 1초마다 기기 지문을 비교한다(알림을 놓치는 경우 대비). 런타임 지문은 10초마다.
            let interval: DispatchTimeInterval = usesNotifications ? .seconds(3) : .seconds(1)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in self?.poll() }
            timer.resume()
            self.timer = timer
        }
    }

    public func stop() {
        let service = hub.service
        queue.async { [self] in
            guard running else { return }
            running = false
            service.stopObservingDeviceSet()
            timer?.cancel()
            timer = nil
            sources.forEach { $0.cancel() }
            sources.removeAll()
        }
    }

    // MARK: 큐 안

    private func poll() {
        let devices = hub.service.deviceSetSignature()
        if devices != deviceSignature { enqueue(.devices(kind: "poll", udid: nil)) }
        tick += 1
        let every = usesNotifications ? 3 : 10
        if tick % every == 0 {
            let library = hub.service.librarySignature()
            if library != librarySignature { enqueue(.library) }
        }
    }

    private func enqueue(_ change: Change) {
        switch change {
        case .devices(let kind, _):
            // 부팅 중 BootStatus 같은 잦은 알림은 목록이 실제로 바뀐 때만 넘긴다.
            let signature = hub.service.deviceSetSignature()
            let changed = signature != deviceSignature
            deviceSignature = signature
            guard changed || kind.hasPrefix("device_") else { return }
            pendingDevices = change
        case .library:
            librarySignature = hub.service.librarySignature()
            pendingLibrary = true
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        // 생성·부팅은 알림이 여러 번 이어 오므로 잠깐 모았다가 한 번에 알린다.
        queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        var changes: [Change] = []
        if let devices = pendingDevices { changes.append(devices) }
        if pendingLibrary { changes.append(.library) }
        pendingDevices = nil
        pendingLibrary = false
        guard !changes.isEmpty else { return }
        let handler = self.handler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                for change in changes { handler(change) }
            }
        }
    }

    private func watchLibraryFolders() {
        for path in Self.libraryPaths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .link], queue: queue)
            source.setEventHandler { [weak self] in
                // 마운트가 끝나고 CoreSimulator가 목록을 고칠 시간을 준다.
                self?.queue.asyncAfter(deadline: .now() + 1) { self?.enqueue(.library) }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
    }
}
