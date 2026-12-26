import AppKit
import SwiftUI
import GestureKit

/// "기기 추가" 창의 상태와 동작. 새 기기 만들기, 런타임 내려받기, 기기 카탈로그 갱신을 맡는다.
/// 기기 세트·런타임이 바뀌면(DeviceSetWatcher) 앱의 기기 목록과 이 창의 목록을 곧바로 고친다.
@MainActor
package final class DeviceLibraryModel: ObservableObject {
    package static let shared = DeviceLibraryModel()

    package enum Tab: String, CaseIterable, Identifiable {
        case device, runtime, catalog
        package var id: String { rawValue }
        var label: String {
            switch self {
            case .device: return String(localized: "새 기기")
            case .runtime: return String(localized: "런타임")
            case .catalog: return String(localized: "기기 카탈로그")
            }
        }
    }

    /// 뒤에서 도는 작업(런타임 설치·이미지 추가).
    struct JobState: Equatable {
        var title: String
        var fraction: Double?
        var message: String
        var running: Bool
        var succeeded: Bool
    }

    @Published var tab: Tab = .device
    @Published private(set) var runtimes: [SimRuntimeSummary] = []
    @Published private(set) var deviceTypes: [SimDeviceTypeSummary] = []
    @Published private(set) var downloadable: [DownloadableRuntime] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingDownloadable = false
    @Published private(set) var downloadableError: String?
    @Published private(set) var lastError: String?
    /// 처음 본 기기 종류(앱을 쓰는 동안 새로 생긴 것).
    @Published private(set) var newTypeIDs: Set<String> = []

    // 새 기기
    @Published var family: DeviceFamily = .phone
    @Published var selectedTypeID: String? {
        didSet { if oldValue != selectedTypeID { typeSelectionChanged() } }
    }
    @Published var selectedRuntimeID: String?
    @Published var deviceName = ""
    @Published var bootAfterCreate = true
    @Published private(set) var isCreating = false
    @Published private(set) var createdMessage: String?

    // 런타임
    @Published var includeBeta = false
    @Published var platformFilter: SimPlatform? = nil
    @Published private(set) var job: JobState?
    @Published var pendingDownload: DownloadableRuntime?

    // 카탈로그
    @Published private(set) var catalogStatus: DeviceCatalogStore.Status = DeviceCatalogStore.shared.status
    @Published private(set) var catalogProfiles: [DeviceProfile] = DeviceCatalogStore.shared.catalog.profiles
    @Published private(set) var isUpdatingCatalog = false
    @Published private(set) var catalogMessage: String?

    private var hub: SimulatorHub?
    private var watcher: DeviceSetWatcher?
    private var deviceListHandlers: [() -> Void] = []
    private var runningJob: LibraryJob?
    private var nameEdited = false
    private var catalogObserver: NSObjectProtocol?
    private var refreshInFlight = false
    private var refreshAgain = false
    private let seenKey = "seenDeviceTypeIDs"

    private init() {
        hub = try? SimulatorHub()
        catalogObserver = NotificationCenter.default.addObserver(forName: DeviceCatalogStore.didChangeNotification, object: nil,
                                                                 queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.catalogChanged() }
        }
    }

    // MARK: 앱과 연결

    /// 기기 세트가 바뀌면 reload를 부르도록 지켜보기 시작한다(AppModel이 한 번 부른다).
    /// 실행 인자에 --open-device-library가 있으면 창을 연다.
    package func attach(reload: @escaping () -> Void) {
        deviceListHandlers.append(reload)
        connect(hub)
        // 카탈로그는 하루에 한 번 뒤에서 확인한다(실패는 조용히 넘긴다).
        DispatchQueue.global(qos: .utility).async {
            DeviceCatalogStore.shared.updateIfStale()
        }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--open-device-library") {
            if let i = args.firstIndex(of: "--device-library-tab"), i + 1 < args.count, let tab = Tab(rawValue: args[i + 1]) {
                self.tab = tab
            }
            if args.contains("--device-library-demo-job") { startDemoJob() }
            // AppModel을 만드는 중(주 창을 만드는 중)이므로 한 바퀴 뒤에 확인한다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { DeviceLibraryWindow.showAfterMainWindow() }
        }
    }

    /// Also called when Xcode comes while the app runs.
    package func connect(_ ready: SimulatorHub?) {
        guard watcher == nil, let ready else { return }
        hub = ready
        let watcher = DeviceSetWatcher(hub: ready) { [weak self] change in
            self?.handle(change)
        }
        watcher.start()
        self.watcher = watcher
    }

    /// GESTUREHUB_DEBUG_LIBRARY=1이면 기기 세트 변화를 표준 오류로 남긴다(확인용).
    nonisolated static var debug: Bool { ProcessInfo.processInfo.environment["GESTUREHUB_DEBUG_LIBRARY"] == "1" }

    private func handle(_ change: DeviceSetWatcher.Change) {
        if Self.debug {
            FileHandle.standardError.write(Data("[library] \(change) 알림 \(watcher?.usesNotifications == true ? "사용" : "없음(주기 확인)")\n".utf8))
        }
        switch change {
        case .devices:
            deviceListHandlers.forEach { $0() }
        case .library:
            // 새 런타임·기기 종류: 앱의 목록(런타임 이름)과 이 창의 목록을 함께 고친다.
            deviceListHandlers.forEach { $0() }
            refresh()
        }
    }

    // MARK: 목록

    /// 설치된 런타임과 기기 종류를 다시 읽는다(뒤 스레드에서 simctl).
    func refresh() {
        if refreshInFlight { refreshAgain = true; return }
        refreshInFlight = true
        isLoading = runtimes.isEmpty
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { (try DeviceLibrary.runtimes(), try DeviceLibrary.deviceTypes()) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshInFlight = false
                self.isLoading = false
                switch result {
                case .success(let (runtimes, types)):
                    self.apply(runtimes: runtimes, types: types)
                    self.lastError = nil
                case .failure(let error):
                    self.lastError = error.localizedDescription
                }
                if self.refreshAgain {
                    self.refreshAgain = false
                    self.refresh()
                }
            }
        }
    }

    private func apply(runtimes: [SimRuntimeSummary], types: [SimDeviceTypeSummary]) {
        // 처음 보는 기기 종류를 "새로 나옴"으로 표시한다. 맨 처음 실행이면 모두 본 것으로 둔다.
        let ids = Set(types.map(\.identifier))
        let defaults = UserDefaults.standard
        if let seen = defaults.array(forKey: seenKey) as? [String] {
            newTypeIDs.formUnion(ids.subtracting(seen))
            defaults.set(Array(Set(seen).union(ids)).sorted(), forKey: seenKey)
        } else {
            defaults.set(Array(ids).sorted(), forKey: seenKey)
        }
        self.runtimes = runtimes
        self.deviceTypes = types
        if !downloadable.isEmpty {
            let builds = Set(runtimes.map(\.build))
            downloadable = downloadable.map { var d = $0; d.isInstalled = builds.contains(d.build); return d }
        }
        if selectedTypeID == nil || !types.contains(where: { $0.identifier == selectedTypeID }) {
            selectedTypeID = typesForFamily.first?.identifier
        } else {
            typeSelectionChanged()
        }
    }

    /// 지금 고른 기기군의 기기 종류. 새로 나온 것과 지원 런타임이 있는 것을 앞에 둔다.
    var typesForFamily: [SimDeviceTypeSummary] {
        let supported = Set(runtimes.filter(\.isAvailable).flatMap(\.supportedDeviceTypes))
        return deviceTypes.filter { $0.family == family }.enumerated().sorted { a, b in
            let an = newTypeIDs.contains(a.element.identifier), bn = newTypeIDs.contains(b.element.identifier)
            if an != bn { return an }
            let ax = supported.contains(a.element.identifier), bx = supported.contains(b.element.identifier)
            if ax != bx { return ax }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// 카탈로그에 없는 새 기기군의 기기 종류(이름으로 짐작해 기타로 둔 것).
    var families: [DeviceFamily] {
        let present = Set(deviceTypes.map(\.family))
        return DeviceFamily.allCases.filter { $0 != .unknown || present.contains(.unknown) }
    }

    var selectedType: SimDeviceTypeSummary? { deviceTypes.first { $0.identifier == selectedTypeID } }

    /// 고른 기기 종류를 만들 수 있는 런타임(최신 순).
    var runtimesForSelectedType: [SimRuntimeSummary] {
        guard let id = selectedTypeID else { return [] }
        return runtimes.filter { $0.isAvailable && $0.supportedDeviceTypes.contains(id) }
            .sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    func isSupported(_ type: SimDeviceTypeSummary) -> Bool {
        runtimes.contains { $0.isAvailable && $0.supportedDeviceTypes.contains(type.identifier) }
    }

    func selectFamily(_ family: DeviceFamily) {
        self.family = family
        selectedTypeID = typesForFamily.first?.identifier
    }

    private func typeSelectionChanged() {
        let options = runtimesForSelectedType
        if selectedRuntimeID == nil || !options.contains(where: { $0.identifier == selectedRuntimeID }) {
            selectedRuntimeID = options.first?.identifier
        }
        if !nameEdited || deviceName.isEmpty {
            deviceName = selectedType?.name ?? ""
            nameEdited = false
        }
        createdMessage = nil
    }

    func nameChangedByUser() { nameEdited = true }

    // MARK: 기기 만들기

    var canCreate: Bool {
        !isCreating && selectedTypeID != nil && selectedRuntimeID != nil
            && !deviceName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func create() {
        guard canCreate, let type = selectedType, let runtimeID = selectedRuntimeID else { return }
        let name = deviceName.trimmingCharacters(in: .whitespaces)
        let boot = bootAfterCreate
        let known = runtimes
        let runtimeName = runtimes.first { $0.identifier == runtimeID }?.name ?? runtimeID
        isCreating = true
        createdMessage = nil
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () -> String in
                try NewDevice.create(boots: boot, checkBudget: NewDevice.checkBudget, make: {
                    try DeviceLibrary.createDevice(name: name, deviceType: type.identifier, runtime: runtimeID, runtimes: known)
                }, boot: { try DevicePool.boot(udid: $0) })
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isCreating = false
                switch result {
                case .success:
                    self.newTypeIDs.remove(type.identifier)
                    self.createdMessage = boot
                        ? String(localized: "\(name)(\(runtimeName))을(를) 만들고 켰습니다")
                        : String(localized: "\(name)(\(runtimeName))을(를) 만들었습니다")
                    self.nameEdited = false
                    self.deviceListHandlers.forEach { $0() }
                case .failure(let error):
                    self.lastError = error.localizedDescription
                    // 만든 뒤 켜지 못했을 수 있다.
                    self.deviceListHandlers.forEach { $0() }
                }
            }
        }
    }

    // MARK: 런타임

    func loadDownloadable(force: Bool = false) {
        guard force || downloadable.isEmpty, !isLoadingDownloadable else { return }
        isLoadingDownloadable = true
        downloadableError = nil
        let builds = Set(runtimes.map(\.build))
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try DeviceLibrary.downloadableRuntimes(installedBuilds: builds) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isLoadingDownloadable = false
                switch result {
                case .success(let list): self.downloadable = list
                case .failure(let error): self.downloadableError = error.localizedDescription
                }
            }
        }
    }

    /// 보여 줄 내려받기 목록: 필터를 적용하고 플랫폼마다 최신 8개까지.
    var visibleDownloadable: [DownloadableRuntime] {
        var perPlatform: [SimPlatform: Int] = [:]
        return downloadable.filter { item in
            guard includeBeta || !item.isBeta else { return false }
            if let platformFilter, item.platform != platformFilter { return false }
            perPlatform[item.platform, default: 0] += 1
            return perPlatform[item.platform]! <= 8
        }
    }

    var isJobRunning: Bool { job?.running == true }

    func install(_ runtime: DownloadableRuntime) {
        start(LibraryJob(command: DeviceLibrary.installCommand(for: runtime), dryRun: Self.dryRun),
              title: String(localized: "\(runtime.name) 내려받는 중"))
    }

    func addDiskImage() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "런타임 디스크 이미지 추가")
        panel.allowedContentTypes = [.diskImage]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        start(LibraryJob(command: DeviceLibrary.addImageCommand(path: url.path), dryRun: Self.dryRun),
              title: String(localized: "\(url.lastPathComponent) 추가하는 중"))
    }

    func cancelJob() {
        runningJob?.cancel()
    }

    func dismissJob() {
        if !isJobRunning { job = nil }
    }

    /// 화면 확인용: GESTUREHUB_LIBRARY_DRY_RUN=1이면 명령을 실행하지 않는다.
    static var dryRun: Bool { ProcessInfo.processInfo.environment["GESTUREHUB_LIBRARY_DRY_RUN"] == "1" }

    /// 화면 확인용(--device-library-demo-job): 내려받기 출력과 같은 꼴을 내는 짧은 셸 명령으로 진행 표시를 보여 준다.
    private func startDemoJob() {
        let script = "for i in $(seq 0 3 99); do printf 'Downloading iOS 27.2 Simulator (24B114): %d.0%% (2.5 GB of 8.3 GB)\\r' $i; sleep 1; done"
        let runtimeName = "iOS 27.2"
        start(LibraryJob(command: ["/bin/sh", "-c", script]), title: String(localized: "\(runtimeName) 내려받는 중"))
    }

    private func start(_ libraryJob: LibraryJob, title: String) {
        guard !isJobRunning else { return }
        runningJob = libraryJob
        job = JobState(title: title, fraction: nil, message: String(localized: "준비 중"), running: true, succeeded: false)
        libraryJob.start { [weak self] update in
            DispatchQueue.main.async {
                guard let self else { return }
                self.job = JobState(title: title, fraction: update.fraction, message: update.message,
                                    running: !update.finished, succeeded: update.succeeded)
                if update.finished {
                    self.runningJob = nil
                    if update.succeeded { self.refresh() }
                }
            }
        }
    }

    // MARK: 카탈로그

    func updateCatalog() {
        guard !isUpdatingCatalog else { return }
        isUpdatingCatalog = true
        catalogMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try DeviceCatalogStore.shared.update() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isUpdatingCatalog = false
                switch result {
                case .success(let r): self.catalogMessage = r.message
                case .failure(let error): self.catalogMessage = error.localizedDescription
                }
                self.catalogChanged()
            }
        }
    }

    func resetCatalog() {
        DeviceCatalogStore.shared.clearCache()
        catalogMessage = String(localized: "앱 기본 카탈로그로 되돌렸습니다")
        catalogChanged()
    }

    private func catalogChanged() {
        catalogStatus = DeviceCatalogStore.shared.status
        catalogProfiles = DeviceCatalogStore.shared.catalog.profiles
        // 기기군·능력은 카탈로그로 정하므로 목록을 다시 읽는다.
        if !deviceTypes.isEmpty { refresh() }
    }
}

