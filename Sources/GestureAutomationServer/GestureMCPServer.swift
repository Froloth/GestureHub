import Foundation
import CoreGraphics
import Darwin
import GestureCore
import HubCatalog
import HubCore
import ImageIO
import PhysicalDeviceKit
import SimBridge
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo
import UniformTypeIdentifiers
import WebInspectorKit

/// GestureHub MCP server: line-delimited JSON-RPC 2.0 over stdio.
///
/// - `.new` (default) and `.simulator` (`--areas simulator`, the names before the catalog): 8 domain tools (`device`,
///   `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`), each multiplexed by `action`, and `help`. Object results come back as `structuredContent` plus a one-line text summary
///   (≤ 140 characters, never the JSON again); text-native results (AX tree, logs) come back as text only.
/// - `.legacy` (`gesturectl mcp --legacy-tools`): the original 41 tools, names and behavior unchanged, and `help`.
///
/// Each server represents one connection, including when several servers share a process.
/// Physical-device calls never run on the main thread (CoreDevice finishes its init on the main queue).
public final class GestureMCPServer: @unchecked Sendable {
    public let owner: String
    public let list: ToolList
    var legacyTools: Bool { list == .legacy }
    public let store: LeaseStore
    public let identity: AgentIdentity
    let sessions: SessionPresenceStore
    let handoffs: HandoffStore
    let budget: SimulatorBudgetInspector
    /// Devices the budget sees. nil: read them from the simulator hub. Tests inject a fixture so no host state leaks in.
    let budgetDevices: (() throws -> [SimulatorBudgetDevice])?

    public let connection: ClientConnection
    private let ownership: ConnectionLeases
    private let standalone: Bool
    /// The fixture server has no CoreSimulator inventory. Its controller factory can limit the known IDs.
    var afterAcquire: ((String) throws -> Void)?
    var fixtureDeviceExists: ((String) -> Bool)?
    var makePairing: (LeaseStore, SimulatorCaller) -> Pairing = { Pairing(store: $0, caller: $1) }
    private let controllerFactory: ((String) throws -> DeviceController)?
    package var snapshot: (DeviceController) throws -> SimulatorAXSnapshot = { try $0.axElements() }
    /// Sees each checked call after it has run, for the tests of the entries.
    var observe: ((Entry, Arguments) -> Void)?
    private let state = NSLock()
    private var closing = false
    var connected: Bool { state.withLock { !closing } }
    private let closed = DispatchGroup()
    private let workers = DispatchGroup()
    private let serial = NSLock()
    private var pending: [Data: CancellationFlag] = [:]
    // Accessed only by the worker holding serial. The reader cancels through pending.
    private var cancel: CancellationFlag?
    private var acquiredToken: String?
    private var waiting: CancellationFlag?
    private var hubStorage: SimulatorHub?
    private var controllers: [String: DeviceController] = [:]
    package var makeHelper: (@Sendable (String) throws -> any DeviceHelper)?
    private var helpers: [String: any DeviceHelper] = [:]
    private var executingHelper: String?
    private var leaseChanges: DispatchSourceFileSystemObject?
    private var keepers: [String: LeaseKeeper] = [:]
    private let write: ((Data) -> Void)?
    private let outputFailed = GestureMCPFlag()
    private let processStart: Double?
    private let startedAt = Date()
    private let presenceLock = NSLock()
    private var lastPresenceState: SessionActivityState = .idle
    private var recording = true
    package var recordsPresence: Bool {
        get { presenceLock.withLock { recording } }
        set { presenceLock.withLock { recording = newValue } }
    }
    private let heartbeat: Bool
    private(set) var heartbeatTimer: DispatchSourceTimer?

    // A connection owns its selection and target binding. The listener owns warm runners.
    private let physicalHost: PhysicalDeviceHost
    private let ownsPhysicalHost: Bool
    private var physicalBinding: UUID?
    private let runners: PhysicalRunnerProcesses
    private let physicalStop = DispatchGroup()
    private let physicalQueue = DispatchQueue(label: "gesturehub.mcp.physical")
    /// Bounds every `physical` call; a call that overran refuses the next ones until it returns.
    private let physicalGate: PhysicalCallGate
    private let physicalDevicectl: PhysicalDeviceManager.DeviceCtl?
    /// The one physical device this session allowed (`physical allow`). WebInspector device actions also check it.
    let physicalAllowance: PhysicalDeviceAllowanceStore
    private lazy var physical = PhysicalDeviceManager(allowance: physicalAllowance, devicectl: physicalDevicectl)
    var sensorCopies = SensorReplayStager.Backend.live
    var startXCTest: PhysicalDeviceHost.Launch = {
        try PhysicalXCTestSession.start(device: $0, manager: $1, target: $2, runners: $3)
    }
    let webInspector: WebInspectorBackend

