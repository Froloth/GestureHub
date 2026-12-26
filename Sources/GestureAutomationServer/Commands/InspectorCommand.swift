import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorTurbo
import WebInspectorKit

/// Discovery filters are hints. Only the resolved connection can authorize opening a page.
package struct InspectorCommand {
    let store: LeaseStore
    let token: String?
    let simulator: String?
    let inherited: Bool
    var paused: (String) -> Bool = { SimulatorFreezeManager.shared.isFrozen(udid: $0) }
    var wake: (String) throws -> Bool = { try !SimulatorFreezeManager.shared.thaw(udid: $0).frozen }

    package init(store: LeaseStore = .shared, token: String?, simulator: String?, inherited: Bool = false) {
        self.store = store
        self.token = token
        self.simulator = simulator
        self.inherited = inherited
    }

    package init(_ call: CommandCall, store: LeaseStore = .shared, environment: (String) -> String?,
                 resolve: (String, Bool) throws -> String) throws {
        let listing = call.entry.action == "list"
        let filter: String? = call.words.count > 1 ? try call.arguments.value("device") : nil
        let explicit: String? = try call.common.value("udid")
        guard explicit == nil || filter == nil else { throw GestureHubError("Choose --udid or --device.") }
        let written: String? = try call.common.value("lease")
        let lease = written ?? (listing ? nil : environment("GESTUREHUB_LEASE"))
        let wanted = explicit ?? (!listing && filter == nil && lease == nil ? environment("GESTUREHUB_UDID") : nil)
        self.store = store
        token = lease
        inherited = written == nil && lease != nil
        simulator = try wanted.map { try resolve($0, !listing) }
    }

    package func perform(_ action: WebInspectorAction, query: WebInspectorQuery,
                         backend: WebInspectorBackend = WebInspectorClient(), cancel: CancellationFlag? = nil) throws -> WebInspectorResult {
        var query = query
        if let simulator {
            guard query.device == nil else { throw GestureHubError("Choose --udid or --device, not both.") }
            query.device = simulator
        }
        // An explicit device may be a USB serial. Validate an inherited lease only for a simulator in that case.
        let simulatorOnly = simulator != nil || (token != nil && (!inherited || query.device == nil))
        if let token, simulatorOnly {
            guard let lease = try store.checkedLease(token: token) else { throw GestureHubError("Unknown --lease.") }
            if let simulator { try store.authorize(.command, udid: simulator, intent: .read, token: token) }
            if query.device == nil { query.device = lease.udid }
        }
        // A capture followed by body reads can outlast the initial command reserve.
        var keeper: LeaseKeeper?
        defer { keeper?.stop() }
        func keep(_ token: String) throws {
            guard keeper == nil else { return }
            _ = try store.renew(token: token, ttl: LeaseStore.commandReserve)
            keeper = LeaseKeeper(store: store, token: token, ttl: LeaseStore.commandReserve)
        }
        if let token, simulatorOnly { try keep(token) }
        func reserve(_ id: String, _ work: () throws -> Void) throws {
            if let simulator, simulator.caseInsensitiveCompare(id) != .orderedSame { throw GestureHubError("Wrong simulator.") }
            try store.withAccess(.command, devices: [id], intent: .operate, token: token, cancel: cancel) { held in
                if let lease = held.first { try keep(lease.token) }
                if paused(id), try !wake(id) { throw GestureHubError("Simulator \(id) is still paused. Use gesturectl thaw --udid \(id).") }
                try work()
            }
        }
        let filter = query.device
        let client = backend as? WebInspectorClient
        let usb = client?.includeUSBDevices
        if simulatorOnly { client?.includeUSBDevices = false }
        client?.cancelled = { cancel?.isCancelled == true }
        client?.prepareSimulator = { id in
            guard paused(id), token != nil || filter?.caseInsensitiveCompare(id) == .orderedSame else { return }
            try reserve(id) {}
        }
        defer {
            client?.prepareSimulator = nil
            client?.access = nil
            client?.cancelled = { false }
            if let usb { client?.includeUSBDevices = usb }
        }
        if case .listTargets = action { return try backend.perform(action, on: query, authorize: nil) }
        client?.access = { target, work in
            if target.connectionKind == .simulator { try reserve(target.connectionID, work) }
            else { try work() }
        }
        do {
            return try backend.perform(action, on: query) { target in
                switch target.connectionKind {
                case .simulator:
                    if client == nil { try reserve(target.connectionID) {} }
                case .device:
                    guard !simulatorOnly, filter?.caseInsensitiveCompare(target.connectionID) == .orderedSame else {
                        throw GestureHubError("For USB give the exact serial from webinspector list with --device, without --lease.")
                    }
                }
            }
        } catch {
            try cancel?.check()
            throw error
        }
    }
}