/// "기기 추가" 창. 런타임을 내려받는 동안 다른 작업을 할 수 있게 시트 대신 따로 띄운다.
@MainActor
package enum DeviceLibraryWindow {
    private static var window: NSWindow?

    /// 실행 직후에 열 때: 앱의 주 창이 먼저 뜬 뒤에 연다(먼저 열면 SwiftUI가 주 창을 만들지 않는다).
    static func showAfterMainWindow(attempt: Int = 0) {
        let hasMain = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && $0 !== window }
        if DeviceLibraryModel.debug {
            FileHandle.standardError.write(Data("windows(\(attempt)): \(NSApp.windows.map { "\($0.title)|\($0.isVisible)|\(type(of: $0))" })\n".utf8))
        }
        if hasMain || attempt >= 40 {
            show()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showAfterMainWindow(attempt: attempt + 1) }
        }
    }

    package static func show(tab: DeviceLibraryModel.Tab? = nil) {
        let model = DeviceLibraryModel.shared
        if let tab { model.tab = tab }
        model.refresh()
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let controller = NSHostingController(rootView: DeviceLibraryRoot(model: model))
        controller.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: controller)
        window.title = String(localized: "기기 추가")
        window.identifier = NSUserInterfaceItemIdentifier("device-library")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 760, height: 560))
        window.contentMinSize = NSSize(width: 640, height: 460)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("GestureHubDeviceLibrary")
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

/// 기기 추가 창의 뿌리. 메인 창과 같은 테마(강조색·색 토큰)를 건다.
private struct DeviceLibraryRoot: View {
    @ObservedObject var model: DeviceLibraryModel
    @ObservedObject private var themes = ThemeStore.shared

    var body: some View {
        DeviceLibraryView()
            .environmentObject(model)
            .themed(themes.current, translucency: 0)
    }
}