    /// - Parameters:
    ///   - budget, budgetDevices: injected by tests; default to the live inspector and the simulator hub.
    ///   - webInspector: injected by tests; defaults to `WebInspectorClient()`.
    ///   - physicalAllowance: the session's physical-device allowlist (shared with the `physical` tool).
    ///   - physicalDevicectl, physicalCallLimit: injected by tests; default to the real devicectl and
    ///     `PhysicalCallGate.defaultLimit` seconds per `physical` call.
    public init(hub: SimulatorHub?, owner: String, list: ToolList = .new, store: LeaseStore = .shared,
                identity: AgentIdentity = .detectedFromEnvironment(), output: ((Data) -> Void)? = nil,
                budget: SimulatorBudgetInspector? = nil, budgetDevices: (() throws -> [SimulatorBudgetDevice])? = nil,
                webInspector: WebInspectorBackend? = nil,
                physicalAllowance: PhysicalDeviceAllowanceStore? = nil,
                physicalHost: PhysicalDeviceHost? = nil,
                physicalDevicectl: PhysicalDeviceManager.DeviceCtl? = nil,
                physicalCallLimit: Double = PhysicalCallGate.defaultLimit,
                connection: ClientConnection? = nil,
                heartbeat: Bool = true,
                runners: PhysicalRunnerProcesses = PhysicalRunnerProcesses(),
                controllerFactory: ((String) throws -> DeviceController)? = nil) {
        let client = connection ?? ClientConnection(pid: getpid(), identity: identity)
        self.standalone = connection == nil
        self.connection = client
        self.heartbeat = heartbeat
        self.runners = runners
        #if DEBUG
        // The isolated hosting checks exercise actual app, helper and resume paths with a synthetic inventory.
        let stateFolder = store.directory.deletingLastPathComponent()
        if controllerFactory == nil, stateFolder.lastPathComponent.hasPrefix("hub-3c-"),
           ["/tmp", "/private/tmp"].contains(stateFolder.deletingLastPathComponent().path) {
            let inventory = stateFolder.appendingPathComponent("3-hosted.json")
            let ids = (try? JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: inventory))) ?? []
            self.fixtureDeviceExists = { ids.contains($0) }
            self.controllerFactory = { _ in throw GestureHubError("No controller for a hosted fixture.") }
        } else {
            self.controllerFactory = controllerFactory
        }
        #else
        self.controllerFactory = controllerFactory
        #endif
        if self.controllerFactory != nil { self.isPaused = { _ in false } }
        self.ownership = ConnectionLeases(client: client, store: store)
        self.hubStorage = hub
        self.owner = owner
        self.list = list
        self.store = store
        self.identity = client.identity
        self.sessions = SessionPresenceStore(directory: store.directory)
        self.processStart = ProcessLiveness.startTime(of: client.pid)
        self.handoffs = HandoffStore(directory: store.directory, leases: store)
        var inspector = budget ?? SimulatorBudgetInspector(directory: store.directory)
        inspector.clientPID = client.pid
        self.budget = inspector
        self.budgetDevices = budgetDevices
        self.webInspector = webInspector ?? WebInspectorClient()
        self.ownsPhysicalHost = physicalHost == nil
        self.physicalHost = physicalHost ?? PhysicalDeviceHost(runners: runners)
        self.physicalAllowance = physicalAllowance ?? self.physicalHost.selection(name: owner, label: client.identity.label, pid: client.pid)
        self.physicalDevicectl = physicalDevicectl ?? physicalHost?.devicectl
        self.physicalGate = PhysicalCallGate(queue: physicalQueue, limit: physicalCallLimit)
        self.write = output
        if EngineEnvironment.shared.beforeSimulatorCommand == nil {
            SimulatorFreezeManager.installEngineHooks()
        }
    }

    var openHub: () throws -> SimulatorHub = { try SimulatorHub() }
    var installedRuntimes: () throws -> [SimRuntimeSummary] = DeviceLibrary.runtimes

    func hub() throws -> SimulatorHub {
        if let hubStorage { return hubStorage }
        let created = try openHub()
        hubStorage = created
        return created
    }

    // MARK: - Loop

    /// Reads requests from stdin until EOF. The read loop runs off the main thread while the main run loop keeps
    /// serving the main queue, so CoreDevice and AX work never deadlocks on it.
    public func run(autoLaunchApp: Bool = true) throws {
        signal(SIGPIPE, SIG_IGN)
        if autoLaunchApp { EngineEnvironment.shared.companionAppAutoLauncher?() }
        updatePresence(.idle)
        guard Thread.isMainThread else { readLoop(); return }
        let finished = GestureMCPFlag()
        Thread.detachNewThread { [self] in
            readLoop()
            finished.set()
        }
        let keepAlive = Timer(timeInterval: 3600, repeats: true) { _ in }
        RunLoop.main.add(keepAlive, forMode: .default)
        while !finished.isSet { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.2)) }
        keepAlive.invalidate()
    }

    // A serial proxy or child borrows exactly one live token. Only the parent owns its
    // registry marker and keeper, so closing this worker cannot release the lease.
    package var borrowedToken: String? {
        didSet { ownership.borrow(borrowedToken) }
    }

    func owns(_ lease: DeviceLease) -> Bool {
        if let borrowedToken {
            return lease.token == borrowedToken && lease.pid == connection.pid && lease.kind == .agent
        }
        if ownership.owns(lease) { return true }
        // Standalone embedders may also supply an unbound local lease directly.
        return standalone && lease.kind == .agent && lease.pid == connection.pid
            && lease.owner == owner && ownership.isUnbound(lease)
    }

    private func currentLeasedUDIDs() -> [String] {
        store.leases().filter(owns).map(\.udid)
    }

    func updatePresence(_ activity: SessionActivityState? = nil) {
        presenceLock.withLock {
            guard recording, !state.withLock({ closing }) else { return }
            if heartbeat && heartbeatTimer == nil {
                let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(2))
                timer.setEventHandler { [weak self] in self?.updatePresence() }
                timer.resume()
                heartbeatTimer = timer
            }
            if let activity { lastPresenceState = activity }
            var record = AgentSessionRecord(
                identity: identity, owner: owner, pid: connection.pid, processStart: processStart,
                startedAt: startedAt, lastSeenAt: Date(), state: lastPresenceState, leasedUDIDs: currentLeasedUDIDs()
            )
            record.connection = connection.id
            record.serverPID = getpid()
            record.serverStart = ProcessLiveness.startTime(of: getpid())
            sessions.update(record)
        }
    }

    @discardableResult
    public func resume(tokens: [String]) throws -> [DeviceLease] {
        var leases: [DeviceLease] = []
        let refused = try ownership.resume(tokens: Set(tokens)) { lease in
            try keep(lease, ttl: max(5, lease.expiresAt.timeIntervalSince(lease.renewedAt)))
            leases.append(lease)
        }
        // A busy marker can span several local calls. Report each refusal once,
        // preserving any notice queued by a metadata request until the next tool.
        let fresh = Set(refused.keys).subtracting(previousRefusals)
        previousRefusals = Set(refused.keys)
        resumeNotices += fresh.sorted().map { token in
            let udid = store.lease(token: token)?.udid
            let name = udid.flatMap { id in store.poolDevices().first { $0.udid == id }?.name }
            let device = [name, udid].compactMap { $0 }.joined(separator: " ")
            return "Could not resume simulator" + (device.isEmpty ? "" : " " + device) + ": " + (refused[token] ?? "") + "."
        }
        updatePresence(.idle)
        return leases
    }

    private var previousRefusals = Set<String>()
    private var resumeNotices: [String] = []

    // Only the idle serial worker transfers ownership. Keep the local server usable for rollback.
    package var mayYield: Bool { handoffBlock == nil }

    package var handoffBlock: LiveState? {
        if physicalGate.isStuck {
            return .unavailable(reason: "A physical device call is still stopping", cure: "Wait for it to finish.")
        }
        if physicalAllowance.allowedDevice != nil {
            return .unavailable(reason: "This session keeps its simulator calls because it has a physical allowance",
                                cure: "Call physical release on this connection, then try again.")
        }
        // A completed installation still has a process-local result to collect.
        if !DeviceLibraryTools.snapshots().isEmpty {
            return .unavailable(reason: "This session keeps its simulator calls because it has a library job",
                                cure: "Check library job_status or use library cancel_job, then start a new connection.")
        }
        let devices = state.withLock { Array(controllers.values) }
        guard devices.allSatisfy({ $0.unliftedInput.isEmpty }) else {
            return .unavailable(reason: "Simulator input is held", cure: "Release the held input and try again.")
        }
        return nil
    }

    package func yieldForHandoff() throws -> [String] {
        let tokens = heldTokens
        for token in tokens {
            closeController(token)
            if let lease = try store.checkedLease(token: token) {
                _ = try store.renew(token: token, ttl: max(15, lease.expiresAt.timeIntervalSince(lease.renewedAt)))
            }
        }
        state.withLock {
            keepers.values.forEach { $0.stop() }
            keepers.removeAll()
            leaseChanges?.cancel()
            leaseChanges = nil
        }
        SimulatorAXDeltaStore.shared.reset(client: connection.id.string)
        ownership.yieldMarkers()
        presenceLock.withLock {
            heartbeatTimer?.cancel()
            heartbeatTimer = nil
            recording = false
            sessions.remove(sessionID: connection.id.string, pid: connection.pid)
        }
        return tokens
    }

    // A missing host can leave both live and already released tokens in the last reply.
    // Keep the proof for another attempt while a live lease is still fenced.
    package func resumeLocally(tokens: [String]) throws -> Bool {
        try resume(tokens: tokens)
        for token in Set(tokens).subtracting(heldTokens) {
            if try store.checkedLease(token: token) != nil { return false }
        }
        return true
    }

    private func keep(_ lease: DeviceLease, ttl: TimeInterval) throws {
        try state.withLock {
            guard !closing else { throw CancellationError() }
            watchLeases()
            keepers[lease.token] = LeaseKeeper(store: store, token: lease.token, ttl: ttl)
        }
        _ = try? helper(for: lease.token)
    }

    // Called with state held. A registry replacement wakes only connections that
    // have leases. No timer polls idle helpers or unleased connections.
    private func watchLeases() {
        guard leaseChanges == nil else { return }
        let descriptor = open(store.directory.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: DispatchQueue(label: "hub.leaseChanges", qos: .userInitiated))
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in self?.discardLostLeases() }
        leaseChanges = source
        source.resume()
    }

    private func discardLostLeases() {
        let tokens = state.withLock { closing ? [] : Array(keepers.keys) }
        for token in tokens {
            do {
                guard try store.checkedLease(token: token) == nil else { continue }
            } catch { continue }
            closeController(token)
            dropLease(token: token)
        }
    }

    private func helper(for token: String) throws -> (any DeviceHelper)? {
        guard let makeHelper else { return nil }
        if let current = state.withLock({ helpers[token] }) { return current }
        let helper = try makeHelper(token)
        let accepted = state.withLock {
            guard !closing, keepers[token] != nil else { return false }
            helpers[token] = helper
            return true
        }
        guard accepted else { helper.end(force: true); throw CancellationError() }
        return helper
    }

    /// A call for the helper of its device: a checked action or device query.
    private func forwarded(_ name: String, arguments: [String: Any], id: Any,
                           params: [String: Any]) throws -> [String: Any]? {
        guard name != "webinspector", makeHelper != nil, let token = arguments["token"] as? String else { return nil }
        let action = name == "device" ? arguments["action"] as? String ?? "" : name
        if name == "device" || ["release_device", "acquire_device", "lease_status"].contains(name) {
            guard ["displays", "caps"].contains(action) else { return nil }
        }
        _ = try requireOwnLease(token: token)
        guard let worker = try helper(for: token) else { return nil }
        let request = Self.encode(["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": params])
        let cancellation = Self.encode(["method": "notifications/cancelled", "params": ["requestId": id]])
        let flag = cancel
        try state.withLock {
            guard !closing, helpers[token] != nil else { throw CancellationError() }
            executingHelper = token
        }
        defer { state.withLock { executingHelper = nil } }
        updatePresence(.busy(tool: name, action: arguments["action"] as? String ?? "", udid: store.lease(token: token)?.udid))
        defer { updatePresence(.idle) }
        do {
            let response = try worker.execute(request, cancellation: cancellation) { flag?.isCancelled == true }
            guard let reply = try JSONSerialization.jsonObject(with: response) as? [String: Any] else {
                throw GestureHubError("Bad helper reply")
            }
            return reply
        } catch {
            worker.end(force: true)
            _ = state.withLock { helpers.removeValue(forKey: token) }
            throw GestureHubError("unverifiable: device helper ended. The lease remains held.", code: "unconfirmed")
        }
    }

    public func closeConnection() { closeConnection(keepingLeases: false) }

    package func shutdown(until deadline: DispatchTime) {
        closeConnection(keepingLeases: true)
        _ = physicalStop.wait(timeout: deadline - .seconds(1))
        runners.terminateAll(grace: 0)
        // The stop queue still has to remove its session files after the runner exits.
        _ = physicalStop.wait(timeout: deadline)
    }

    package func closeConnection(keepingLeases: Bool) {
        let first = state.withLock {
            guard !closing else { return false }
            closing = true
            leaseChanges?.cancel()
            leaseChanges = nil
            closed.enter()
            waiting?.cancel()
            pending.values.forEach { $0.cancel() }
            return true
        }
        guard first else { closed.wait(); return }
        Self.deviceWrites.wakeWaiters()
        defer { closed.leave() }
        let deadline = DispatchTime.now() + (keepingLeases ? 2 : 5)
        let force = borrowedToken != nil || workers.wait(timeout: deadline) == .timedOut
        let children = state.withLock {
            defer { helpers.removeAll() }
            return helpers.map { ($0.value, force && $0.key == executingHelper) }
        }
        let ended = DispatchGroup()
        for (child, forceChild) in children {
            ended.enter()
            Thread.detachNewThread {
                child.end(force: forceChild)
                ended.leave()
            }
        }
        let devices = state.withLock {
            defer { controllers.removeAll() }
            return Array(controllers.values)
        }
        devices.forEach { $0.closeInput() }
        state.withLock {
            keepers.values.forEach { $0.stop() }
            keepers.removeAll()
        }
        // A cancelled worker may still be copying or shutting down after the connection's deadline.
        if borrowedToken == nil, force {
            ended.enter()
            workers.notify(queue: .global(qos: .userInitiated)) { ended.leave() }
        }
        // Hold markers until every child has either lifted its inputs or died.
        if !force && ended.wait(timeout: .now() + (keepingLeases ? 2.5 : 10)) == .success {
            if borrowedToken == nil { ownership.releaseAll(keepingLeases: keepingLeases) }
        } else if borrowedToken == nil {
            ended.notify(queue: .global(qos: .userInitiated)) { [ownership] in
                ownership.releaseAll(keepingLeases: keepingLeases)
            }
        }
        SimulatorAXDeltaStore.shared.reset(client: connection.id.string)
        runners.close()
        stopPhysicalSessions()
        if !keepingLeases {
            let limit = physicalStopLimit
            Thread.detachNewThread { [physicalStop, runners] in
                _ = physicalStop.wait(timeout: .now() + limit)
                runners.terminateAll()
            }
        }
        presenceLock.withLock {
            heartbeatTimer?.cancel()
            heartbeatTimer = nil
            if recording { sessions.remove(sessionID: connection.id.string, pid: connection.pid) }
        }
    }

    package var physicalStopLimit: Double { physicalGate.isStuck ? 0 : physicalGate.limit }

    /// Only process exit may terminate all runners. Shared servers drain their own queue.
    /// Return whether the workers finished before the exit deadline.
    @discardableResult
    package func finishForExit(runners: PhysicalRunnerProcesses? = nil) -> Bool {
        closeConnection()
        let start = DispatchTime.now()
        let timedOut = physicalStop.wait(timeout: start + physicalStopLimit) == .timedOut
        if timedOut || runners == nil { (runners ?? self.runners).terminateAll() }
        return workers.wait(timeout: start + physicalGate.limit) == .success
    }

    private var hasReader: Bool {
        if write != nil { return true }
        if outputFailed.isSet { return false }
        var fd = pollfd(fd: STDOUT_FILENO, events: Int16(POLLOUT), revents: 0)
        if poll(&fd, 1, 0) < 0 { return errno == EINTR }
        return fd.revents & Int16(POLLHUP | POLLERR) == 0
    }

    private func readLoop() {
        defer { finishForExit() }
        let queue = DispatchQueue(label: "gesturehub.mcp.stdio")
        func submit(_ data: Data) {
            guard !data.allSatisfy({ $0 == 32 || $0 == 9 || $0 == 13 }) else { return }
            let utf8 = Data(String(decoding: data, as: UTF8.self).utf8)
            guard let message = try? JSONSerialization.jsonObject(with: utf8) as? [String: Any] else {
                queue.async(group: workers) { [self] in
                    send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                }
                return
            }
            if let work = prepare(message) {
                queue.async(group: workers) { [self] in
                    if let response = work() { send(response) }
                }
            }
        }

        // A failed output must also end a connection blocked on a partial input line.
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 8192), line = Data()
        while hasReader {
            let ready = poll(&input, 1, 250)
            if ready < 0 && errno != EINTR { return }
            if ready <= 0 { continue }
            let count = buffer.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { return }
            if count == 0 { break }
            var chunk = buffer.prefix(count)
            while let newline = chunk.firstIndex(of: 10) {
                line.append(contentsOf: chunk[..<newline])
                submit(line)
                line.removeAll(keepingCapacity: true)
                chunk = chunk[(newline + 1)...]
            }
            line.append(contentsOf: chunk)
        }
        guard hasReader else { return }
        submit(line)
        // EOF ends the request stream. A pipe may still be reading all its replies.
        while hasReader && workers.wait(timeout: .now() + .milliseconds(50)) == .timedOut {}
    }

    private func send(_ object: [String: Any]) {
        var data = Self.encode(object)
        data.append(0x0A)
        if let write { write(data); return }
        do { try FileHandle.standardOutput.write(contentsOf: data) }
        catch { outputFailed.set() }
    }

    /// Handles one JSON-RPC message. Returns nil for notifications (no `id`), e.g. `notifications/initialized`
    /// and `notifications/cancelled`.
    public func handleRequest(_ message: [String: Any]) -> [String: Any]? {
        prepare(message)?()
    }

    package var heldTokens: [String] {
        state.withLock { Array(keepers.keys) }
    }

    package func prepareFrame(_ data: Data) throws -> (@Sendable () -> Data?)? {
        guard let message = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let work = prepare(message) else { return nil }
        return { work().map(Self.encode) }
    }

    // Register before enqueueing, so a cancellation on the next line also reaches queued calls.
    private func prepare(_ message: [String: Any]) -> (() -> [String: Any]?)? {
        let method = message["method"] as? String ?? ""
        let params = message["params"] as? [String: Any] ?? [:]
        if method == "notifications/cancelled", let id = params["requestId"] {
            state.withLock { pending[Self.encode(id)]?.cancel() }
            Self.deviceWrites.wakeWaiters()
            return nil
        }
        guard !method.hasPrefix("notifications/"), let id = message["id"], !(id is NSNull) else { return nil }
        let key = Self.encode(id), flag = CancellationFlag()
        let refusal: String? = state.withLock {
            if closing { return "Connection is closing" }
            if pending[key] != nil { return "Request ID is already in use" }
            pending[key] = flag
            workers.enter()
            return nil
        }
        if let refusal {
            return { ["jsonrpc": "2.0", "id": id, "error": ["code": -32600, "message": refusal]] }
        }
        return { [self] in
            defer { workers.leave() }
            return serial.withLock {
                cancel = flag
                defer { cancel = nil; acquiredToken = nil }
                var response = respond(method: method, id: id, params: params)
                if method == "tools/call", !resumeNotices.isEmpty,
                   var result = response["result"] as? [String: Any], var content = result["content"] as? [[String: Any]] {
                    content.append(["type": "text", "text": resumeNotices.joined(separator: "\n")])
                    result["content"] = content
                    response["result"] = result
                    resumeNotices.removeAll()
                }
                // Stop accepting cancellation before committing delivery of the token.
                let cancelled = state.withLock {
                    pending.removeValue(forKey: key)
                    return flag.isCancelled
                }
                if cancelled, let token = acquiredToken {
                    _ = try? release(token)
                    updatePresence(.idle)
                    return toolError(CancellationError(), id: id)
                }
                return response
            }
        }
    }

    private func respond(method: String, id: Any, params: [String: Any]) -> [String: Any] {
        func result(_ r: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": r] }
        switch method {
        case "initialize":
            updatePresence(.idle)
            return result([
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": ["listChanged": list == .new]]
                    .merging(list == .new ? ["experimental": ProgramContract.capability] : [:]) { $1 },
                "serverInfo": ["name": "gesturehub", "version": legacyTools ? "1.0" : "2.0"],
                "instructions": Self.instructions(on: list),
            ])
        case "ping":
            return result([:])
        case "tools/list":
            return result(["tools": Self.tools(on: list)])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            var checked: CheckedCall?
            do {
                if name == "help" {
                    let answer = Output.text(try help(arguments))
                    return result((legacyTools ? answer : withWaiters(answer)).payload)
                }
                let call = try check(name, arguments, isForwarded: name != "webinspector" && makeHelper != nil && arguments["token"] is String, cancel: cancel)
                checked = call
                if cancel?.isCancelled != true,
                   let response = try forwarded(name, arguments: arguments, id: id,
                                                params: params) { return response }
                let output = legacyTools ? try run(call, cancel: cancel) : try self.call(name, arguments, call)
                // Keep the result when cancellation raced an irreversible change, a running installation or an input to a device or page.
                if cancel?.isCancelled == true, !PhysicalAction.completedChange(call), try !InspectorAction.completedChange(call),
                   try !LibraryAction.completedChange(call) {
                    throw CancellationError()
                }
                let omit = legacyTools || (list == .simulator && ["device", "library", "webinspector", "physical"].contains(name))
                return result((omit ? output : withWaiters(output)).payload)
            } catch {
                return toolError(error, id: id, entry: checked?.entry)
            }
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    /// On the new list every error ends with the `help` call that explains it. Wrong input has it already.
    /// It also has a name there for programs, so that they do not read the sentence.
    private func toolError(_ error: Error, id: Any, entry: Entry? = nil) -> [String: Any] {
        let prefix = legacyTools ? "오류: " : "Error: "
        let ending = entry.flatMap { list == .new && !(error is InputError) ? "\n" + $0.helpCall : nil } ?? ""
        let text = prefix + error.localizedDescription + ending
        var result: [String: Any] = ["content": [["type": "text", "text": text]], "isError": true]
        if list == .new { result["structuredContent"] = ProgramContract.error(Self.code(of: error), text) }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    /// The names of `docs/INTEGRATION.md`. Never rename one.
    package static func code(of error: Error) -> String {
        switch error {
        case is InputError: "invalid_arguments"
        case is CancellationError: "cancelled"
        case let error as PhysicalDeviceError: error.code
        case let error as PhysicalXCTestError: error.code
        case let error as LeaseError: error.code
        case let error as WebInspectorError: error.isUnconfirmed ? "unconfirmed" : "failed"
        case let error as GestureHubError: error.code ?? "failed"
        default: "failed"
        }
    }

    // MARK: - Encoding

    /// Compact JSON: sorted keys, unescaped slashes, no pretty printing.
    public static func encode(_ object: Any) -> Data {
        // Foundation can raise an exception for a non-JSON object. Wrapping also validates scalar request IDs.
        guard JSONSerialization.isValidJSONObject([object]) else { return Data("null".utf8) }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data("null".utf8)
    }

    public static func compactJSON(_ object: Any) -> String { String(decoding: encode(object), as: UTF8.self) }

    /// Longest summary line returned next to `structuredContent`.
    public static let summaryLimit = 140

    /// One-line summary of a structured result: identifying fields first, then the rest by key. Arrays become counts
    /// (`devices=17`), scalars `key=value` (long strings shortened), nested objects and nulls are left to `structuredContent`.
    public static func summarize(_ object: [String: Any]) -> String {
        let priority = ["token", "udid", "id", "identifier", "name", "action", "state", "status", "source", "revision"]
        let keys = priority.filter { object[$0] != nil } + object.keys.filter { !priority.contains($0) }.sorted()
        var parts: [String] = []
        for key in keys {
            guard let value = object[key] else { continue }
            switch value {
            case let list as [Any]: parts.append("\(key)=\(list.count)")
            case let n as NSNumber:
                parts.append("\(key)=\(CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue)")
            case let text as String:
                let flat = text.replacingOccurrences(of: "\n", with: " ")
                parts.append("\(key)=\(flat.count > 48 ? flat.prefix(47) + "…" : flat)")
            default: continue // dictionaries, NSNull
            }
        }
        return clip(parts.isEmpty ? "ok: see structuredContent" : parts.joined(separator: ", "))
    }

    /// One line, at most `summaryLimit` characters; cuts at a field boundary when it can.
    static func clip(_ text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        guard line.count > summaryLimit else { return line }
        var head = String(line.prefix(summaryLimit - 1))
        if let comma = head.range(of: ", ", options: .backwards), head.distance(from: head.startIndex, to: comma.lowerBound) > summaryLimit / 2 {
            head = String(head[..<comma.lowerBound])
        }
        return head + "…"
    }

    /// Encodable value → JSONSerialization object (dates as ISO 8601).
    public static func physicalListing(_ device: PhysicalDeviceInfo) -> [String: Any] {
        var result = plain(device) as? [String: Any] ?? [:]
        result["connection_problem"] = device.connectionProblem as Any? ?? NSNull()
        return result
    }

    public static func jsonObject<T: Encodable>(_ value: T) -> Any { plain(value) }

    static func plain<T: Encodable>(_ value: T) -> Any {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value),
              let object = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return NSNull() }
        return object
    }

    /// One tool result. `data` becomes `structuredContent`; text is a one-line summary of it or a plain message.
    struct Output {
        var content: [[String: Any]]
        var data: [String: Any]?

        static func text(_ s: String) -> Output { Output(content: [["type": "text", "text": s]], data: nil) }
        static func object(_ d: [String: Any], summary: String? = nil) -> Output {
            Output(content: [["type": "text", "text": GestureMCPServer.clip(summary ?? GestureMCPServer.summarize(d))]], data: d)
        }
        static func image(_ data: Data, mime: String, note: String) -> Output {
            Output(content: [["type": "image", "data": data.base64EncodedString(), "mimeType": mime], ["type": "text", "text": note]], data: nil)
        }

        var payload: [String: Any] {
            var p: [String: Any] = ["content": content, "isError": false]
            if let data { p["structuredContent"] = data }
            return p
        }

        mutating func appendText(_ extra: String) {
            if let i = content.lastIndex(where: { $0["type"] as? String == "text" }), let t = content[i]["text"] as? String {
                content[i]["text"] = t + "\n" + extra
            } else {
                content.append(["type": "text", "text": extra])
            }
        }
    }

    // MARK: - Tool definitions

    public static let instructions = """
    GestureHub drives Xcode simulators (iPhone, iPad, Watch, TV, Vision Pro) and allowed physical devices.
    1) device list → device acquire (udid or name/runtime/family; boot, create) → token. 2) Pass token to gesture/input/inspect/app.
    3) device release when done. Coordinates: x,y are 0-1 fractions of the portrait screen, also after rotation, origin top-left
    (physical: points).
    gesture/input/inspect/app need the token. Prefer inspect describe (AX tree, changes on repeat) or describe:true on
    gesture/input/app launch|open_url/ax_action (appends the AX delta) over screenshots; screenshots are 1x JPEG.
    Protected devices cannot be leased; busy ones wait wait_seconds. Ask a holder with device handoff_request; never force.
    Use device sessions to inspect active agents and queues; finish or release promptly when a Handoff: or Queue: line appears.
    library needs no lease. physical needs allow on each connection. The app keeps approval until revoke, and XCTest across release.
    """

    static let legacyInstructions = """
    GestureHub는 Xcode 시뮬레이터(iPhone, iPad, Apple Watch, Apple TV, Apple Vision Pro)를 조작한다.
    여러 에이전트가 같은 기기를 동시에 조작하지 않도록 임대(lease)를 쓴다.
    1) list_devices로 기기와 사용 상태를 본다. 2) acquire_device로 기기를 빌려 token을 받는다
    (udid 대신 name/runtime/family 조건을 주면 빈 기기를 고르고, boot=true면 꺼진 기기를 켜고, create=true면 새로 만든다).
    3) 조작 도구에 token을 준다. 좌표는 세로 화면 대비 0~1 비율이다(왼쪽 위가 0,0, 기기를 돌려도 같다). 4) 끝나면 release_device.
    보호 기기는 빌릴 수 없다. 다른 에이전트가 쓰는 기기는 wait_seconds만큼 차례를 기다린다.
    맞는 기기가 없으면 list_device_types·create_device로 새로 만들고, 런타임이 없으면 list_runtimes(available=true)·install_runtime으로 받는다(임대 필요 없음).
    """


    private static let s: [String: Any] = ["type": "string"]
    private static let n: [String: Any] = ["type": "number"]
    private static let i: [String: Any] = ["type": "integer"]
    private static let b: [String: Any] = ["type": "boolean"]
    private static func e(_ values: [String]) -> [String: Any] { ["type": "string", "enum": values] }
    private static func tool(_ name: String, _ description: String, _ props: [String: [String: Any]], _ required: [String] = []) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": ["type": "object", "properties": props, "required": required]]
    }

    static let deviceActions = ["list", "acquire", "release", "lease_status", "sessions", "budget", "handoff_request", "handoff_decline",
                                "handoff_release", "notices", "displays", "caps", "freeze", "thaw", "frozen", "telemetry", "saved", "pool"]
    static let gestureActions = ["tap", "long_press", "drag", "swipe", "pinch", "rotate", "edge_swipe", "touch",
                                 "vision_tap", "vision_drag", "vision_zoom", "vision_hover", "vision_camera"]
    static let inputActions = ["button", "control", "type", "keyboard_status", "hardware_keyboard", "toggle_keyboard",
                               "input_language", "add_keyboard", "orientation", "shake", "biometric", "pointer", "trackpad"]
    static let inspectActions = ["screenshot", "describe", "wait", "ax_action", "logs", "ocr", "audit", "ps", "profile", "benchmark", "compare"]
    static let appActions = ["launch", "terminate", "install", "open_url", "location", "push", "privacy", "status_bar", "ui_get",
                             "ui_appearance", "ui_content_size", "ui_contrast", "photos", "scenario", "sensor_replay",
                             "net", "app_cache", "env", "fidelity"]
    static let libraryActions = ["runtimes", "device_types", "create_device", "install_runtime", "job_status", "cancel_job",
                                 "catalog", "update_catalog", "pair"]
    static let webActions = ["list", "eval", "navigate", "reload", "screenshot", "console", "network", "cookies"]
    static let physicalActions = ["list", "allow", "release", "screenshot", "tap", "swipe", "button", "type", "sensor_replay",
                                  "xctest_start", "xctest_status", "xctest_ping", "xctest_activate", "xctest_describe",
                                  "xctest_wait", "xctest_tap", "xctest_swipe", "xctest_type", "xctest_stop"]

    static var v2ToolDefinitions: [[String: Any]] {
        let obj: [String: Any] = ["type": "object"]
        return [
            tool("device", "Leases, freeze/thaw, telemetry, saved(op), pool(op).",
                 ["action": e(deviceActions), "op": s, "token": s, "udid": s, "name": s, "runtime": s, "family": s, "boot": b, "create": b,
                  "wait_seconds": n, "ttl_seconds": n, "note": s, "request_id": s, "to": s, "count": i],
                 ["action"]),
            tool("gesture", "Touch (x,y: 0-1 of the portrait screen, top-left). tap|long_press|drag|swipe|pinch|rotate|edge_swipe|touch; vision_*; describe:true.",
                 ["action": e(gestureActions), "token": s, "x": n, "y": n, "x2": n, "y2": n, "fingers": i, "taps": i, "seconds": n,
                  "direction": e(["up", "down", "left", "right"]), "distance": n, "from": n, "to": n, "degrees": n,
                  "edge": e(["top", "bottom", "left", "right"]), "phase": e(["began", "moved", "ended"]),
                  "points": ["type": "array", "items": ["type": "object", "properties": ["x": n, "y": n], "required": ["x", "y"]]],
                  "target": obj, "scale": n, "scroll": b, "op": e(["show", "reset", "set", "move", "turn", "orbit"]), "z": n, "pitch": n,
                  "describe": b],
                 ["action", "token"]),
            tool("input", "button, control, biometric, pointer, trackpad, type, keyboard, orientation.",
                 ["action": e(inputActions), "token": s, "button": e(HardwareButton.allCases.map(\.rawValue)), "hold": n,
                  "control": e(["hinge", "crown", "crown_press", "side_button", "action_button", "camera_control", "remote", "double_tap", "wrist_flick"]),
                  "value": n, "posture": e(HingePosture.allCases.map(\.rawValue)), "remote": e(RemoteButton.allCases.map(\.rawValue)),
                  "text": s, "mode": s, "connected": b, "language": s, "keyboard": s,
                  "orientation": e(DeviceOrientation.allCases.map(\.rawValue)), "x": n, "y": n, "dx": n, "dy": n, "describe": b],
                 ["action", "token"]),
            tool("inspect", "screenshot(guides,dual), describe(full,ocr), ocr, audit, ps, profile, benchmark, compare, wait, ax_action, logs.",
                 ["action": e(inspectActions), "token": s, "format": s, "max_size": n, "quality": n, "guides": b, "dual": b, "ocr": b,
                  "grid_step": n, "full": b, "target": obj, "seconds": n, "ax": e(SimulatorAXAction.allCases.map(\.rawValue)),
                  "describe": b, "bundle_id": s, "filter": s, "path": s, "tolerance": n, "console": b, "debug": b],
                 ["action", "token"]),
            tool("app", "launch|terminate|install|open_url|location|push|privacy|status_bar|ui_*|photos|scenario|sensor_replay|net(op)|app_cache(op)|env|fidelity.",
                 ["action": e(appActions), "op": s, "token": s, "bundle_id": s, "path": s, "url": s, "latitude": n, "longitude": n, "payload": s,
                  "service": s, "grant": b, "enabled": b, "status": i, "fail": s,
                  "mode": s, "size": e(ContentSize.allCases.map(\.rawValue)),
                  "paths": ["type": "array", "items": s], "timeline": s, "describe": b],
                 ["action", "token"]),
            tool("library", "No lease: runtimes, device_types, create_device, install_runtime, job_status, cancel_job, catalog, update_catalog, pair(op).",
                 ["action": e(libraryActions), "op": s, "available": b, "include_beta": b, "family": s, "runtime": s, "name": s, "device_type": s,
                  "boot": b, "platform": e(SimPlatform.allCases.map(\.rawValue)), "build": s, "dry_run": b, "job_id": s, "udid": s],
                 ["action"]),
            tool("webinspector", "WKWebView inspector: list, eval, navigate, reload, screenshot, console, network, cookies.",
                 ["action": e(webActions), "token": s, "device": s, "app": s, "page": s, "code": s, "await": b, "url": s, "seconds": n, "reload": b,
                  "headers": b, "bodies": b, "name": s, "values": b],
                 ["action"]),
            tool("physical", "Allow UUID. Release keeps XCTest 24h. Start switches apps.",
                 ["action": e(physicalActions), "device": s, "revoke": b, "x": n, "y": n, "x2": n, "y2": n, "seconds": n, "max_size": n,
                  "button": e(PhysicalButton.allCases.map(\.rawValue)), "text": s, "bundle_id": s, "timeline": s,
                  "identifier": s, "label": s],
                 ["action"]),
        ]
    }

    // MARK: - Argument helpers

    static func double(_ args: [String: Any], _ key: String) -> Double? {
        guard let raw = args[key] else { return nil }
        let value: Double?
        if let n = raw as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            value = n.doubleValue
        } else if let s = raw as? String {
            value = Double(s)
        } else {
            value = nil
        }
        guard let value, value.isFinite else { return nil }
        return value
    }

    static func int(_ args: [String: Any], _ key: String, min lo: Int = Int.min, max hi: Int = Int.max) -> Int? {
        guard let d = double(args, key) else { return nil }
        let rounded = d.rounded(.towardZero)
        guard rounded >= Double(Int.min), rounded <= Double(Int.max).nextDown else { return nil }
        return Swift.min(hi, Swift.max(lo, Int(rounded)))
    }

    static func string(_ args: [String: Any], _ key: String) throws -> String {
        guard let v = args[key] as? String, !v.isEmpty else { throw GestureHubError("\(key) is required") }
        return v
    }

    static func optionalString(_ args: [String: Any], _ key: String) -> String? {
        (args[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func bool(_ args: [String: Any], _ key: String) -> Bool? {
        if let v = args[key] as? Bool { return v }
        if let v = args[key] as? NSNumber { return v.boolValue }
        if let v = args[key] as? String { return ["true", "1", "yes", "on"].contains(v.lowercased()) }
        return nil
    }

    // MARK: - Simulator lease helpers

    private func requireOwnLease(token: String) throws -> DeviceLease {
        guard let lease = try store.checkedLease(token: token) else {
            if state.withLock({ keepers[token] != nil }) {
                closeController(token)
                dropLease(token: token)
            }
            throw LeaseError.unknownToken(token)
        }
        try checkOwnership(lease)
        return lease
    }

    private func checkOwnership(_ lease: DeviceLease) throws {
        // A leaked token from another session must not drive or release this session's devices.
        guard owns(lease) else {
            throw GestureHubError(legacyTools ? "이 token은 다른 세션의 임대입니다. acquire_device로 직접 빌리세요" : "This token belongs to another session; acquire your own")
        }
    }

    var simulatorCaller: SimulatorCaller { .mcp(legacy: legacyTools, owns: owns) }

    var isPaused: (String) -> Bool = { SimulatorFreezeManager.shared.isFrozen(udid: $0) }
    var resumeSimulator: (String) throws -> Bool = { try !SimulatorFreezeManager.shared.thaw(udid: $0).frozen }

    func wakeIfPaused(_ id: String) throws {
        if isPaused(id), try !resumeSimulator(id) {
            let cure = legacyTools ? "Ask the person to resume it." : "Use device thaw with your token."
            throw GestureHubError("Simulator \(id) is still paused. " + cure)
        }
    }

    private func controller(_ args: [String: Any], finishing: Bool = false) throws -> (DeviceController, GestureRunner) {
        guard let token = args["token"] as? String, !token.isEmpty else {
            throw GestureHubError(legacyTools ? "token이 필요합니다. acquire_device로 먼저 기기를 빌리세요" : "token is required: device acquire first")
        }
        if cancel?.isCancelled == true { throw CancellationError() }
        let lease = try requireOwnLease(token: token)
        try store.authorize(simulatorCaller, udid: lease.udid, intent: finishing ? .finish : .operate, token: token)
        try store.validate(token: token, udid: lease.udid, extend: 900)
        if !finishing { try wakeIfPaused(lease.udid) }
        if let c = state.withLock({ controllers[token] }), c.isConnected { return (c, GestureRunner(controller: c)) }
        closeController(token)
        let c = try controllerFactory?(lease.udid) ?? hub().controller(udid: lease.udid)
        let accepted = state.withLock {
            guard !closing, cancel?.isCancelled != true,
                  standalone || borrowedToken != nil || keepers[token] != nil else { return false }
            controllers[token] = c
            return true
        }
        guard accepted else { c.closeInput(); throw CancellationError() }
        if c.isFoldable { c.followLitDisplay() }
        return (c, GestureRunner(controller: c))
    }

    /// The device of a checked call.
    func device(token: String, finishing: Bool = false) throws -> DeviceController {
        try controller(["token": token], finishing: finishing).0
    }

    /// The families of these devices, as far as this connection has the device list.
    func heldFamilies(_ udids: [String]) -> Set<String> {
        let devices = hubStorage?.devices().filter { udids.contains($0.udid.uppercased()) } ?? []
        return Set(devices.map { DeviceFamily(device: $0).label })
    }

    func discardSnapshotController(_ id: String) {
        if let lease = store.lease(for: id), owns(lease) { closeController(lease.token) }
    }

    func closeController(_ token: String) {
        if let child = state.withLock({ helpers[token] }) {
            child.end(force: false)
            _ = state.withLock { helpers.removeValue(forKey: token) }
        }
        // Keep it reachable by closeConnection until the last lift is complete.
        state.withLock { controllers[token] }?.closeInput()
        _ = state.withLock { controllers.removeValue(forKey: token) }
    }

    private func requireSimulator(_ udid: String) throws {
        let exists = try controllerFactory == nil ? hub().devices().contains(where: { $0.udid.uppercased() == udid })
            : fixtureDeviceExists?(udid) ?? true
        if !exists {
            throw GestureHubError("No simulator with this UDID. " + (legacyTools ? "Use list_devices." : "Use device list."))
        }
    }

    private func acquire(_ args: Arguments) throws -> DeviceLease {
        state.withLock { waiting = cancel }
        defer { state.withLock { waiting = nil } }
        if cancel?.isCancelled == true { throw CancellationError() }
        if controllerFactory == nil { _ = try hub() }
        let ttl: Double = try args.require("ttl_seconds"), wait: Double = try args.require("wait_seconds")
        var request = LeaseStore.Request(udid: "", owner: owner, purpose: try args.value("purpose"), kind: .agent,
                                         ttl: ttl, pid: connection.pid, wait: wait,
                                         identity: legacyTools ? nil : identity)
        request.ownership = ownership
        let boot: Bool = try args.require("boot"), create: Bool = try args.require("create")
        let lease: DeviceLease
        if let udid = try args.value("udid", as: String.self)?.uppercased() {
            try requireSimulator(udid)
            request.udid = udid
            lease = try store.acquire(request, cancel: cancel, onWait: { [weak self] pos in
                self?.updatePresence(.waitingDevice(udid: udid, position: pos, purpose: request.purpose))
            })
            if boot {
                do {
                    if cancel?.isCancelled == true { throw CancellationError() }
                    let hub = try hub()
                    if hub.devices().first(where: { $0.udid.uppercased() == udid })?.isBooted == false {
                        try budget.checkCanBoot(devices: hub.devices().map(SimulatorBudgetDevice.init), store: store, excludingUDID: udid)
                        if cancel?.isCancelled == true { throw CancellationError() }
                        try DevicePool.boot(udid: udid, cancel: cancel)
                    }
                } catch {
                    if !state.withLock({ keepers[lease.token] != nil }) {
                        _ = try? release(lease.token)
                    }
                    throw error
                }
            }
        } else {
            let query = try query(args)
            lease = try DevicePool.acquire(hub: hub(), store: store, query: query, template: request,
                                           options: .init(boot: boot, create: create),
                                           cancel: cancel, onWaitBudget: { [weak self] pos in
                                               self?.updatePresence(.waitingBudget(position: pos, purpose: request.purpose))
                                           })
        }
        // A repeated acquisition renews a token the caller already has. Only roll back a new lease.
        acquiredToken = state.withLock { keepers[lease.token] == nil ? lease.token : nil }
        do {
            try cancel?.check()
            try keep(lease, ttl: request.ttl)
            try afterAcquire?(lease.udid)
            try store.authorize(simulatorCaller, udid: lease.udid, intent: .operate, token: lease.token)
            try wakeIfPaused(lease.udid)
        } catch {
            if let token = acquiredToken { _ = try? release(token); acquiredToken = nil }
            throw error
        }
        return lease
    }

    private func dropLease(token: String) {
        state.withLock {
            keepers.removeValue(forKey: token)?.stop()
            if keepers.isEmpty {
                leaseChanges?.cancel()
                leaseChanges = nil
            }
        }
        ownership.forget(token)
    }

    private func release(_ token: String) throws -> DeviceLease? {
        guard let lease = try store.checkedLease(token: token) else {
            closeController(token)
            dropLease(token: token)
            return nil
        }
        try checkOwnership(lease)
        closeController(token)
        let released = try store.release(token: token)
        dropLease(token: token)
        return released
    }

    private func query(_ args: Arguments) throws -> DeviceQuery {
        var query = try DeviceQuery(name: args.value("name"), runtime: args.value("runtime"), family: args.value("family"))
        if list == .new, let runtime = query.runtime {
            let installed = try installedRuntimes()
            guard let hit = DeviceLibrary.resolveRuntime(runtime, in: installed),
                  hit.identifier == runtime || hit.name.caseInsensitiveCompare(runtime) == .orderedSame || SimPlatform(name: runtime) != nil else {
                throw GestureHubError("Unknown installed runtime. Use library runtimes for a full name or identifier.")
            }
            query.runtimeIdentifier = hit.identifier
        }
        return query
    }

    private func devicesJSON(_ args: Arguments) throws -> [[String: Any]] {
        let query = try query(args)
        let leases = Dictionary(store.leases().map { ($0.udid, $0) }, uniquingKeysWith: { a, _ in a })
        let queues = store.allQueues()
        let protected = Set(store.protections().map(\.udid))
        return try hub().devices().filter(query.matches).map { d -> [String: Any] in
            var item: [String: Any] = ["udid": d.udid, "name": d.name, "runtime": d.runtimeName, "state": d.stateName,
                                       "family": DeviceFamily(device: d).label, "protected": protected.contains(d.udid.uppercased())]
            if let lease = leases[d.udid.uppercased()] {
                item["in_use_by"] = lease.identity?.label ?? lease.owner
                item["mine"] = owns(lease)
                if let p = lease.purpose { item["purpose"] = p }
            }
            let waiters = queues[d.udid.uppercased()] ?? []
            item["waiting_count"] = waiters.count
            if !waiters.isEmpty { item["queue"] = waiters.map(Self.queueEntryJSON) }
            return item
        }
    }

    func queueWaitersForMyLeases() -> [LeaseQueueEntry] {
        let myUDIDs = Set(currentLeasedUDIDs())
        guard !myUDIDs.isEmpty else { return [] }
        let queues = store.allQueues()
        return myUDIDs.sorted().flatMap { udid in
            (queues[udid] ?? []).filter { $0.connection != connection.id }
        }
    }

    /// Handoff notices addressed to this session (as holder or requester).
    func notices() -> [HandoffNotice] {
        var seen = Set<String>()
        var queries: [String] = []
        for candidate in [owner, identity.sessionID, identity.label, identity.agentName] where !candidate.isEmpty && !queries.contains(candidate) {
            queries.append(candidate)
        }
        return queries.flatMap { handoffs.pendingNotices(forOwner: $0, ownership: ownership) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.at < $1.at }
    }

    private func withNotices(_ object: [String: Any]) -> [String: Any] {
        let pending = notices()
        let waiters = queueWaitersForMyLeases()
        guard !pending.isEmpty || !waiters.isEmpty else { return object }
        var out = object
        if !pending.isEmpty { out["notices"] = Self.plain(pending) }
        if !waiters.isEmpty { out["queue_waiters"] = waiters.map(Self.queueEntryJSON) }
        return out
    }

    func budgetJSON() -> [String: Any] {
        let snapshot: SimulatorBudgetSnapshot
        if let budgetDevices {
            snapshot = budget.snapshot(devices: (try? budgetDevices()) ?? [], store: store)
        } else if let hub = try? hub() {
            snapshot = budget.snapshot(hub: hub, store: store)
        } else {
            snapshot = budget.snapshot(devices: [], store: store)
        }
        func device(_ d: SimulatorBudgetDevice) -> [String: Any] {
            var item: [String: Any] = ["udid": d.udid, "name": d.name]
            let signals = snapshot.signals(for: d.udid)
            if !signals.isEmpty { item["owners"] = signals.map { "\($0.kind.rawValue):\($0.by)" } }
            return item
        }
        let l = snapshot.limits
        var out: [String: Any] = ["limits": ["ceiling": l.ceiling, "max_booted": l.maxBooted, "memory_gib": l.memoryGiB,
                           "free_disk_gib": l.freeDiskGiB.map { $0 as Any } ?? NSNull(), "automatic": l.automatic],
                "booted": snapshot.booted.map(device), "previews": snapshot.previews.map(device),
                "total_booted": snapshot.totalBooted, "can_boot": snapshot.canBoot,
                "unreadable_claims": snapshot.unreadableClaims, "process_scan_failed": snapshot.processScanFailed]
        // Says why can_boot is false while fewer simulators than the limit are booted.
        if !snapshot.leasedOff.isEmpty { out["leased_off"] = snapshot.leasedOff }
        return out
    }

    // MARK: - v2 dispatch

    func call(_ name: String, _ args: [String: Any], _ checked: CheckedCall) throws -> Output {
        let action = (args["action"] as? String) ?? ""
        let targetUDID = Self.optionalString(args, "udid")
            ?? Self.optionalString(args, "token").flatMap { store.lease(token: $0)?.udid }
        updatePresence(.busy(tool: name, action: action, udid: targetUDID))
        defer { updatePresence(.idle) }

        return try run(checked, cancel: cancel)
    }

    /// Shows the holder who asks for the device and who waits for it. A structured notices array already reports those requests.
    private func withWaiters(_ output: Output) -> Output {
        var output = output
        var lines: [String] = []
        func add(_ text: String, as key: String) {
            lines.append(text)
            if list == .new, output.data != nil, output.data?[key] == nil { output.data?[key] = text }
        }
        let pending = notices()
        if !pending.isEmpty, output.data?["notices"] == nil {
            add("Handoff: " + pending.map { "[\($0.requestID)] \($0.message)" }.joined(separator: " | "), as: "handoff")
        }
        let grouped = Dictionary(grouping: queueWaitersForMyLeases(), by: \.udid).sorted { $0.key < $1.key }
        if !grouped.isEmpty, output.data?["queue_waiters"] == nil {
            let text = grouped.map { udid, waiters in
                let labels = waiters.map { "#\($0.position) \($0.label)" }.joined(separator: ", ")
                return "Queue: \(waiters.count) waiting on \(udid) (\(labels))"
            }.joined(separator: " | ")
            add(text, as: "queue")
        }
        if !lines.isEmpty {
            let text = lines.joined(separator: "\n")
            if list == .new { output.content.append(["type": "text", "text": text]) }
            else { output.appendText(text) }
        }
        return output
    }

    private func unknown(_ tool: String, _ action: String, _ valid: [String]) -> GestureHubError {
        GestureHubError("\(tool) action must be one of: \(valid.joined(separator: ", ")) (got \"\(action)\")")
    }

    func deviceTool(_ action: DeviceAction, _ args: Arguments) throws -> Output {
        try cancel?.check()
        switch action {
        case .list:
            try store.checkReadable()
            let rows = try devicesJSON(args)
            return legacyTools ? .text(Self.compactJSON(rows)) : .object(withNotices(["devices": rows]))
        case .acquire:
            let lease = try acquire(args)
            let device = hubStorage?.devices().first { $0.udid.uppercased() == lease.udid }
            var info = Self.leaseJSON(lease, device: device)
            if legacyTools {
                info["note"] = "이 token을 조작 도구에 주세요. 이 MCP 세션이 끝나면 자동으로 풀립니다."
                return .text(Self.compactJSON(info))
            }
            info["note"] = list == .new ? "Renewed while this session lives. Pass token to other tools and release when done."
                : "Pass token to other tools; released when this MCP session ends."
            return .object(withNotices(info))
        case .release:
            let token: String = try args.require("token")
            let lease = try release(token)
            if legacyTools { return .text(lease.map { "돌려줬습니다: \($0.udid)" } ?? "이미 풀린 임대입니다") }
            return .object(withNotices(["released": lease != nil, "udid": lease?.udid ?? NSNull()]))
        case .leaseStatus:
            try store.checkReadable()
            let udid: String = try args.require("udid")
            try requireSimulator(udid.uppercased())
            let lease = store.lease(for: udid)
            if legacyTools {
                return .text(Self.compactJSON(["udid": udid, "in_use": lease != nil, "protected": store.isProtected(udid),
                    "waiting": store.waiting(for: udid), "lease": lease.map { Self.leaseJSON($0, includeToken: owns($0)) } ?? NSNull()]))
            }
            let q = store.queue(for: udid)
            return .object(["udid": udid, "in_use": lease != nil, "protected": store.isProtected(udid),
                            "waiting": q.count, "queue": q.map(Self.queueEntryJSON),
                            "lease": lease.map { Self.leaseJSON($0, includeToken: owns($0)) } ?? NSNull()])
        case .sessions:
            let active = sessions.activeSessions()
            let leases = store.leases()
            let queues = store.allQueues()
            let queueList = queues.values.flatMap { $0 }.sorted { ($0.udid, $0.position) < ($1.udid, $1.position) }
            let pending = handoffs.requests().filter { $0.status == .pending }
            let payload = withNotices([
                "sessions": active.map(Self.sessionRecordJSON),
                "leases": leases.map { Self.leaseJSON($0, includeToken: owns($0)) },
                "queues": queueList.map(Self.queueEntryJSON),
                "handoffs": Self.plain(pending),
            ])
            return .object(payload, summary: "sessions=\(active.count), leases=\(leases.count), queued=\(queueList.count), handoffs=\(pending.count)")
        case .budget:
            return .object(budgetJSON())
        case .handoffRequest:
            let request = try handoffs.requestHandoff(udid: try args.require("udid"), from: identity, reason: args.value("note"), ownership: ownership)
            return .object(["request": Self.plain(request)], summary: "request id=\(request.id) status=\(request.status.rawValue) udid=\(request.udid)")
        case .handoffDecline:
            let request = try handoffs.declineHandoff(requestID: try args.require("request_id"), by: identity, note: args.value("note"), ownership: ownership)
            return .object(["request": Self.plain(request)], summary: "request id=\(request.id) status=\(request.status.rawValue) udid=\(request.udid)")
        case .handoffRelease:
            let token: String = try args.require("token")
            _ = try requireOwnLease(token: token)
            let released = try handoffs.releaseTo(token: token, recipientOwner: try args.require("to", as: String.self), store: store)
            closeController(token)
            dropLease(token: token)
            return .object(["released": released.udid, "to": try args.require("to", as: String.self)])
        case .notices:
            return .object(["notices": Self.plain(notices())])
        case .displays:
            let c = try device(token: args.require("token"))
            if c.isFoldable { c.followLitDisplay() }
            let displays: [[String: Any]] = c.displays.map { ["screen_id": $0.screenID, "name": $0.name, "width": Int($0.pixelSize.width),
                                                          "height": Int($0.pixelSize.height), "current": $0.isCurrent] }
            return legacyTools ? .text(Self.compactJSON(displays)) : .object(["displays": displays])
        case .caps:
            let c = try device(token: args.require("token"))
            return .object(try c.probeCapabilities())
        case .boot, .shutdown, .restart:
            let token: String = try args.require("token")
            let udid = try resolveDeviceUDID(args)
            let simulator = try hub()
            let running = simulator.isBooted(udid: udid)
            if action == .restart || (action == .boot && !running) { try checkNewBoot(excluding: udid) }
            try cancel?.check()
            if action != .boot { closeController(token) }
            if action == .boot {
                try SimulatorLifecycle.boot(udid: udid, cancel: cancel)
            } else if action == .shutdown {
                try SimulatorLifecycle.shutdown(udid: udid)
            } else {
                try SimulatorLifecycle.restart(udid: udid, cancel: cancel)
            }
            let booted = simulator.isBooted(udid: udid)
            guard booted == (action != .shutdown) else { throw GestureHubError("Simulator \(udid) did not reach the requested state.") }
            return .object(["udid": udid, "state": booted ? "booted" : "shutdown"])
        case .freeze:
            let udid = try resolveDeviceUDID(args)
            let rep = try SimulatorFreezeManager.shared.freeze(udid: udid)
            return .object(["udid": rep.udid, "frozen": true, "processes": rep.affectedProcesses, "elapsed_ms": rep.elapsedMs])
        case .thaw:
            let udid = try resolveDeviceUDID(args)
            let rep = try SimulatorFreezeManager.shared.thaw(udid: udid)
            return .object(["udid": rep.udid, "frozen": rep.frozen, "processes": rep.affectedProcesses, "elapsed_ms": rep.elapsedMs])
        case .frozen:
            return .object(["frozen": Array(SimulatorFreezeManager.shared.frozenUDIDs()).sorted()])
        case .telemetry:
            let booted = try hub().bootedDevices()
            let fleet = SimulatorTelemetry.shared.summary(bootedUDIDs: booted.map(\.udid), maxAge: 0)
            return .object(Self.telemetry(fleet, devices: booted.map { ($0.udid, $0.name) }, on: list))
        case .saved:
            let op: String = try args.require("op")
            switch op {
            case "list":
                let listing = SimulatorSavedStates.listing()
                var result = ["states": Self.plain(listing.states)]
                if !listing.incomplete.isEmpty { result["incomplete"] = listing.incomplete }
                return .object(result)
            case "save":
                let stateName = try SimulatorSavedStates.checkedName(args.require("snapshot"), strict: list == .new)
                let replace: Bool = try args.require("overwrite")
                let udid = try resolveDeviceUDID(args)
                let rec = try SimulatorSavedStates.save(udid: udid, name: stateName, replace: replace, hub: try hub(), store: store,
                                                        token: args.require("token"), beforeShutdown: discardSnapshotController,
                                                        cancel: cancel, checkBoot: { try self.checkNewBoot(excluding: udid) })
                return .object(["saved": Self.plain(rec)], summary: "saved state \(rec.name) from \(rec.sourceUDID)")
            case "restore":
                let stateName = try SimulatorSavedStates.checkedName(args.require("snapshot"), strict: list == .new)
                let target: String? = try args.value("to_udid")
                let outUDID = try SimulatorSavedStates.restoreChecked(name: stateName, destination: target,
                    replace: args.require("overwrite"), bootAfter: args.require("boot"),
                    hub: hub(), store: store, caller: simulatorCaller, strict: list == .new, owner: owner,
                    beforeRestore: discardSnapshotController, cancel: cancel,
                    checkBoot: { try self.checkNewBoot(excluding: target) })
                return .object(["udid": outUDID, "state": stateName])
            case "delete":
                let stateName = try SimulatorSavedStates.checkedName(args.require("snapshot"), strict: list == .new)
                try SimulatorSavedStates.delete(name: stateName)
                return .object(["deleted": stateName])
            default:
                throw GestureHubError("saved op: list, save, restore, delete")
            }
        case .pool:
            let op: String = try args.require("op")
            switch op {
            case "status":
                let st = WarmPoolManager.status(hub: try hub(), store: store)
                return .object(Self.plain(st) as? [String: Any] ?? [:])
            case "up":
                let q = try query(args)
                let st = try WarmPoolManager.up(count: args.require("pool_size"),
                                                query: q, owner: owner, hub: try hub(), store: store,
                                                cancel: cancel, checkBoot: { try self.checkNewBoot(excluding: $0) })
                return .object(Self.plain(st) as? [String: Any] ?? [:])
            case "down":
                var ended: [String] = []
                let removed = try WarmPoolManager.down(deleteDevices: args.require("delete"), hub: try hub(),
                                                       store: store, caller: simulatorCaller, owner: owner, cancel: cancel) { lease in
                    closeController(lease.token)
                    dropLease(token: lease.token)
                    ended.append(lease.udid)
                }
                var result: [String: Any] = ["stopped": removed]
                if !ended.isEmpty { result["released"] = ended }
                return .object(result)
            default:
                throw GestureHubError("pool op: status, up, down")
            }
        }
    }

    static func telemetry(_ fleet: SimulatorFleetSummary, devices: [(String, String)], on list: ToolList) -> [String: Any] {
        var result: [String: Any] = [
            "running": fleet.runningCount, "frozen": fleet.frozenCount, "total_memory_mb": fleet.totalMemoryMB,
            "devices": devices.map { id, name -> [String: Any] in
                let m = fleet.byUDID[id] ?? SimulatorDeviceMetrics(udid: id)
                let cpu: Any = list == .new && m.measuredCPU != true ? NSNull() : m.cpuPercent as Any
                return ["udid": id, "name": name, "memory_mb": m.memoryMB, "cpu_percent": cpu,
                        "processes": m.processCount, "uptime": m.uptime, "frozen": m.isFrozen, "buffers": m.bufferMode]
            }
        ]
        if list != .new && devices.contains(where: { fleet.byUDID[$0.0]?.measuredCPU != true }) {
            result["note"] = "A first CPU reading of zero has no earlier sample to compare."
        }
        return result
    }

    private func checkNewBoot(excluding udid: String? = nil) throws {
        guard list == .new else { return }
        try budget.checkCanBoot(devices: hub().devices().map(SimulatorBudgetDevice.init), store: store, excludingUDID: udid)
    }

    private func resolveDeviceUDID(_ args: Arguments) throws -> String {
        let token: String = try args.require("token")
        let lease = try requireOwnLease(token: token)
        try store.authorize(simulatorCaller, udid: lease.udid, intent: .operate, token: token)
        return lease.udid
    }

    func describe(_ controller: DeviceController, full: Bool = false) throws -> String {
        let tree = try snapshot(controller)
        return try state.withLock {
            guard !closing else { throw CancellationError() }
            return SimulatorAXDeltaStore.shared.describe(snapshot: tree, client: connection.id.string, full: full)
        }
    }

    static func receiptSummary(_ r: SensorReplayStagingReceipt) -> String {
        "staged \(r.fileName) events=\(r.summary.eventCount) duration_ms=\(r.summary.durationMs) bytes=\(r.bytes)"
    }

    /// Access gate for every webinspector action except `list`.
    /// - Simulator page: this session must hold the simulator's lease (`token`, or a live lease of this connection),
    ///   and the simulator must not be protected.
    /// - USB device page: the device must be the one this session allowed with `physical allow`. When a change of the call has
    ///   gone out already (`hasBegun`), the end of the work time does not cut the rest.
    func authorizeWebInspector(_ target: WebInspectorTarget, token: String?, hasBegun: Bool = false) throws {
        let id = target.connectionID
        switch target.connectionKind {
        case .simulator:
            try store.authorize(.mcp(legacy: legacyTools, owns: owns), udid: id, intent: .operate, token: token)
            if let token { try store.validate(token: token, udid: id, extend: 900) }
            try wakeIfPaused(id)
        case .device:
            if list == .new, token != nil { throw GestureHubError("token is for a simulator page only.") }
            let refusal = GestureHubError("webinspector refused: device \(id) is not allowed in this session; physical allow it first",
                                          code: "not_allowed")
            guard let last = physicalAllowance.lastDevice else { throw refusal }
            let allowed: PhysicalDeviceInfo
            do { allowed = try physicalAllowance.requireAllowed(last, untilEnd: false) } catch { throw refusal }
            guard allowed.identifier.uuidString.caseInsensitiveCompare(id) == .orderedSame
                    || allowed.hardwareUDID.map({ $0.caseInsensitiveCompare(id) == .orderedSame }) == true else { throw refusal }
            try physicalAllowance.requireAllowed(last, untilEnd: !hasBegun)
        }
    }

    /// PNG/other image bytes → JPEG (optionally shrunk). nil when the data is not a decodable image.
    static func reencodeJPEG(_ data: Data, maxSide: Int?, quality: Double = 0.72) -> (Data, String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let shrunk = maxSide.map { SurfaceImage.resized(image, maxSide: $0) } ?? image
        guard let jpeg = try? SurfaceImage.jpeg(shrunk, quality: quality) else { return nil }
        return (jpeg, "image/jpeg")
    }

    // MARK: - Physical devices (always off the main thread)

    /// Runs `body` on `queue` and waits for it. On the main thread the wait turns the main run loop (default mode), so run loop
    /// sources and, at top level, main-queue blocks keep running; it never blocks main on a bare semaphore.
    /// Note: when the caller is itself inside a main-queue block, CF does not drain the main dispatch queue re-entrantly, so a
    /// body that waits on `DispatchQueue.main` work from there can still stall; call it from top level or a background thread.
    /// With `timeout` (seconds) it throws `GestureMCPTimedOut` when `body` has not returned by then; `body` keeps running.
    public static func offMain<T>(queue: DispatchQueue = .global(qos: .userInitiated), timeout: Double? = nil,
                                  _ body: @escaping () throws -> T) throws -> T {
        let box = GestureMCPBox<Result<T, Error>>()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            box.value = Result { try body() }
            done.signal()
        }
        if Thread.isMainThread {
            let keepAlive = Timer(timeInterval: 3600, repeats: true) { _ in }
            RunLoop.main.add(keepAlive, forMode: .default)
            defer { keepAlive.invalidate() }
            let deadline = timeout.map { Date(timeIntervalSinceNow: $0) }
            while done.wait(timeout: .now()) == .timedOut {
                if let deadline, Date() >= deadline { throw GestureMCPTimedOut(seconds: timeout ?? 0) }
                if !RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
        } else if let timeout {
            guard done.wait(timeout: .now() + max(0, timeout)) == .success else { throw GestureMCPTimedOut(seconds: timeout) }
        } else {
            done.wait()
        }
        return try box.value!.get()
    }

    private func physicalDevice(_ args: Arguments) throws -> PhysicalDeviceInfo { try physicalSelection(args).device }

    private func physicalSelection(_ args: Arguments) throws -> PhysicalSelection {
        let id = try args.value("device", as: String.self).map(PhysicalDeviceAllowanceStore.parseIdentifier)
        if let current = physicalAllowance.current, id == nil || id == current.device.identifier { return current }
        // A selection that a revoke has ended says so, because selecting the device again is refused too.
        guard let lost = id ?? physicalAllowance.lastDevice else { throw PhysicalDeviceError.nothingSelected }
        if physicalHost.isRevoked(lost) { throw PhysicalDeviceError.approvalRevoked(lost) }
        try physicalAllowance.requireAllowed(lost)
        throw PhysicalDeviceError.notAllowed(lost)
    }

    private func selector(_ args: Arguments) throws -> PhysicalXCTestSelector {
        if let id: String = try args.value("identifier") { return .identifier(id) }
        return .label(try args.require("label"))
    }

    // One queue per CoreDevice identifier across the sessions hosted in this process.
    private static let deviceWrites = CoordinationCoordinator()
    static let deviceWaitLimit: TimeInterval = 60
    var deviceWait = GestureMCPServer.deviceWaitLimit
    var queuedDevice: ((Int) -> Void)?

    func beginDeviceWrite(_ device: UUID, action: String) throws -> () -> Void {
        let resource = CoordinationResource.device(device.uuidString)
        // A timed-out worker may still own the previous turn of this connection.
        let holder = CoordinationHolder(sessionID: connection.id.string + "/" + UUID().uuidString, label: owner, agent: identity.agentName,
                                        project: identity.project, pid: connection.pid, processStart: processStart,
                                        tool: action, acquiredAt: Date(), purpose: nil)
        let flag = cancel
        let outcome = Self.deviceWrites.acquire(resource: resource, holder: holder, waitSeconds: deviceWait,
            isCancelled: { flag?.isCancelled == true || !self.connected }, onQueuePosition: queuedDevice)
        switch outcome {
        case .acquired:
            return { Self.deviceWrites.release(resource: resource, sessionID: holder.sessionID) }
        case .cancelled: throw CancellationError()
        case .timedOut(let current, _):
            throw PhysicalDeviceError.busy("\(resource.key) is held by \(current.label) (\(current.tool)). Try again after it finishes.")
        }
    }

    func physicalTool(_ action: PhysicalAction, _ args: Arguments) throws -> Output {
        let flag = cancel
        return try physicalGate.run(action.rawValue, reserve: {
            guard action.writesDevice, let device = physicalAllowance.allowedDevice else { return nil }
            return try beginDeviceWrite(device.identifier, action: action.rawValue)
        }) {
            try flag?.check()
            return try self.performPhysical(action, args, cancel: flag)
        }
    }

    private func performPhysical(_ action: PhysicalAction, _ args: Arguments, cancel: CancellationFlag?) throws -> Output {
        precondition(!Thread.isMainThread, "physical calls must run off the main thread")
        func check(_ device: PhysicalDeviceInfo) -> PhysicalDeviceHost.CallerCheck {
            { [self] in
                try cancel?.check()
                // A call that is over its limit is not pending any more, so a close does not cancel it.
                guard connected else { throw CancellationError() }
                try physicalAllowance.requireAllowed(device.identifier)
            }
        }
        func xctest<T>(_ body: (PhysicalXCTestSession) throws -> T) throws -> T {
            let device = try physicalDevice(args)
            return try physicalHost.withSession(device.identifier, binding: physicalBinding, check: check(device), body)
        }
        func report(_ r: PhysicalInputReport) -> Output {
            .object(["action": r.action, "acknowledged": r.acknowledged, "message": r.message],
                    summary: r.acknowledged ? "\(r.action) sent; connection drained (\(r.barrierMilliseconds ?? 0) ms). Check the screen to confirm"
                                            : "\(r.action) submitted; delivery unconfirmed. Check the screen")
        }
        func texts(in picture: Data, _ languages: [String]?) throws -> Output {
            guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw PhysicalDeviceError.commandFailed("The picture of the device cannot be read.")
            }
            let report = try SimulatorOCR.recognize(cgImage: image, languages: languages)
            return .object(["elapsed_ms": report.elapsedMs, "count": report.items.count, "image_width": report.imageWidth,
                            "image_height": report.imageHeight, "items": report.items.map { InspectAction.textItem($0, list) }])
        }
        /// A program reads the fields. The old list keeps its plain sentence.
        func said(_ text: String, _ data: [String: Any] = ["acknowledged": true]) -> Output {
            guard list == .new else { return .text(text) }
            return .object(data.merging(["action": action.rawValue, "message": text]) { $1 }, summary: text)
        }
        /// Without the app a connection has approvals and runners of its own, so what it says or ends does not count for others.
        func shared(_ data: [String: Any]) -> [String: Any] {
            list == .new ? data.merging(["approvals_shared": !ownsPhysicalHost]) { $1 } : data
        }
        switch action {
        case .list:
            let devices = try physical.listDevices(), turns = Self.deviceWrites.snapshot()
            var problem: String?
            do { try physicalHost.readApprovals() } catch { problem = error.localizedDescription }
            let decided = physicalHost.decided()
            let rows = devices.map { device in
                var row = list == .new ? Self.physicalListing(device) : Self.plain(device) as? [String: Any] ?? [:]
                let (approved, revoked) = decided(device)
                // Preserve the simulator list's original shape for unapproved devices.
                if problem == nil, list == .new || approved { row["approved"] = approved }
                if revoked { row["revoked"] = true }
                guard list == .new else { return row }
                // Somebody can allow and select a device after the decisions were read.
                let users = revoked ? [] : physicalHost.users(of: device).map { user in
                    var fields = Self.workFields(user.selection)
                    fields["name"] = user.name
                    if user.store === physicalAllowance { fields["this_connection"] = true }
                    return fields
                }
                if !users.isEmpty { row["selected_by"] = users }
                let resource = CoordinationResource.device(device.identifier.uuidString)
                if let holder = turns.holders[resource] {
                    row["in_use"] = ["by": holder.label, "action": holder.tool, "waiting": turns.waitingCount(for: resource)]
                }
                return row
            }
            // The same UUID with other hardware is not the device that this connection selected.
            let selected = physical.allowance.allowedDevice.flatMap { selected in
                devices.contains { $0.identifier == selected.identifier && $0.hardwareUDID != selected.hardwareUDID } ? nil : selected
            }
            var result: [String: Any] = ["devices": rows, "allowed": selected.map { $0.identifier.uuidString } ?? NSNull()]
            result["approvals_problem"] = problem
            var output = Output.object(shared(result))
            if let problem { output.appendText(problem) }
            return output
        case .allow:
            let previous = physicalAllowance.allowedDevice
            let approvedOnly = try args.value("approved_only") ?? false, undoRevoke = try args.value("undo_revoke") ?? false
            guard !approvedOnly || !undoRevoke else { throw PhysicalDeviceError.invalidArgument("Set approved_only or undo_revoke, not both.") }
            let choice: PhysicalDeviceChoice = undoRevoke ? .undoRevoke : approvedOnly ? .approvedOnly : .ordinary
            let work = PhysicalWork(seconds: try args.value("ttl_seconds"), purpose: try args.value("purpose"))
            let allowed = try physical.allow(deviceID: try args.require("device"), as: choice,
                                             hardwareUDID: try args.value("hardware_udid"), for: work)
            if previous?.identifier != allowed.identifier { physicalBinding = nil }
            // A revoke can come while the device is selected.
            let selection = try physicalSelection(args)
            var result = ["allowed": Self.plain(allowed)]
            if list == .new { result.merge(Self.workFields(selection)) { $1 } }
            if list == .new, let size = physical.knownPortraitSize(allowed.identifier) {
                result["portrait_points"] = ["width": size.width, "height": size.height]
            }
            // One file has all devices. A write that fails for another one is not a problem of this device.
            if choice != .approvedOnly { try? physicalHost.saveApprovals() }
            let durability = physicalHost.durability(of: allowed)
            let warning = durability.problem.map {
                "The approval of this device could not be saved: \($0) It counts until GestureHub.app quits. "
                    + "The next allow or revoke that can write the file saves it too. Without one the person must choose the device again after that."
            }
            if list == .new { result["approval_saved"] = durability.isSaved }
            result["warning"] = warning
            var output = Output.object(result, summary: "allowed identifier=\(allowed.identifier.uuidString) platform=\(allowed.platform.rawValue)")
            if let warning { output.appendText(warning) }
            return output
        case .release:
            let revoke = try args.require("revoke", as: Bool.self)
            let raw = try args.value("device", as: String.self) ?? physicalDevice(args).identifier.uuidString
            let id = try PhysicalDeviceAllowanceStore.parseIdentifier(raw)
            let released = try physical.release(deviceID: raw)
            if released { physicalBinding = nil }
            if revoke { return .object(shared(["released": released, "revoked": try physicalHost.revoke(id)])) }
            return .object(["released": released])
        case .screenshot:
            let maxSide = try args.require("max_size", as: Int.self)
            let device = try physicalDevice(args)
            let png = try physical.screenshot(deviceID: device.identifier)
            let (data, mime) = Self.reencodeJPEG(png, maxSide: maxSide) ?? (png, "image/png")
            return .image(data, mime: mime, note: "\(device.name) \(data.count)B")
        case .ocr:
            let languages = try args.languages(for: action.entry)
            return try texts(in: physical.screenshot(deviceID: physicalDevice(args).identifier), languages)
        case .testOCR:
            let languages = try args.languages(for: action.entry)
            return try texts(in: xctest { try $0.picture() }, languages)
        case .tap, .swipe, .button, .type:
            let input = try PhysicalInput(action.rawValue, args)
            let device = try physicalDevice(args)
            return report(try input.send(to: device.identifier, using: physical))
        case .replay:
            let bundle: String = try args.require("bundle_id")
            let timeline = try args.document("timeline").data
            let device = try physicalDevice(args)
            // The copies go to the UUID, so the hardware behind it must be the selected one.
            try physical.allowance.requireAllowed(physical.device(device.identifier))
            var requester = SensorReplayStager.Requester(owner: owner, pid: connection.pid)
            requester.ownership = ownership
            let receipt = try SensorReplayStager(store: store, backend: sensorCopies).stageDevice(
                identifier: device.identifier.uuidString, bundleID: bundle, timeline: timeline, requester: requester) { hasBegun in
                    try cancel?.check()
                    guard connected else { throw CancellationError() }
                    // After the first copy only a revoke stops the others.
                    try physical.allowance.requireAllowed(device.identifier, untilEnd: !hasBegun)
                }
            return .object(["receipt": Self.plain(receipt)], summary: Self.receiptSummary(receipt))
        case .start:
            let target: String = try args.require("bundle_id")
            try PhysicalXCTestPolicy.checkTarget(target)
            let reuseOnly = try args.value("reuse_only") ?? false
            let device = try physicalDevice(args)
            let start = try physicalHost.start(device, target: target, manager: physical, reuseOnly: reuseOnly, check: check(device),
                                               launch: startXCTest)
            physicalBinding = start.binding
            let session = start.session
            return .object(["session": session.sessionID.uuidString, "transport": session.transportKind.rawValue,
                            "state": session.state.rawValue, "reused": start.reused])
        case .stop:
            let device = try physicalDevice(args)
            let result = try physicalHost.stop(device.identifier, check: check(device))
            physicalBinding = nil
            guard let clean = result else { return .object(["stopped": false]) }
            return .object(["stopped": true, "clean": clean])
        case .status:
            return .object(["state": try xctest { try $0.status().rawValue }])
        case .ping:
            let state = try xctest { try $0.ping() }
            return said(state, ["state": state])
        case .activate:
            try xctest { try $0.activate() }
            return said("Activated")
        case .describe:
            let structured = try args.value("structured") ?? false
            let snapshot = try xctest { try $0.describe() }
            if structured {
                return .object(["elements": Self.plain(snapshot.elements), "count": snapshot.elements.count, "truncated": snapshot.truncated])
            }
            let lines = snapshot.elements.map { e in
                String(repeating: " ", count: e.depth) + "type=\(e.type) id=\(e.identifier) label=\(e.label)" + (e.value.map { " value=\($0)" } ?? "")
                    + (e.enabled ? "" : " disabled")
            }
            return .text(lines.joined(separator: "\n") + (snapshot.truncated ? "\n… truncated" : ""))
        case .wait:
            let target = try selector(args)
            let seconds: Double = try args.require("seconds")
            let found = try xctest { try $0.wait(for: target, seconds: seconds) }
            return .object(["found": found])
        case .testTap, .testSwipe:
            let input = try PhysicalXCTestInput(action.rawValue, args)
            return said(try xctest { try input.send(to: $0) })
        case .testType:
            let target = try selector(args)
            let text: String = try args.require("text")
            try xctest { try $0.type(text, into: target) }
            return said("Typed")
        }
    }

    private static func workFields(_ selection: PhysicalSelection) -> [String: Any] {
        var fields: [String: Any] = ["ends_at": selection.endDate.formatted(.iso8601)]
        fields["purpose"] = selection.purpose
        return fields
    }

    private func stopPhysicalSessions() {
        physicalAllowance.releaseAll()
        physicalQueue.async(group: physicalStop) { [self] in
            physicalAllowance.releaseAll()
            physicalBinding = nil
            if ownsPhysicalHost { physicalHost.shutdown(until: .now() + physicalStopLimit) }
        }
    }

    // MARK: - JSON helpers shared with gesturectl

    public static func leaseJSON(_ lease: DeviceLease, device: GHSimDeviceInfo? = nil, includeToken: Bool = true) -> [String: Any] {
        var out: [String: Any] = [
            "udid": lease.udid, "owner": lease.owner, "kind": lease.kind.rawValue,
            "pid": lease.pid, "expiresIn": Int(max(0, lease.remaining)),
            "acquiredAt": ISO8601DateFormatter().string(from: lease.acquiredAt),
        ]
        if includeToken { out["token"] = lease.token }
        if let purpose = lease.purpose { out["purpose"] = purpose }
        if let identity = lease.identity { out["agent"] = identity.label }
        if let device {
            out["name"] = device.name
            out["runtime"] = device.runtimeName
            out["family"] = DeviceFamily(device: device).label
        }
        return out
    }

    public static func queueEntryJSON(_ entry: LeaseQueueEntry) -> [String: Any] {
        var out: [String: Any] = [
            "udid": entry.udid,
            "position": entry.position,
            "owner": entry.owner,
            "agent": entry.label,
            "pid": Int(entry.pid),
            "enqueuedAt": ISO8601DateFormatter().string(from: entry.enqueuedAt),
        ]
        if let purpose = entry.purpose { out["purpose"] = purpose }
        return out
    }

    public static func sessionRecordJSON(_ record: AgentSessionRecord) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        var stateObj: [String: Any] = ["kind": record.state.kind, "summary": record.state.summary]
        switch record.state {
        case .idle:
            break
        case .busy(let tool, let action, let udid):
            stateObj["tool"] = tool
            if !action.isEmpty { stateObj["action"] = action }
            if let udid { stateObj["udid"] = udid }
        case .waitingDevice(let udid, let position, let purpose):
            stateObj["udid"] = udid
            stateObj["position"] = position
            if let purpose { stateObj["purpose"] = purpose }
        case .waitingBudget(let position, let purpose):
            stateObj["position"] = position
            if let purpose { stateObj["purpose"] = purpose }
        }
        return [
            "id": record.id,
            "agent": record.identity.agentName,
            "provider": record.identity.provider,
            "project": record.identity.project,
            "label": record.identity.label,
            "session_id": record.identity.sessionID,
            "owner": record.owner,
            "pid": Int(record.pid),
            "startedAt": iso.string(from: record.startedAt),
            "lastSeenAt": iso.string(from: record.lastSeenAt),
            "state": stateObj,
            "leased_udids": record.leasedUDIDs,
        ]
    }

    // MARK: - Legacy (41 tools)

    static var legacyToolDefinitions: [[String: Any]] {
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
        func choice(_ values: [String], _ d: String = "") -> [String: Any] { ["type": "string", "enum": values, "description": d] }
        let token: [String: Any] = ["type": "string", "description": "acquire_device로 받은 임대 token"]
        let point = ["x": num("0~1"), "y": num("0~1")]
        return [
            tool("list_devices", "시뮬레이터 목록과 각 기기의 사용(임대)·보호 상태", ["family": str("iPhone, iPad, watch, tv, vision"), "runtime": str("예: iOS 27.0"), "name": str("이름 일부")]),
            tool("acquire_device", "기기를 빌린다. udid 또는 조건(name/runtime/family)을 준다. 받은 token을 다른 도구에 준다",
                 ["udid": s, "name": str("기기 이름 일부(예: iPhone 17 Pro)"), "runtime": str("런타임 이름 일부(예: iOS 27.0)"),
                  "family": str("iPhone, iPad, watch, tv, vision"), "boot": ["type": "boolean", "description": "빈 기기가 없으면 꺼진 기기를 켠다(기본 true)"],
                  "create": ["type": "boolean", "description": "그래도 없으면 같은 종류의 새 기기를 만든다(기본 false)"],
                  "purpose": str("무엇에 쓰는지(다른 에이전트에게 보임)"), "wait_seconds": num("사용 중이면 기다릴 시간(기본 60)"),
                  "ttl_seconds": num("임대 길이(기본 900). 도구를 쓸 때마다 늘어난다")]),
            tool("release_device", "빌린 기기를 돌려준다", ["token": token], ["token"]),
            tool("lease_status", "기기를 누가 쓰고 있는지", ["udid": s], ["udid"]),
            tool("screenshot", "지금 화면을 PNG 이미지로", ["token": token, "max_size": num("긴 변 최대 픽셀(기본 1024)")], ["token"]),
            tool("tap", "탭(여러 손가락·여러 번 가능)", ["token": token, "x": n, "y": n, "fingers": i, "taps": i], ["token", "x", "y"]),
            tool("long_press", "길게 누르기", ["token": token, "x": n, "y": n, "seconds": n, "fingers": i], ["token", "x", "y"]),
            tool("drag", "끌기(손가락 여러 개 가능)", ["token": token, "x1": n, "y1": n, "x2": n, "y2": n, "fingers": i, "seconds": n], ["token", "x1", "y1", "x2", "y2"]),
            tool("swipe", "쓸기", ["token": token, "direction": choice(["up", "down", "left", "right"]), "x": n, "y": n, "fingers": i, "distance": num("0~1")], ["token", "direction"]),
            tool("pinch", "핀치(from/to는 손가락이 중심에서 떨어진 거리, 0~1)", ["token": token, "x": n, "y": n, "from": n, "to": n, "fingers": i], ["token", "x", "y", "from", "to"]),
            tool("rotate_gesture", "두 손가락 이상으로 돌리기", ["token": token, "x": n, "y": n, "degrees": n, "fingers": i], ["token", "x", "y", "degrees"]),
            tool("edge_swipe", "화면 가장자리에서 쓸기(홈으로 가기, 알림 센터 등 시스템 제스처)", ["token": token, "edge": choice(["top", "bottom", "left", "right"])], ["token", "edge"]),
            tool("touch", "손가락 위치를 그대로 한 번 보낸다(began → moved → ended 순서로 직접 조합)",
                 ["token": token, "phase": choice(["began", "moved", "ended"]), "points": ["type": "array", "items": ["type": "object", "properties": point, "required": ["x", "y"]]]], ["token", "phase", "points"]),
            tool("press_button", "하드웨어 버튼", ["token": token, "button": choice(HardwareButton.allCases.map(\.rawValue)), "hold": num("누르고 있을 초")], ["token", "button"]),
            tool("type_text", "글자 입력. 기본(auto)은 영문·숫자·기호를 키로, 한글 등 그 밖의 문자는 붙여넣기로 보낸다(정확함). mode=keys면 한글도 두벌식 키로 친다(IME 시험용)", ["token": token, "text": s, "mode": choice(TextInputMode.allCases.map(\.rawValue))], ["token", "text"]),
            tool("set_appearance", "화면 모드(라이트/다크)", ["token": token, "mode": choice(["light", "dark"])], ["token", "mode"]),
            tool("set_content_size", "글자 크기(Dynamic Type)", ["token": token, "size": choice(ContentSize.allCases.map(\.rawValue))], ["token", "size"]),
            tool("set_increase_contrast", "대비 높이기", ["token": token, "enabled": b], ["token", "enabled"]),
            tool("get_ui_settings", "지금 화면 모드·글자 크기·대비", ["token": token], ["token"]),
            tool("device_control", "기기군별 조작. hinge(접는 iPhone Duo, value 0~1 또는 posture), crown(Watch·Vision 크라운, value=칸 수), crown_press, side_button(Watch), action_button(iPhone·Watch Ultra), camera_control(iPhone), remote(Apple TV, button)",
                 ["token": token, "control": choice(["hinge", "crown", "crown_press", "side_button", "action_button", "camera_control", "remote"]),
                  "value": num("hinge 위치(0 닫힘~1 펼침) 또는 crown 칸 수"), "posture": choice(HingePosture.allCases.map(\.rawValue)),
                  "button": choice(RemoteButton.allCases.map(\.rawValue)), "hold": num("누르고 있을 초")], ["token", "control"]),
            tool("keyboard_status", "입력 언어와 기기 키보드 목록", ["token": token], ["token"]),
            tool("set_hardware_keyboard", "Mac 키보드를 하드웨어 키보드로 연결(true, 화면 키보드 숨김) / 화면 키보드로 입력(false)", ["token": token, "connected": b], ["token", "connected"]),
            tool("toggle_software_keyboard", "화면 키보드 보이기·숨기기", ["token": token], ["token"]),
            tool("set_input_language", "입력 언어 바꾸기(ko, en, ja 또는 키보드 식별자). 기기 키보드 목록에 있는 언어만. 반영까지 최대 2초 기다린다", ["token": token, "language": s], ["token", "language"]),
            tool("add_keyboard", "기기에 키보드 추가(예: ko_KR, ja_JP-Romaji)", ["token": token, "keyboard": s], ["token", "keyboard"]),
            tool("list_displays", "기기 화면 목록(접는 기기는 바깥·안쪽)과 지금 미러링하는 화면", ["token": token], ["token"]),
            tool("set_orientation", "기기 방향", ["token": token, "orientation": choice(DeviceOrientation.allCases.map(\.rawValue))], ["token", "orientation"]),
            tool("launch_app", "앱 실행(열리는 애니메이션이 끝날 때까지 기다림)", ["token": token, "bundle_id": s], ["token", "bundle_id"]),
            tool("terminate_app", "앱 종료", ["token": token, "bundle_id": s], ["token", "bundle_id"]),
            tool("install_app", "앱 설치(.app 경로)", ["token": token, "path": s], ["token", "path"]),
            tool("open_url", "URL 열기(딥 링크 포함)", ["token": token, "url": s], ["token", "url"]),
            tool("set_location", "위치 설정", ["token": token, "latitude": n, "longitude": n], ["token", "latitude", "longitude"]),
            tool("run_scenario", "GestureHub 시나리오(JSON 파일)를 테스트로 실행하고 결과를 돌려준다", ["token": token, "path": s], ["token", "path"]),
        ] + DeviceLibraryTools.definitions
    }

}

