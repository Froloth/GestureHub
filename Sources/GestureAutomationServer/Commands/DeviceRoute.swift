/// The executable paths of the device command handlers. The catalog supplies the spelling and arguments.
/// A new path must have both a handler here and a catalog entry.
package enum DeviceRoute: String, CaseIterable {
    case list, devices, displays, caps, mcp, helper
    case boot, shutdown, restart, freeze, thaw, frozen, telemetry
    case saved, savedList = "saved list", save = "saved save", restore = "saved restore", delete = "saved delete"
    case serve, start = "serve start", status = "serve status", link = "serve link"
    case lease, leases = "lease list", acquire = "lease acquire", release = "lease release"
    case renew = "lease renew", leaseStatus = "lease status", sessions, queue, protect, unprotect, budget
    case handoff, requests = "handoff list", notices = "handoff notices", request = "handoff request"
    case decline = "handoff decline", give = "handoff release"
    case pool, members = "pool list", poolStatus = "pool status", up = "pool up", down = "pool down"
    case take = "pool take", giveBack = "pool release", prune = "pool prune"

    package enum Handler { case coordination, service, list, query, mcp, helper }

    package var handler: Handler {
        switch self {
        case .list, .devices: .list
        case .caps, .displays: .query
        case .mcp: .mcp
        case .helper: .helper
        case .boot, .shutdown, .restart, .freeze, .thaw, .frozen, .telemetry, .saved, .savedList, .save, .restore,
             .delete, .serve, .start, .status, .link: .service
        case .lease, .leases, .acquire, .release, .renew, .leaseStatus, .sessions, .queue, .protect, .unprotect,
             .budget, .handoff, .requests, .notices, .request, .decline, .give, .pool, .members, .poolStatus,
             .up, .down, .take, .giveBack, .prune: .coordination
        }
    }
}
