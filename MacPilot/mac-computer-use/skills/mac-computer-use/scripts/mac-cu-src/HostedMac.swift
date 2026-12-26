#if canImport(HubApproval)
import Foundation
import HubCatalog
import HubCore

/// A reader submits frames in order. AgentSession already owns its serial worker,
/// cancellation registry and independent tutor waits. Never add a serial reply wait here.
package struct MacReader: Sendable {
    package let receive: @Sendable (Data) throws -> Void
    package let end: @Sendable () -> Void
    /// Who holds the desktop when a foreground chain of this connection is open. `HostedMac.enter` takes it.
    package let sessionID: String
    /// Asks the person for an app, by name and bundle ID, with the consents that the Mac tools of this connection have.
    /// Only a new question or a broker lease waits for the Mac worker. Ask before entering any desktop turn.
    package let approve: @Sendable (String, String, @escaping @Sendable () -> Bool) throws -> Void
    /// Whether the Mac tools can do now what an entry needs, for this connection. Any thread may ask: it waits for no
    /// call and no queue, and asks nobody. `unknown` for what does not belong to the Mac tools.
    package let live: @Sendable ([Requirement]) -> LiveState
}

package struct HostedMac: Sendable {
    package let busy: @Sendable () -> Bool
    package let stop: @Sendable (@escaping @Sendable () -> Void) -> Void
    package let open: @Sendable (ClientConnection, ToolList, @escaping @Sendable () -> Void,
                                 @escaping @Sendable (Data) -> Void) -> MacReader?
    package let snapshot: @Sendable () -> MacAreaSnapshot
    package let releaseFocus: @Sendable (String) -> Void
    package let bringTutorFront: @Sendable () -> Void
    package let stopTutor: @Sendable () -> Void

    package init(_ config: MacConfiguration) throws {
        try self.init(config, engine: MacEngine())
    }

    init(_ config: MacConfiguration, engine: MacEngine) throws {
        let legacy = LegacyDaemonGuard(configuration: config)
        try legacy.start()
        let area = MacArea(configuration: config, engine: engine, closeFocus: releaseDesktopFocus)
        do { try area.start() } catch { legacy.stop(); throw error }
        busy = { area.hasSessions }
        snapshot = { area.snapshot() }
        releaseFocus = { id in
            area.releaseFocus(id)
            Self.stopBrowser(id)
        }
        bringTutorFront = { area.bringTutorFront() }
        stopTutor = { area.stopTutor() }
        stop = { done in area.stop { legacy.stop(); done() } }
        open = { client, list, closed, write in
            let identity = MacAgentIdentity(agent: client.identity.agentName, session: client.identity.sessionID,
                                            project: client.identity.project, pid: client.pid,
                                            processStart: ProcessLiveness.startTime(of: client.pid))
            guard let session = area.open(identity: identity, version: config.version, list: list == .new ? .new : .old,
                                          closed: closed, writer: { message in
                guard JSONSerialization.isValidJSONObject(message), let data = encodeJSON(message) else { closed(); return }
                write(data)
            }) else { return nil }
            return MacReader(receive: { data in
                guard let msg = parseJSONDict(data) else { throw CocoaError(.propertyListReadCorrupt) }
                area.handle(msg, for: session)
            }, end: { area.end(session) }, sessionID: session.activityID.uuidString, approve: { name, bundleID, isCancelled in
                try checkProtectedTarget(name: name, bundleID: bundleID)
                let keys = appApprovalKeys(name, bundleID)
                // Both snapshots use the same locks as approveApp. Never spend a remote lease here.
                let stored = !session.approvedApps.isDisjoint(with: keys) || !ReadEnvironment().allowed().isDisjoint(with: keys)
                if session.isDisconnected || isCancelled() { throw ToolError("Desktop input cancelled.", reason: .cancelled) }
                if stored { return }
                try session.runOnWorker(isCancelled: isCancelled) { try engine.ask(name, bundleID, $0) }
            }, live: { MacState(session, engine.probe).live($0) ?? .unknown })
        }
    }
}
#endif