// MARK: - Device library tools (no lease)

/// Runtime, device-type and catalog tools. They never drive a device, so they need no lease.
public enum DeviceLibraryTools {
    static func create(boot: Bool, on call: SimulatorCall, make: () throws -> String,
                       start: (String) throws -> Void) throws -> String {
        let server = call.server
        func check(excluding id: String) throws {
            let devices = try server.budgetDevices?() ?? server.hub().devices().map(SimulatorBudgetDevice.init)
            try server.budget.checkCanBoot(devices: devices, store: server.store, excludingUDID: id)
        }
        if boot, call.list == .new { try check(excluding: "") }
        try call.cancel?.check()
        let id = try make()
        guard boot else { return id }
        do {
            if call.list == .new {
                try server.store.withAccess(.command, devices: [id], cancel: call.cancel) { _ in
                    try check(excluding: id)
                    try start(id)
                }
            } else {
                try start(id)
            }
        } catch { throw GestureHubError("Created simulator \(id). Boot failed: \(error.localizedDescription)") }
        return id
    }

    /// A background runtime install.
    final class JobRecord: @unchecked Sendable {
        let id: String
        let job: LibraryJob
        let lock = NSLock()
        var last: LibraryJob.Update?
        private(set) var finishedAt: ContinuousClock.Instant?
        weak var starter: GestureMCPServer?

