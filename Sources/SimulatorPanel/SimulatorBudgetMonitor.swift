import SwiftUI
import GestureKit

// 호스트 부팅 예산(SimulatorBudgetInspector)을 GUI에 붙인다.
// - 부팅 게이트: AppModel.boot가 simctl boot 전에 한도를 확인하고, 넘으면 누가 기기를 쓰는지와 해결 방법을 보여 준다.
// - 유휴 종료 감시: coordination/budget.json에 idleShutdownSeconds가 있을 때만(opt-in) 돈다.
//   Previews·보호·임대 중·다른 도구가 쓰는 기기와 GestureHub가 지금 보여 주는 기기는 끄지 않는다.
//   프로세스 목록이나 claim 파일을 읽지 못하면 그 회차는 끄지 않는다(fail-safe).

/// 부팅을 막은 이유와 그때 켜져 있던 기기.
package struct BootBudgetBlock: Identifiable, Equatable {
    struct Row: Identifiable, Equatable {
        let udid: String
        let name: String
        let isPreviews: Bool
        /// 쓰고 있는 쪽(사람이 읽는 글). 비어 있으면 쓰는 곳을 찾지 못한 기기.
        let owners: [String]
        var id: String { udid }
        var isIdle: Bool { !isPreviews && owners.isEmpty }
    }

    package let id = UUID()
    let deviceUDID: String
    let deviceName: String
    let booted: Int
    let limit: Int
    let automatic: Bool
    let memoryGiB: Int
    let freeDiskGiB: Int?
    let rows: [Row]
    let policyURL: URL

    package static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

package enum BootBudgetGate {
    package enum Verdict {
        case allowed
        case blocked(BootBudgetBlock)
    }

    /// 부팅해도 되는지 본다(ps·claim 파일을 읽으므로 메인 스레드에서 부르지 않는다).
    package static func evaluate(device: SimulatorBudgetDevice, devices: [SimulatorBudgetDevice],
                         inspector: SimulatorBudgetInspector = .shared, store: LeaseStore = .shared) -> Verdict {
        do {
            try inspector.checkCanBoot(devices: devices, store: store, excludingUDID: device.udid)
            return .allowed
        } catch LeaseError.budgetExceeded(let booted, let limit, _) {
            let snap = inspector.snapshot(devices: devices, store: store)
            let rows = (snap.booted + snap.previews).map { d in
                BootBudgetBlock.Row(udid: d.udid, name: d.name, isPreviews: d.isPreviews,
                                    owners: d.isPreviews ? [String(localized: "Xcode Previews")] : snap.signals(for: d.udid).map(ownerText))
            }
            return .blocked(BootBudgetBlock(deviceUDID: device.udid, deviceName: device.name, booted: booted, limit: limit,
                                            automatic: snap.limits.automatic, memoryGiB: snap.limits.memoryGiB,
                                            freeDiskGiB: snap.limits.freeDiskGiB, rows: rows, policyURL: inspector.policyURL))
        } catch {
            // checkCanBoot은 한도 초과만 던진다. 그 밖의 실패로 부팅을 막지는 않는다.
            return .allowed
        }
    }

    static func ownerText(_ s: SimulatorOwnerSignal) -> String {
        switch s.kind {
        case .lease: return String(localized: "임대: \(s.by)")
        case .protection: return String(localized: "보호 기기")
        case .process: return String(localized: "프로세스: \(s.by)")
        case .testRunner: return String(localized: "UI 테스트: \(s.by)")
        case .agentDevice: return String(localized: "agent-device: \(s.by)")
        case .unreadableClaim: return String(localized: "읽지 못한 claim 파일 \(s.by)개")
        case .processScanFailed: return String(localized: "프로세스 목록을 읽지 못함")
        }
    }
}

/// 예산 요약과 유휴 종료 감시.
@MainActor
package final class SimulatorBudgetMonitor: ObservableObject {
    struct Status: Equatable {
        var totalBooted: Int
        var ceiling: Int
        var maxBooted: Int
        var automatic: Bool
        /// nil이면 유휴 종료를 쓰지 않는다(budget.json에 값이 없음).
        var idleShutdownSeconds: TimeInterval?
        /// 이번 회차에 종료를 건너뛴 이유(읽기 실패 등).
        var skipReason: String?
        var checkedAt: Date
    }

    @Published private(set) var status: Status?
    /// 최근 유휴 종료 기록(최신이 앞).
    @Published private(set) var events: [String] = []

    private let queue = DispatchQueue(label: "gesturehub.budget-watch", qos: .utility)
    private var timer: Timer?
    private var running = false
    private var devices: () -> [GHSimDeviceInfo] = { [] }
    private var exempt: () -> Set<String> = { [] }
    private var onShutdown: () -> Void = {}

    package init() {}

    /// devices: 지금 기기 목록, exempt: GestureHub가 지금 보여 주는 기기처럼 끄지 않을 UDID.
    package func start(devices: @escaping () -> [GHSimDeviceInfo], exempt: @escaping () -> Set<String>, onShutdown: @escaping () -> Void) {
        guard timer == nil else { return }
        self.devices = devices
        self.exempt = exempt
        self.onShutdown = onShutdown
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.tick() }
    }

    func tick() {
        guard !running else { return }
        running = true
        let all = devices().map(SimulatorBudgetDevice.init)
        let exempt = Set(exempt().map { $0.uppercased() })
        queue.async { [weak self] in
            let inspector = SimulatorBudgetInspector.shared
            let policy = inspector.policy()
            let snap = inspector.snapshot(devices: all, store: .shared)
            var skip: String?
            if snap.processScanFailed {
                skip = String(localized: "프로세스 목록을 읽지 못해 이번에는 끄지 않았습니다")
            } else if snap.unreadableClaims > 0 {
                skip = String(localized: "읽지 못한 claim 파일이 있어 이번에는 끄지 않았습니다")
            }
            var stopped: [SimulatorBudgetDevice] = []
            if policy.idleShutdownSeconds != nil, skip == nil {
                let candidates = all.filter { !exempt.contains($0.udid.uppercased()) }
                stopped = inspector.shutdownIdleDevices(devices: candidates, store: .shared) { udid in
                    try SimulatorLifecycle.shutdown(udid: udid)
                }
            }
            let status = Status(totalBooted: snap.totalBooted - stopped.count, ceiling: snap.limits.ceiling,
                                maxBooted: snap.limits.maxBooted, automatic: snap.limits.automatic,
                                idleShutdownSeconds: policy.idleShutdownSeconds, skipReason: policy.idleShutdownSeconds == nil ? nil : skip,
                                checkedAt: Date())
            DispatchQueue.main.async {
                guard let self else { return }
                self.running = false
                if self.status != status { self.status = status }
                guard !stopped.isEmpty else { return }
                let time = Date().formatted(date: .omitted, time: .shortened)
                let minutes = Int((policy.idleShutdownSeconds ?? 0) / 60)
                for d in stopped {
                    self.events.insert(String(localized: "\(time) \(d.name): \(minutes)분 넘게 쓰는 곳이 없어 종료"), at: 0)
                }
                self.events = Array(self.events.prefix(5))
                self.onShutdown()
            }
        }
    }
}
