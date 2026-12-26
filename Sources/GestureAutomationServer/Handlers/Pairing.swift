import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo

/// Both members are checked before the first mutating simctl invocation.
package struct Pairing {
    let store: LeaseStore
    let caller: SimulatorCaller
    let token: String?
    let owner: String?
    let environmentToken: String?
    var devices: () throws -> [SimulatorCommandLine.Device] = {
        try SimulatorHub().devices().map { .init($0) }
    }
    var list = SimulatorPairing.listPairs
    var create = SimulatorPairing.pair
    var unpair = SimulatorPairing.unpair
    var activate = SimulatorPairing.activate

    package init(store: LeaseStore, caller: SimulatorCaller, token: String? = nil,
                 owner: String? = nil, environmentToken: String? = nil) {
        self.store = store
        self.caller = caller
        self.token = token
        self.owner = owner
        self.environmentToken = environmentToken
    }

    package enum Result {
        case pairs([SimDevicePairInfo])
        case created(String, String, String)
        case unpaired(String)
        case activated(String)
    }

    /// One device given twice is refused whether it exists or not.
    package static func members(_ watch: String, _ phone: String) throws -> [String] {
        let ids = [watch.uppercased(), phone.uppercased()]
        guard !ids.contains(""), ids[0] != ids[1] else { throw GestureHubError("Expected separate Watch and phone UDIDs.") }
        return ids
    }

    private func change(_ watch: String, _ phone: String, cancel: CancellationFlag?,
                        perform: () throws -> Result) throws -> Result {
        let ids = try Self.members(watch, phone)
        var memberToken = token
        if token == nil, let environmentToken, let lease = try store.checkedLease(token: environmentToken),
           ids.contains(lease.udid) { memberToken = environmentToken }
        return try store.withAccess(caller, devices: ids, intent: .change, token: memberToken,
                                    cancel: cancel, pairOwner: owner) { _ in try perform() }
    }

    package func run(_ arguments: Arguments, cancel: CancellationFlag? = nil) throws -> Result {
        let op: String = try arguments.require("op")
        switch op {
        case "list": return .pairs(try list())
        case "create":
            let watchID: String = try arguments.require("watch_udid")
            let phoneID: String = try arguments.require("phone_udid")
            let known = try devices()
            let watch = try resolveSimulator(watchID, in: known, changing: true, caller: caller).udid
            let phone = try resolveSimulator(phoneID, in: known, changing: true, caller: caller).udid
            return try change(watch, phone, cancel: cancel) {
                .created(try create(watch, phone), watch, phone)
            }
        case "unpair", "activate":
            let id: String = try arguments.require("pair_udid")
            guard let pair = try list().first(where: { $0.pairUDID.caseInsensitiveCompare(id) == .orderedSame }) else {
                throw GestureHubError("Unknown pair ID. List the pairs first.")
            }
            return try change(pair.watchUDID, pair.phoneUDID, cancel: cancel) {
                if op == "unpair" {
                    try unpair(pair.pairUDID)
                    return .unpaired(id)
                }
                try activate(pair.pairUDID)
                return .activated(id)
            }
        default: throw GestureHubError("Unknown pair operation.")
        }
    }
}