        init(job: LibraryJob, starter: GestureMCPServer?) {
            self.id = String(UUID().uuidString.prefix(8)).lowercased()
            self.job = job
            self.starter = starter
        }

        func start() {
            job.start { update in
                self.lock.withLock {
                    self.last = update
                    if update.finished { self.finishedAt = .now }
                }
            }
        }

        func cancel(by server: GestureMCPServer?) throws -> String {
            if let starter, starter !== server, starter.connected {
                throw GestureHubError("Only the session that started job \(id) can cancel it while connected.")
            }
            guard job.isRunning else { return "Already finished; nothing cancelled: \(id)" }
            job.cancel()
            return "Cancel requested: \(id)"
        }

        var snapshot: [String: Any] {
            lock.lock(); defer { lock.unlock() }
            return ["job_id": id, "command": job.commandLine, "running": job.isRunning,
                    "progress": last?.fraction.map { $0 as Any } ?? NSNull(), "message": last?.message ?? "",
                    "finished": last?.finished ?? false, "succeeded": last?.succeeded ?? false]
        }
    }

    private static let jobsLock = NSLock()
    nonisolated(unsafe) private static var jobs: [JobRecord] = []

    /// The 8 legacy tool definitions (names unchanged).
    public static var definitions: [[String: Any]] {
        func tool(_ name: String, _ description: String, _ props: [String: [String: Any]], _ required: [String] = []) -> [String: Any] {
            ["name": name, "description": description, "inputSchema": ["type": "object", "properties": props, "required": required]]
        }
        let platforms: [String: Any] = ["type": "string", "enum": SimPlatform.allCases.map(\.rawValue)]
        return [
            tool("list_runtimes", "설치된 시뮬레이터 런타임. available=true면 Apple 목록에서 내려받을 수 있는 런타임(설치 여부 포함)",
                 ["available": ["type": "boolean"], "include_beta": ["type": "boolean"]]),
            tool("list_device_types", "만들 수 있는 기기 종류(카탈로그로 정한 기기군·능력 포함). runtime을 주면 그 런타임이 지원하는 것만",
                 ["family": ["type": "string", "description": "iPhone, iPad, watch, tv, vision"],
                  "runtime": ["type": "string", "description": "예: iOS 27.0"]]),
            tool("create_device", "새 시뮬레이터 기기를 만든다(임대 필요 없음). 만든 뒤 acquire_device로 빌려 쓴다",
                 ["name": ["type": "string"], "device_type": ["type": "string", "description": "기기 종류 이름 또는 식별자(예: iPhone Duo)"],
                  "runtime": ["type": "string", "description": "런타임 이름 또는 식별자(예: iOS 27.0, 플랫폼 이름만 쓰면 최신)"],
                  "boot": ["type": "boolean", "description": "만든 뒤 부팅(기본 false)"]],
                 ["name", "device_type", "runtime"]),
            tool("install_runtime", "런타임을 내려받아 설치한다(수 GB, 뒤에서 실행). 진행은 runtime_job_status로 본다",
                 ["platform": platforms, "build": ["type": "string", "description": "빌드(비우면 이 Xcode에 맞는 최신)"],
                  "dry_run": ["type": "boolean", "description": "실행하지 않고 명령만 돌려준다"]], ["platform"]),
            tool("runtime_job_status", "런타임 설치 작업 진행률", ["job_id": ["type": "string"]]),
            tool("cancel_runtime_job", "런타임 설치 작업 취소", ["job_id": ["type": "string"]], ["job_id"]),
            tool("device_catalog", "기기 프로필 카탈로그 상태. device_type을 주면 그 기기에 적용되는 프로필(버튼 HID usage 등)",
                 ["device_type": ["type": "string"]]),
            tool("update_device_catalog", "원격 기기 카탈로그를 받아 적용한다", [:]),
        ]
    }

