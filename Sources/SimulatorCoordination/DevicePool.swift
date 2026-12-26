import Foundation
import GestureCore
import SimBridge
import SimulatorEngine

/// 에이전트가 "이런 기기 하나"를 요청할 때 쓰는 조건.
public struct DeviceQuery: Codable, Hashable, Sendable, CustomStringConvertible {
    /// 기기 이름이나 기기 종류 이름에 들어 있는 글자(예: "iPhone 17 Pro", "Duo").
    public var name: String?
    /// 런타임 이름에 들어 있는 글자(예: "iOS 27.0", "watchOS").
    public var runtime: String?
    /// 기기군(iPhone, iPad, Apple Watch, Apple TV, Apple Vision).
    public var family: String?
    package var runtimeIdentifier: String?

    public init(name: String? = nil, runtime: String? = nil, family: String? = nil) {
        self.name = name
        self.runtime = runtime
        self.family = family
    }

    public func matches(_ d: GHSimDeviceInfo) -> Bool {
        if let name, !name.isEmpty,
           d.name.range(of: name, options: .caseInsensitive) == nil,
           d.deviceTypeName.range(of: name, options: .caseInsensitive) == nil { return false }
        if let runtimeIdentifier {
            if d.runtimeIdentifier != runtimeIdentifier { return false }
        } else if let runtime, !runtime.isEmpty, d.runtimeName.range(of: runtime, options: .caseInsensitive) == nil {
            return false
        }
        if let family, !family.isEmpty, DeviceFamily(device: d) != DeviceFamily(name: family) { return false }
        return true
    }

    package func matching(_ devices: [GHSimDeviceInfo]) throws -> [GHSimDeviceInfo] {
        let results = devices.filter(matches)
        guard results.isEmpty else { return results }
        let wanted = (name ?? runtime ?? family ?? "").lowercased()
        func score(_ candidate: String) -> Int {
            let text = candidate.lowercased()
            if text.contains(wanted) { return wanted.count }
            return zip(wanted, text).prefix { $0 == $1 }.count
        }
        let nearby = Set(devices.flatMap { [$0.name, $0.deviceTypeName, $0.runtimeName] }).sorted {
            let left = score($0), right = score($1)
            return left == right ? $0 < $1 : left > right
        }.prefix(6)
        throw GestureHubError("No simulator matches \(description). " +
            (nearby.isEmpty ? "No simulators are installed." : "Nearby names: " + nearby.joined(separator: ", ")))
    }

