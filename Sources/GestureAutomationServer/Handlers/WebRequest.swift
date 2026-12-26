import HubCatalog
import GestureCore
import SimulatorCoordination

/// A request of the web hub. Its page and `gesturectl-remote` have names of their own, which the entries declare for the
/// list `.web`. The values are checked by the entries, before a device is opened.
enum WebRequest {
    static let served = ServedList(GestureMCPServer.catalog, on: .web)

    /// The actions of the page. All other names of the list are commands of the remote client.
    static let actions: Set<String> = ["tap", "drag", "pinch", "button", "rotate", "hinge", "type", "biometric"]
    static let commands = Set(served.names).subtracting(actions)

    /// Commands that also work on a simulator that is off.
    static let worksWhenOff: Set<String> = [
        "net_capture", "net_log", "net_mock_add", "net_mock_list", "net_mock_clear", "env", "fidelity"
    ]

    static let deviceCommands: Set<String> = [
        "telemetry", "frozen", "pairs", "saved_list", "saved_save", "saved_restore", "saved_delete",
        "pool_status", "pool_up", "pool_down", "pool_take", "pool_release"
    ]

    /// One routing field. The bridge marks a shell default only for the reads and pool operations
    /// where the server must check membership or the selected device before using it.
    struct Lease {
        let token: String
        let inherited: Bool
        var defaultUDID: String?

        func select(_ use: CommandLease.Use, target: String? = nil, store: LeaseStore) throws -> String? {
            try CommandLease.select(use, explicit: inherited ? nil : token, inherited: inherited ? token : nil,
                                    target: target, store: store)
        }
    }

    static func lease(_ request: [String: Any]) throws -> Lease? {
        guard let value = request["lease"] else { return nil }
        if let token = value as? String, !token.isEmpty { return Lease(token: token, inherited: false) }
        if let source = value as? [String: String], Set(source.keys).isSubset(of: ["default", "udid"]), let token = source["default"], !token.isEmpty {
            return Lease(token: token, inherited: true, defaultUDID: source["udid"])
        }
        throw GestureHubError("Give a lease token.")
    }

    static func read(_ name: String, _ request: [String: Any]) throws -> Arguments {
        var input = request
        if try lease(request) != nil { input.removeValue(forKey: "lease") }
        if let family = input["family"] as? String, case .choice(let choices) = DeviceEntries.family.type,
           let hit = choices.first(where: { choice in
               choice.old.contains { $0.lowercased() == family.lowercased() }
           }) { input["family"] = hit.name }
        input.removeValue(forKey: "cmd")
        if input["op"] as? String == name { input.removeValue(forKey: "op") }
        // A return by UDID is a parameter. A single-device route uses the UDID for routing only.
        if !deviceCommands.contains(name) || name == "saved_save" {
            input.removeValue(forKey: "udid")
        }
        return try served.check(name, input).arguments
    }
}