    static func register(_ record: JobRecord) {
        jobsLock.withLock {
            jobs.insert(record, at: 0)
            jobs = retained(jobs)
        }
    }

    static func retained(_ records: [JobRecord]) -> [JobRecord] {
        // Retain by completion, then display in the original order of start.
        let finished = records.enumerated().compactMap { index, record in
            record.lock.withLock { record.finishedAt.map { (index: index, time: $0) } }
        }
        let expired = Set(finished.sorted { $0.time > $1.time }.dropFirst(20).map(\.index))
        return records.indices.filter { !expired.contains($0) }.map { records[$0] }
    }

    private static func recent() -> [JobRecord] {
        jobsLock.withLock {
            jobs = retained(jobs)
            return jobs
        }
    }

    static func snapshots() -> [[String: Any]] { recent().map(\.snapshot) }

    static func record(_ id: String) throws -> JobRecord {
        guard let record = recent().first(where: { $0.id == id }) else {
            throw GestureHubError("No such job: \(id). Job IDs belong to this server, not another process or the CLI.")
        }
        return record
    }
}

/// JSON shapes for library objects, shared by the MCP server and gesturectl.
public enum LibraryJSON {
    public static func status(_ status: DeviceCatalogStore.Status, cache: URL) -> [String: Any] {
        let checked = status.lastChecked.map { ISO8601DateFormatter().string(from: $0) }
        return ["source": status.source.rawValue, "revision": status.revision, "builtinRevision": status.builtinRevision,
                "updated": status.updated as Any? ?? NSNull(), "profiles": status.profileCount,
                "remoteURL": status.remoteURL.absoluteString, "cache": cache.path, "lastChecked": checked as Any? ?? NSNull()]
    }

