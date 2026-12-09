import Foundation
import SimBridge

/// 에이전트가 "이런 기기 하나"를 요청할 때 쓰는 조건.
public struct DeviceQuery: Codable, Hashable, Sendable, CustomStringConvertible {
    /// 기기 이름이나 기기 종류 이름에 들어 있는 글자(예: "iPhone 17 Pro", "Duo").
    public var name: String?
    /// 런타임 이름에 들어 있는 글자(예: "iOS 27.0", "watchOS").
    public var runtime: String?
    /// 기기군(iPhone, iPad, Apple Watch, Apple TV, Apple Vision).
    public var family: String?

    public init(name: String? = nil, runtime: String? = nil, family: String? = nil) {
        self.name = name
        self.runtime = runtime
        self.family = family
    }

    public func matches(_ d: GHSimDeviceInfo) -> Bool {
        if let name, !name.isEmpty,
           d.name.range(of: name, options: .caseInsensitive) == nil,
           d.deviceTypeName.range(of: name, options: .caseInsensitive) == nil { return false }
        if let runtime, !runtime.isEmpty, d.runtimeName.range(of: runtime, options: .caseInsensitive) == nil { return false }
        if let family, !family.isEmpty, DeviceFamily(device: d) != DeviceFamily(name: family) { return false }
        return true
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

/// 기기군. 기기마다 쓸 수 있는 조작이 다르다.
public enum DeviceFamily: String, Codable, CaseIterable, Sendable {
    case phone, pad, watch, tv, vision, unknown

    /// 기기 카탈로그(DeviceCatalogStore)로 정한다. 카탈로그에 없는 새 기기군은 이름으로 짐작한다.
    public init(device: GHSimDeviceInfo) {
        self = DeviceCatalogStore.shared.resolve(DeviceDescriptor(device: device)).family
    }

    /// productFamily·기기 종류 이름으로 짐작한다(카탈로그에 규칙이 없을 때 쓰는 기본 규칙).
    public init(productFamily: String, typeName: String = "") {
        let text = (productFamily + " " + typeName).lowercased()
        if text.contains("watch") { self = .watch }
        else if text.contains("tv") { self = .tv }
        else if text.contains("vision") || text.contains("reality") { self = .vision }
        else if text.contains("ipad") { self = .pad }
        else if text.contains("iphone") || text.contains("ipod") { self = .phone }
        else { self = .unknown }
    }

    public init(name: String) {
        switch name.lowercased() {
        case "iphone", "phone", "폰": self = .phone
        case "ipad", "pad", "패드": self = .pad
        case "watch", "apple watch", "워치": self = .watch
        case "tv", "apple tv", "appletv", "티비": self = .tv
        case "vision", "apple vision", "vision pro", "비전": self = .vision
        default: self = DeviceFamily(productFamily: name)
        }
    }

    public var label: String {
        switch self {
        case .phone: return "iPhone"
        case .pad: return "iPad"
        case .watch: return "Apple Watch"
        case .tv: return "Apple TV"
        case .vision: return "Apple Vision Pro"
        case .unknown: return String(localized: "기타")
        }
    }
}

/// 조건에 맞는 빈 기기를 골라 빌린다. 없으면 꺼진 기기를 부팅하거나 새로 만든다.
public enum DevicePool {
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
        try acquire(listDevices: { hub.devices() }, bootDevice: { try boot(udid: $0) }, store: store, query: query,
                    template: template, options: options, cancel: cancel, onWaitBudget: onWaitBudget, log: log)
    }

    /// 기기 목록과 부팅을 바꿔 끼울 수 있는 본체(시험용).
    static func acquire(listDevices: () -> [GHSimDeviceInfo], bootDevice: (String) throws -> Void,
                        store: LeaseStore, query: DeviceQuery, template: LeaseStore.Request, options: Options,
                        cancel: CancellationFlag? = nil, onWaitBudget: ((Int) -> Void)? = nil,
                        log: ((String) -> Void)? = nil) throws -> DeviceLease {
        func checkBudget(_ devices: [GHSimDeviceInfo], excludingUDID: String? = nil) throws {
            guard options.enforceBudget else { return }
            if let check = options.budgetCheck {
                try check(devices, store)
            } else {
                try SimulatorBudgetInspector(directory: store.directory)
                    .checkCanBoot(devices: devices.map(SimulatorBudgetDevice.init), store: store, excludingUDID: excludingUDID)
            }
        }
        let deadline = Date().addingTimeInterval(max(0, template.wait))
        var reportedBudgetWait = false
        while true {
            var lastBudgetError: Error? = nil
            let all = listDevices().filter(query.matches)
            let usable = all.filter { !store.isProtected($0.udid) }
            // 1) 켜져 있고 빈 기기
            for device in usable where device.isBooted && store.lease(for: device.udid) == nil {
                var request = template
                request.udid = device.udid
                request.wait = 0
                if let lease = try? store.acquire(request) { return lease }
            }
            // 2) 꺼진 기기를 먼저 빌린 뒤 부팅한다(부팅하는 동안 다른 에이전트가 가져가지 않게).
            if options.boot {
                for device in usable where !device.isBooted && store.lease(for: device.udid) == nil {
                    var request = template
                    request.udid = device.udid
                    request.wait = 0
                    guard let lease = try? store.acquire(request) else { continue }
                    do {
                        try checkBudget(listDevices(), excludingUDID: device.udid)
                        lastBudgetError = nil
                    } catch {
                        _ = try? store.release(token: lease.token)
                        if case LeaseError.budgetExceeded = error {
                            lastBudgetError = error
                            break
                        }
                        throw error
                    }
                    log?("\(device.name) (\(device.runtimeName)) 부팅 중")
                    do {
                        try bootDevice(device.udid)
                        return lease
                    } catch {
                        _ = try? store.release(token: lease.token)
                        log?("부팅 실패: \(error.localizedDescription)")
                    }
                }
            }
            // 3) 같은 종류·런타임으로 새 기기를 만든다.
            if options.create, lastBudgetError == nil, let model = all.first ?? listDevices().first(where: query.matches) {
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
                    let index = store.poolDevices().count + 1
                    let name = "GestureHub Pool \(model.deviceTypeName) #\(index)"
                    log?("\(name) 만드는 중")
                    let udid = try Shell.run("/usr/bin/xcrun", ["simctl", "create", name, model.deviceTypeIdentifier, model.runtimeIdentifier])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    try store.registerPool(PoolDevice(udid: udid, name: name, createdAt: Date(), createdBy: template.owner))
                    var request = template
                    request.udid = udid
                    request.wait = 0
                    let lease = try store.acquire(request)
                    do {
                        try bootDevice(udid)
                    } catch {
                        _ = try? store.release(token: lease.token)
                        throw error
                    }
                    return lease
                }
            }
            if Date() >= deadline || cancel?.isCancelled == true {
                if let lastBudgetError { throw lastBudgetError }
                if all.isEmpty { throw LeaseError.noMatchingDevice(query.description) }
                if let busy = usable.compactMap({ store.lease(for: $0.udid) }).first { throw LeaseError.busy(busy) }
                if usable.isEmpty, let p = all.first.flatMap({ d in store.protections().first { $0.udid == d.udid } }) {
                    throw LeaseError.protected(p)
                }
                throw LeaseError.noMatchingDevice(options.boot ? query.description
                    : String(localized: "\(query.description) (꺼진 기기는 --boot로 켤 수 있음)"))
            }
            if lastBudgetError != nil, !reportedBudgetWait {
                reportedBudgetWait = true
                onWaitBudget?(1)
            }
            Thread.sleep(forTimeInterval: min(0.5, max(0.05, deadline.timeIntervalSinceNow)))
        }
    }

    public static func boot(udid: String) throws {
        // 이미 켜져 있으면 boot가 실패하므로 결과는 bootstatus로 판단한다.
        _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "boot", udid])
        try Shell.run("/usr/bin/xcrun", ["simctl", "bootstatus", udid])
    }

    /// GestureHub가 만든 풀 기기 중 빌리지 않은 것을 지운다.
    public static func prune(hub: SimulatorHub, store: LeaseStore = .shared) throws -> [PoolDevice] {
        var removed: [PoolDevice] = []
        for device in store.poolDevices() where store.lease(for: device.udid) == nil {
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", device.udid])
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "delete", device.udid])
            try store.unregisterPool(udid: device.udid)
            removed.append(device)
        }
        return removed
    }
}
