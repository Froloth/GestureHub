import Foundation
import GestureKit

/// "기기 추가" 창이 기기를 만들고 켜는 순서.
enum NewDevice {
    /// 부팅 한도는 만들기 전과 켜기 직전에 본다. 켜는 동안에는 짧은 임대가 있어 다른 쪽이 이 기기를 쓰지 못한다.
    /// - Parameter checkBudget: 켜려는 기기의 UDID를 받는다. 만들기 전에는 비어 있다. 자리가 없으면 던진다.
    static func create(boots: Bool, store: LeaseStore = .shared, checkBudget: (String) throws -> Void,
                       make: () throws -> String, boot: (String) throws -> Void) throws -> String {
        if boots { try checkBudget("") }
        let udid = try make()
        guard boots else { return udid }
        do {
            try store.withAccess(.command, devices: [udid], purpose: "boot") { _ in
                try checkBudget(udid)
                try boot(udid)
            }
        } catch {
            throw GestureHubError(String(localized: "기기를 만들었지만 켜지 못했습니다: \(error.localizedDescription)"))
        }
        return udid
    }

    static func checkBudget(_ udid: String) throws {
        let devices = try SimulatorHub().devices().map(SimulatorBudgetDevice.init)
        try SimulatorBudgetInspector.shared.checkCanBoot(devices: devices, store: .shared, excludingUDID: udid)
    }
}

extension Pairing {
    /// 앱의 사람이 부른다. 이 창의 임대는 두 기기 가운데 하나의 것일 때만 쓰인다.
    init(person lease: DeviceLease?, store: LeaseStore = .shared) {
        self.init(store: store, caller: .command, owner: lease?.owner, environmentToken: lease?.token)
    }

    func run(_ words: String...) throws -> Result {
        try run(GestureMCPServer.catalog.command(["pair"] + words).arguments)
    }
}