    public static func runtime(_ r: SimRuntimeSummary) -> [String: Any] {
        ["identifier": r.identifier, "name": r.name, "version": r.version, "build": r.build,
         "platform": r.platform?.rawValue ?? NSNull(), "available": r.isAvailable, "deviceTypes": r.supportedDeviceTypes.count]
    }

    public static func downloadable(_ r: DownloadableRuntime) -> [String: Any] {
        ["name": r.name, "platform": r.platform.rawValue, "version": r.version, "build": r.build, "size": r.fileSize,
         "beta": r.isBeta, "installed": r.isInstalled, "architectures": r.architectures,
         "installCommand": DeviceLibrary.installCommand(for: r).dropFirst().joined(separator: " ")]
    }

    public static func deviceType(_ t: SimDeviceTypeSummary) -> [String: Any] {
        ["identifier": t.identifier, "name": t.name, "productFamily": t.productFamily, "model": t.modelIdentifier,
         "family": t.family.rawValue, "familyLabel": t.family.label, "features": t.features, "knownFamily": t.knownFamily,
         "minRuntime": t.minRuntimeVersion]
    }

    public static func profile(_ p: ResolvedDeviceProfile, descriptor: DeviceDescriptor) -> [String: Any] {
        var buttons: [String: Any] = [:]
        for (key, usage) in p.buttons { buttons[key] = ["page": usage.page, "usage": usage.usage] }
        var crown: Any = NSNull()
        if let c = p.crown {
            crown = ["kind": c.kind.rawValue, "press": c.press.map { ["page": $0.page, "usage": $0.usage] as [String: Any] } ?? NSNull()] as [String: Any]
        }
        return ["deviceType": descriptor.deviceTypeIdentifier, "name": descriptor.deviceTypeName, "family": p.family.rawValue,
                "familyLabel": p.familyLabel, "matchedFamilyRule": p.matchedFamilyRule, "profiles": p.profileIDs,
                "touch": p.touch, "multiTouch": p.multiTouch, "hardwareKeyboard": p.hardwareKeyboard, "remote": p.remote,
                "hinge": p.hinge.map { $0 as Any } ?? NSNull(), "crown": crown, "buttons": buttons,
                "displays": p.displayCount.map { $0 as Any } ?? NSNull(), "features": p.featureLabels]
    }
}