    public var description: String {
        [name.map { String(localized: "이름 \($0)") }, runtime.map { String(localized: "런타임 \($0)") },
         family.map { String(localized: "기기군 \($0)") }]
            .compactMap { $0 }.joined(separator: ", ").ifEmpty(String(localized: "조건 없음"))
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

/// 조건에 맞는 빈 기기를 골라 빌린다. 없으면 꺼진 기기를 부팅하거나 새로 만든다.
public enum DevicePool {
    /// 풀 기기 이름을 생성한다(`EngineEnvironment.shared.poolDevicePrefix` 반영).
    public static func poolDeviceName(deviceTypeName: String, index: Int) -> String {
        "\(EngineEnvironment.shared.poolDevicePrefix) \(deviceTypeName) #\(index)"
    }

    /// 주어진 기기 이름이 현재 설정된 풀 접두사(또는 기존 `"GestureHub Pool "`)와 일치하는지 확인한다.
    public static func isPoolDeviceName(_ name: String) -> Bool {
        let prefix = EngineEnvironment.shared.poolDevicePrefix
        return name.hasPrefix("\(prefix) ") || name.hasPrefix("GestureHub Pool ")
    }
    public struct Options: Sendable {
        public var boot: Bool
        public var create: Bool
        /// 기기를 켜기 전에 호스트 자원 예산(SimulatorBudgetInspector)을 확인한다. 꽉 찼으면 LeaseError.budgetExceeded.
        public var enforceBudget: Bool
        /// 예산 확인을 바꿔 끼운다(시험·정책 주입). (지금 기기 목록, 임대 기록)을 받고 못 켜면 던진다. nil이면 기본 점검기를 쓴다.
        public var budgetCheck: (@Sendable ([GHSimDeviceInfo], LeaseStore) throws -> Void)?
        public init(boot: Bool = true, create: Bool = false, enforceBudget: Bool = true,
                    budgetCheck: (@Sendable ([GHSimDeviceInfo], LeaseStore) throws -> Void)? = nil) {
            self.boot = boot
            self.create = create
            self.enforceBudget = enforceBudget
            self.budgetCheck = budgetCheck
        }
    }

    /// template의 udid는 무시한다. 고른 기기의 임대를 돌려준다.
    public static func acquire(hub: SimulatorHub, store: LeaseStore = .shared, query: DeviceQuery,
                               template: LeaseStore.Request, options: Options = Options(),
                               cancel: CancellationFlag? = nil, onWaitBudget: ((Int) -> Void)? = nil,
                               log: ((String) -> Void)? = nil) throws -> DeviceLease {
        try acquire(listDevices: { hub.devices() }, bootDevice: { try boot(udid: $0, cancel: cancel) }, store: store, query: query,
                    template: template, options: options, cancel: cancel, onWaitBudget: onWaitBudget, log: log)
    }

    /// 기기 목록과 부팅을 바꿔 끼울 수 있는 본체(시험용).
    static func acquire(listDevices: () -> [GHSimDeviceInfo], bootDevice: (String) throws -> Void,
                        store: LeaseStore, query: DeviceQuery, template: LeaseStore.Request, options: Options,
                        cancel: CancellationFlag? = nil, onWaitBudget: ((Int) -> Void)? = nil,
                        log: ((String) -> Void)? = nil) throws -> DeviceLease {
        try store.checkReadable()
        func checkBudget(_ devices: [GHSimDeviceInfo], excludingUDID: String? = nil) throws {
            guard options.enforceBudget else { return }
            if let check = options.budgetCheck {
                try check(devices, store)
            } else {
                try SimulatorBudgetInspector(directory: store.directory, clientPID: template.ownership?.client.pid)
                    .checkCanBoot(devices: devices.map(SimulatorBudgetDevice.init), store: store, excludingUDID: excludingUDID)
            }
        }
        func abandon(_ lease: DeviceLease) {
            _ = try? store.release(token: lease.token)
            template.ownership?.forget(lease.token)
        }
        let deadline = Date().addingTimeInterval(max(0, template.wait))
        var reportedBudgetWait = false
        var failed: Set<String> = [], lastBootError: Error?
        while true {
            if cancel?.isCancelled == true { throw CancellationError() }
            var lastBudgetError: Error? = nil
            let all = try query.matching(listDevices())
            let usable = all.filter { !failed.contains($0.udid) && !store.isProtected($0.udid) }
            // 1) 켜져 있고 빈 기기
            for device in usable where device.isBooted && store.lease(for: device.udid) == nil {
                var request = template
                request.udid = device.udid
                request.wait = 0
                if let lease = try? store.acquire(request, cancel: cancel) { return lease }
            }
            // 2) 꺼진 기기를 먼저 빌린 뒤 부팅한다(부팅하는 동안 다른 에이전트가 가져가지 않게).
            if options.boot {
                for device in usable where !device.isBooted && store.lease(for: device.udid) == nil {
                    var request = template
                    request.udid = device.udid
                    request.wait = 0
                    guard let lease = try? store.acquire(request, cancel: cancel) else { continue }
                    do {
                        try checkBudget(listDevices(), excludingUDID: device.udid)
                        lastBudgetError = nil
                    } catch {
                        abandon(lease)
                        if case LeaseError.budgetExceeded = error {
                            lastBudgetError = error
                            break
                        }
                        throw error
                    }
                    log?("\(device.name) (\(device.runtimeName)) 부팅 중")
                    do {
                        if cancel?.isCancelled == true { throw CancellationError() }
                        try bootDevice(lease.udid)
                        return lease
                    } catch {
                        abandon(lease)
                        failed.insert(device.udid)
                        lastBootError = error
                        log?("부팅 실패: \(error.localizedDescription)")
                    }
                }
            }
            // 3) 같은 종류·런타임으로 새 기기를 만든다.
            if options.create, lastBudgetError == nil, let model = all.first {
                var canCreate = true
                do {
                    try checkBudget(listDevices())
                } catch {
                    if case LeaseError.budgetExceeded = error {
                        lastBudgetError = error
                        canCreate = false
                    } else {
                        throw error
                    }
                }
                if canCreate {
                    if cancel?.isCancelled == true { throw CancellationError() }
                    let index = store.poolDevices().count + 1
                    let name = poolDeviceName(deviceTypeName: model.deviceTypeName, index: index)
                    log?("\(name) 만드는 중")
                    let udid = try Shell.run("/usr/bin/xcrun", ["simctl", "create", name, model.deviceTypeIdentifier, model.runtimeIdentifier])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    try store.registerPool(PoolDevice(udid: udid, name: name, createdAt: Date(), createdBy: template.owner))
                    var request = template
                    request.udid = udid
                    request.wait = 0
                    let lease = try store.acquire(request, cancel: cancel)
                    do {
                        if cancel?.isCancelled == true { throw CancellationError() }
                        try bootDevice(lease.udid)
                    } catch {
                        abandon(lease)
                        throw error
                    }
                    return lease
                }
            }
            if Date() >= deadline || cancel?.isCancelled == true {
                try cancel?.check()
                if let lastBootError { throw lastBootError }
                if let lastBudgetError { throw lastBudgetError }
                if let busy = usable.compactMap({ store.lease(for: $0.udid) }).first { throw LeaseError.busy(busy) }
                if usable.isEmpty, let p = all.first.flatMap({ d in store.protections().first { $0.udid == d.udid.uppercased() } }) {
                    throw LeaseError.protected(p)
                }
                throw LeaseError.noMatchingDevice(options.boot ? query.description
                    : String(localized: "\(query.description) (꺼진 기기는 boot:true 또는 --boot로 켤 수 있음)"))
            }
            if lastBudgetError != nil, !reportedBudgetWait {
                reportedBudgetWait = true
                onWaitBudget?(1)
            }
            Thread.sleep(forTimeInterval: min(0.5, max(0.05, deadline.timeIntervalSinceNow)))
        }
    }

    /// Roll back only a new lease. A repeated acquire may have renewed one the caller already knows.
    package static func acquireDirect(_ request: LeaseStore.Request, store: LeaseStore, cancel: CancellationFlag?,
                                      prepare: (String) throws -> Void) throws -> DeviceLease {
        let previous = store.lease(for: request.udid)?.token
        let lease = try store.acquire(request, cancel: cancel)
        do {
            try cancel?.check()
            try store.authorize(.command, udid: lease.udid, intent: .operate, token: lease.token)
            try prepare(lease.udid)
            return lease
        } catch {
            if lease.token != previous { _ = try? store.release(token: lease.token) }
            throw error
        }
    }

    public static func boot(udid: String) throws {
        try boot(udid: udid, cancel: nil)
    }

    package static func boot(udid: String, cancel: CancellationFlag?,
                             run injected: (([String]) throws -> Void)? = nil) throws {
        let run = injected ?? { args in
            _ = try BoundedSimctl(cancel: cancel, seconds: .infinity).run(Array(args.dropFirst()))
        }
        if cancel?.isCancelled == true { throw CancellationError() }
        // 이미 켜져 있으면 boot가 실패하므로 결과는 bootstatus로 판단한다.
        try? run(["simctl", "boot", udid])
        if cancel?.isCancelled == true { throw CancellationError() }
        try run(["simctl", "bootstatus", udid])
    }

    /// GestureHub가 만든 풀 기기 중 빌리지 않은 것을 지운다.
    public static func prune(hub: SimulatorHub, store: LeaseStore = .shared, cancel: CancellationFlag? = nil, owner: String? = nil,
                             beforeShutdown: (String) throws -> Void = { _ in }) throws -> [PoolDevice] {
        try prune(devices: hub.devices(), store: store, cancel: cancel, owner: owner, shutdown: {
            try beforeShutdown($0)
            try cancel?.check()
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", $0])
        }, delete: { _ = try Shell.run("/usr/bin/xcrun", ["simctl", "delete", $0]) })
    }

    static func prune(devices: [GHSimDeviceInfo], store: LeaseStore, cancel: CancellationFlag? = nil, owner: String? = nil,
                      shutdown: (String) throws -> Void, delete: (String) throws -> Void) throws -> [PoolDevice] {
        try store.checkReadable()
        let free = store.poolDevices().filter { !store.isProtected($0.udid) && store.lease(for: $0.udid) == nil }
        guard !devices.isEmpty || free.isEmpty else { throw GestureHubError("Empty simulator list. Pool registrations kept.") }
        var grants = PoolGrants()
        return try store.withAccess(.command, devices: free.map(\.udid), owner: owner, purpose: "pool prune",
                                    cancel: cancel, granted: { grants = PoolGrants($0) }) { _ in
            var removed: [PoolDevice] = [], applied: [String] = [], failures: [String] = []
            for device in free {
                let id = device.udid
                do {
                    try cancel?.check()
                    guard grants.allows(id, store) else { continue }
                    if let target = devices.first(where: { $0.udid.uppercased() == id.uppercased() }) {
                        if target.isBooted {
                            try shutdown(id)
                            applied.append("stopped \(id)")
                        }
                        try cancel?.check()
                        guard grants.allows(id, store) else { continue }
                        try delete(id)
                        applied.append("deleted \(id)")
                    }
                    try store.unregisterPool(udid: id)
                    removed.append(device)
                    applied.append("unregistered \(id)")
                } catch {
                    failures.append("\(id) \(error.localizedDescription)")
                    if cancel?.isCancelled == true { break }
                }
            }
            if !failures.isEmpty { throw AppliedChange(applied: applied, cause: GestureHubError(failures.joined(separator: ", "))) }
            return removed
        }
    }
}

package struct PoolGrants {
    private let leases: [DeviceLease]
    package init(_ leases: [DeviceLease] = []) { self.leases = leases }

    package func allows(_ id: String, _ store: LeaseStore) -> Bool {
        guard let lease = leases.first(where: { $0.udid == id.uppercased() }) else { return false }
        return (try? store.authorize(.command, udid: id, intent: .operate, token: lease.token)) != nil
    }
}

package struct AppliedChange: LocalizedError {
    package let applied: [String]
    package let cause: Error
    package init(applied: [String], cause: Error) { self.applied = applied; self.cause = cause }
    package var errorDescription: String? {
        applied.isEmpty ? cause.localizedDescription : "Applied \(applied.joined(separator: ", ")). Stopped: \(cause.localizedDescription)"
    }
}