// MARK: - Small thread helpers

final class GestureMCPFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

final class GestureMCPBox<T>: @unchecked Sendable {
    var value: T?
}

/// `GestureMCPServer.offMain(timeout:)` gave up waiting; the body may still be running.
public struct GestureMCPTimedOut: Error, Sendable { public let seconds: Double }

/// Runs `physical` calls one at a time on `queue` and never waits longer than `limit` seconds for one.
/// A call that overran keeps running (CoreDevice and devicectl cannot be cancelled safely), so until it returns the next
/// calls are refused at once instead of queueing behind it.
public final class PhysicalCallGate: @unchecked Sendable {
    /// Seconds. Longer than the slowest healthy call (XCTest over devicectl files, about 45 s), well under client timeouts.
    public static let defaultLimit: Double = 60
    static let inputActions: Set<String> = ["tap", "swipe", "button", "type", "xctest_tap", "xctest_swipe", "xctest_type", "xctest_activate", "xctest_start"]

    let queue: DispatchQueue
    let limit: Double
    private let lock = NSLock()
    var isStuck: Bool { lock.withLock { stuck != nil } }
    private var stuck: (action: String, since: Date, token: GestureMCPFlag)?

    init(queue: DispatchQueue, limit: Double) {
        self.queue = queue
        self.limit = limit
    }

    func run<T>(_ action: String, reserve: () throws -> (() -> Void)? = { nil }, _ body: @escaping () throws -> T) throws -> T {
        if let s = lock.withLock({ stuck }) {
            throw PhysicalDeviceError.unreachable("an earlier physical \(s.action) call is still waiting on the device after "
                + "\(Int(-s.since.timeIntervalSinceNow)) seconds, so this call was refused")
        }
        let release = try reserve()
        let finished = GestureMCPFlag(), started = Date()
        do {
            return try GestureMCPServer.offMain(queue: queue, timeout: limit) {
                defer {
                    // The outer timeout does not end an uninterruptible CoreDevice call.
                    release?()
                    self.lock.withLock {
                        finished.set()
                        if self.stuck?.token === finished { self.stuck = nil }
                    }
                }
                return try body()
            }
        } catch is GestureMCPTimedOut {
            lock.withLock { if !finished.isSet { stuck = (action, started, finished) } }
            let input = Self.inputActions.contains(action)
                ? "; delivery is unconfirmed, so check the screen before repeating the input" : ""
            let replay = action == "sensor_replay" ? ". The timeline may still become ready. Check before retrying." : ""
            let message = "physical \(action) did not finish within \(Int(limit)) seconds\(input)\(replay)"
            throw input.isEmpty && replay.isEmpty ? PhysicalDeviceError.unreachable(message) : .unconfirmed(message)
        }
    }
}
