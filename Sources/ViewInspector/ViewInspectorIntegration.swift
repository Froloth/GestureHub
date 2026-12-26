import AppKit

/// The app in front on the inspected device, as the host knows it.
public struct ViewInspectorFrontProcess: Equatable {
    public let pid: Int32
    /// Shown in the inspector header. It grants nothing.
    public let label: String
    public init(pid: Int32, label: String) { self.pid = pid; self.label = label }
}

/// What the app that embeds the inspector supplies. The inspector never looks at the screen or the
/// accessibility tree to find these: the host answers from its own Simulator integration.
///
/// The two `throws` methods run on background queues owned by the controller and can be called
/// from two queues at once. Everything else runs on the main thread.
public protocol ViewInspectorHost: AnyObject {
    /// UDID of the booted Simulator device. Main thread.
    var inspectorDeviceID: String { get }
    /// Identifier of the device display the host shows (for example `main`). Main thread.
    var inspectorDisplayID: String { get }
    /// Observes the device now and returns its scope, usually through `ViewInspectionHostLedger`.
    /// Throw when the boot, display or runtime cannot be established. Background.
    func inspectorScope() throws -> ViewInspectionScope
    /// The frontmost app process on the device. Background.
    func inspectorFrontProcess() throws -> ViewInspectorFrontProcess
    /// The inspector window closed. Main thread.
    func inspectorDidClose()
    /// A message the user should see outside the inspector window. Main thread.
    func inspectorReport(_ message: String)
}
public extension ViewInspectorHost {
    func inspectorDidClose() {}
    func inspectorReport(_ message: String) {}
}

/// The operations a controller runs. The default uses `ViewTargetEligibility` and a `ViewCaptureSession`;
/// tests replace the closures. No field can enable a validation or fixture route.
public struct ViewInspectorBackend {
    /// Admission guard, run before any helper process exists.
    public var admit: (_ pid: Int32, _ deviceID: String) throws -> ViewTargetEligibility.Admission
    /// Read-only identity probe used to re-check the process lifetime before every operation.
    public var identity: (_ pid: Int32, _ deviceID: String) throws -> ViewCaptureTarget
    public var capture: (ViewEditableCaptureRequest, ViewCaptureCancellation) throws -> ViewCaptureResult
    public var edit: (ViewEditRequest, ViewCaptureCancellation) throws -> ViewMutationResult
    public var revert: (ViewRevertRequest, ViewCaptureCancellation) throws -> ViewMutationResult
    public var release: (ViewReleaseRequest, ViewCaptureCancellation) throws -> ViewMutationResult
    /// Terminates and relaunches the app with SwiftUI view recording. `nil` hides the feature.
    public var prepareRecording: ((ViewCaptureTarget, ViewInspectionScope, ViewCaptureCancellation) throws -> [String: Any])?

    /// - Parameter allowsRecordingPreparation: Offer the relaunch that turns on SwiftUI view recording.
    ///   It ends the app's current run, so it is off unless the host opts in.
    public init(session: ViewCaptureSession = ViewCaptureSession(), allowsRecordingPreparation: Bool = false) {
        admit = { try ViewTargetEligibility.admit(pid: $0, deviceID: $1) }
        identity = { try ViewCaptureSession.target(pid: $0, deviceID: $1) }
        capture = { try session.capture($0, cancellation: $1) }
        edit = { try session.edit($0, cancellation: $1) }
        revert = { try session.revert($0, cancellation: $1) }
        release = { try session.release($0, cancellation: $1) }
        prepareRecording = allowsRecordingPreparation ? { try session.prepareSwiftUIRecording(target: $0, scope: $1, cancellation: $2) } : nil
    }
}

/// Main-thread owner of one inspector for one host.
///
/// `open()` only shows the window. A capture, an edit, a restore or a recording relaunch starts
/// from the matching button in that window and from nowhere else. Slow helper work runs on a
/// per-device serial queue; host reads run on a separate queue so they are not delayed by it.
public final class ViewInspectorController {
    typealias PresenterFactory = (ViewInspectorContext, ViewInspectorCallbacks) -> ViewInspectorPresenter
    private struct Ticket { let id = UUID(), context: ViewInspectorContext, generation: UInt64, cancellation = ViewCaptureCancellation() }
    private struct Session { let context: ViewEditingContext, scope: ViewInspectionScope, identities: [UUID: ViewEditIdentity]; var sequence: UInt64 = 2 }
    private final class RecordingProgress { var releaseVerified = false, outcomeUncertain = false }
    private static let closedMessage = String(localized: "검사 대상 창이 닫혔습니다.")
    private static var queues: [String: DispatchQueue] = [:] // Main-thread access; survives close and reopen.

    private weak var host: ViewInspectorHost?
    private let backend: ViewInspectorBackend, work: DispatchQueue, probe: DispatchQueue, makePresenter: PresenterFactory
    private var ownerID = UUID(), revision: UInt64 = 1, pending: Ticket?, session: Session?
    private var closing = false, custody = 0, cleanupUncertain = false, recording = false
    private(set) var presenter: ViewInspectorPresenter?

    /// The last reason a target was refused, or `nil` after a target was admitted.
    public private(set) var lastRefusal: ViewTargetEligibility.Refusal?

    public convenience init(host: ViewInspectorHost, backend: ViewInspectorBackend = ViewInspectorBackend()) {
        self.init(host: host, backend: backend) { ViewInspectorWindowController(context: $0, callbacks: $1) }
    }
    init(host: ViewInspectorHost, backend: ViewInspectorBackend, presenter: @escaping PresenterFactory) {
        precondition(Thread.isMainThread)
        self.host = host; self.backend = backend; makePresenter = presenter
        let device = Self.canonicalDevice(host.inspectorDeviceID)
        let queue = Self.queues[device] ?? DispatchQueue(label: "dev.gesturehub.view-inspector.work.\(device)", qos: .userInitiated, autoreleaseFrequency: .workItem)
        Self.queues[device] = queue; work = queue
        probe = DispatchQueue(label: "dev.gesturehub.view-inspector.probe.\(device)", qos: .userInitiated)
    }

    /// The inspector is showing.
    public var isOpen: Bool { precondition(Thread.isMainThread); return presenter?.interactor.closed == false }
    /// No helper work is running or queued for this controller.
    public var isSettled: Bool { precondition(Thread.isMainThread); return custody == 0 && pending == nil }
    /// Phase of the open inspector, or `nil` when it is closed.
    public var phase: ViewInspectorPhase? { precondition(Thread.isMainThread); return isOpen ? presenter?.interactor.model.phase : nil }

    private func context() -> ViewInspectorContext? {
        host.map { .init(deviceID: Self.canonicalDevice($0.inspectorDeviceID), displayID: $0.inspectorDisplayID, targetID: "", targetLabel: String(localized: "현재 앱 · 캡처 전"), presentationRevision: revision) }
    }
    private func boundContext(_ base: ViewInspectorContext, target: ViewCaptureTarget, label: String) -> ViewInspectorContext {
        .init(deviceID: base.deviceID, displayID: base.displayID, targetID: ViewInspectorContext.targetID(for: target),
              targetLabel: "\(label) · PID \(target.pid)", presentationRevision: base.presentationRevision)
    }

    /// Shows the inspector window. This never captures, attaches a debugger or pauses the app.
    public func open() {
        precondition(Thread.isMainThread); guard !closing, let ctx = context() else { return }
        if let presenter, !presenter.interactor.closed { presenter.present(); return }
        ownerID = UUID()
        let callbacks = ViewInspectorCallbacks(
            capture: { [weak self] in self?.capture($0, generation: $1, completion: $2) }, cancel: { [weak self] in self?.cancel($0, generation: $1) },
            edit: { [weak self] in self?.edit($0, command: $1, completion: $2) }, revert: { [weak self] in self?.revert($0, command: $1, completion: $2) },
            release: { [weak self] _, id in self?.release(inspectionID: id, reason: .refresh) },
            restoreHostFocus: { [weak self] in
                guard let self else { return }; self.presenter = nil
                if !self.closing { self.host?.inspectorDidClose() }
            },
            prepareRecording: backend.prepareRecording == nil ? nil : { [weak self] in self?.prepareRecording($0, completion: $1) })
        presenter = makePresenter(ctx, callbacks); presenter?.present()
    }
    /// Call when the device display, its presentation or the front app changed. Running work is
    /// cancelled, edit authority is released and the shown capture becomes read-only.
    public func invalidate(reason: String) {
        precondition(Thread.isMainThread)
        pending?.cancellation.cancel(); pending = nil; release(inspectionID: nil, reason: .targetChanged); revision &+= 1
        if let ctx = context() { presenter?.interactor.updateContext(ctx) }; presenter?.interactor.markStale(reason: reason)
    }
    /// Closes the inspector for good. Create a new controller to inspect again.
    public func close() {
        precondition(Thread.isMainThread); closing = true; invalidate(reason: Self.closedMessage); presenter?.dismiss(); presenter = nil
    }

    private func cancel(_ ctx: ViewInspectorContext, generation g: UInt64) {
        if let p = pending, p.context == ctx, p.generation == g { p.cancellation.cancel(); pending = nil }
    }
    private func current(_ t: Ticket) -> Bool {
        pending?.id == t.id && !closing && !t.cancellation.isCancelled && host != nil && presenter?.interactor.closed == false && t.context.presentationRevision == revision
    }
    private func clearPending(_ t: Ticket) { if pending?.id == t.id { pending = nil } }
    private func start(_ ctx: ViewInspectorContext, generation g: UInt64) throws -> Ticket {
        guard !closing, !recording, pending == nil, let host, Self.sameDevice(ctx.deviceID, host.inspectorDeviceID), ctx.presentationRevision == revision else {
            throw ViewInspectorError(String(localized: "검사 대상이 바뀌었습니다. 새로 캡처하세요."))
        }
        let t = Ticket(context: ctx, generation: g); pending = t; return t
    }
    private func runOnWork<T>(_ body: @escaping () throws -> T, finish: @escaping (Result<T, Error>) -> Void) {
        custody += 1; work.async { [self] in let r = Result(catching: body); DispatchQueue.main.async { [self] in custody -= 1; finish(r) } }
    }
    private static func sameDevice(_ a: String, _ b: String) -> Bool { a.uppercased() == b.uppercased() }
    /// Device IDs are compared and sent in the canonical upper-case UUID form.
    private static func canonicalDevice(_ raw: String) -> String { UUID(uuidString: raw)?.uuidString ?? raw }

    /// The host's scope, front app and the process lifetime are all unchanged. Read-only; background.
    private func verifyFresh(host: ViewInspectorHost, scope: ViewInspectionScope, context: ViewInspectorContext, target: ViewCaptureTarget, failure: String) throws {
        guard try host.inspectorScope() == scope, scope.displayID == context.displayID,
              try host.inspectorFrontProcess().pid == target.pid,
              try backend.identity(target.pid, context.deviceID) == target else { throw ViewInspectorError(failure) }
    }
    /// Finds and admits the front app. Read-only: no helper or debugger process exists yet.
    private func resolveTarget(host: ViewInspectorHost, context: ViewInspectorContext, cancel: ViewCaptureCancellation) throws -> (ViewCaptureTarget, ViewInspectionScope, String) {
        guard !cancel.isCancelled else { throw ViewInspectorError(String(localized: "캡처가 취소되었습니다.")) }
        let scope = try host.inspectorScope()
        guard Self.sameDevice(scope.deviceID, context.deviceID), scope.displayID == context.displayID else {
            throw ViewInspectorError(String(localized: "현재 화면과 기기 화면이 다릅니다. 화면을 확인하고 다시 캡처하세요."))
        }
        let front = try host.inspectorFrontProcess()
        let admission = try backend.admit(front.pid, context.deviceID)
        guard try host.inspectorFrontProcess().pid == front.pid else { throw ViewInspectorError(String(localized: "전면 앱이 바뀌었습니다. 다시 캡처하세요.")) }
        return (ViewCaptureTarget(admission.identity), scope, front.label)
    }

    private func capture(_ ctx: ViewInspectorContext, generation g: UInt64, completion: @escaping (Result<ViewInspectorCapture, Error>) -> Void) {
        precondition(Thread.isMainThread)
        guard let host else { completion(.failure(ViewInspectorError(Self.closedMessage))); return }
        let ticket: Ticket; do { ticket = try start(ctx, generation: g) } catch { completion(.failure(error)); return }
        probe.async { [self] in
            let targetRes = Result { try resolveTarget(host: host, context: ctx, cancel: ticket.cancellation) }
            DispatchQueue.main.async { [self] in
                guard current(ticket) else { return }
                do {
                    let (target, scope, name): (ViewCaptureTarget, ViewInspectionScope, String)
                    do { (target, scope, name) = try targetRes.get(); lastRefusal = nil }
                    catch let refusal as ViewTargetEligibility.Refusal {
                        lastRefusal = refusal; throw ViewInspectorError(String(localized: "이 앱은 검사할 수 없습니다. \(refusal.description)"))
                    }
                    var req = ViewEditableCaptureRequest(target: target, inspectionScope: scope); req.ownerID = ownerID
                    let bound = boundContext(ctx, target: target, label: name)
                    runOnWork({ [self] in
                        func fresh() throws { try verifyFresh(host: host, scope: scope, context: ctx, target: target, failure: String(localized: "캡처 중 부팅, 화면 또는 대상 앱이 바뀌었습니다. 새로 캡처하세요.")) }
                        guard !ticket.cancellation.isCancelled else { throw ViewInspectorError(String(localized: "캡처가 취소되었습니다.")) }
                        try fresh(); let result = try backend.capture(req, ticket.cancellation)
                        do { try fresh() } catch {
                            if let arrived = try? ViewEditingContext(target: target, result: result) {
                                _ = try? backend.release(.init(context: arrived, reason: .targetChanged, sequence: 2), ViewCaptureCancellation())
                            }
                            throw error
                        }
                        return result
                    }, finish: { [self] res in
                        var arrived: ViewEditingContext?, accepted = false
                        defer { if !accepted, let arrived { release(arrived, sequence: 2, reason: .cancel) } }
                        do {
                            let result = try res.get(); arrived = try? ViewEditingContext(target: target, result: result)
                            guard current(ticket) else { return }
                            pending = nil
                            guard result.status == .success else {
                                if let refusal = result.entryPathRefusal {
                                    lastRefusal = refusal; throw ViewInspectorError(String(localized: "이 앱은 검사할 수 없습니다. \(refusal.description)"))
                                }
                                throw ViewInspectorError(result.content["message"] as? String ?? String(localized: "뷰 캡처를 완료하지 못했습니다: \(result.status.rawValue)"))
                            }
                            let parsed = try ViewInspectorSnapshot.parse(result.content, context: bound)
                            if parsed.editing != nil {
                                guard let arrived, let snap = result.content["snapshot"] as? [String: Any] else { throw ViewInspectorError(String(localized: "편집 캡처의 대상 수명을 확인할 수 없습니다.")) }
                                session = Session(context: arrived, scope: scope, identities: try Self.identities(snap))
                            }
                            accepted = true; completion(.success(.init(context: bound, payload: result.content)))
                        } catch { clearPending(ticket); if !ticket.cancellation.isCancelled { completion(.failure(error)) } }
                    })
                } catch { pending = nil; completion(.failure(error)) }
            }
        }
    }

    private func prepareRecording(_ ctx: ViewInspectorContext, completion: @escaping (Result<ViewInspectorContext, Error>) -> Void) {
        precondition(Thread.isMainThread)
        guard let prepare = backend.prepareRecording, !recording, !closing, pending == nil, custody == 0, !cleanupUncertain, let host, let s = session,
              ctx == presenter?.interactor.model.context, ctx.presentationRevision == revision, Self.sameDevice(ctx.deviceID, host.inspectorDeviceID) else {
            completion(.failure(ViewInspectorError(String(localized: "진행 중인 작업 또는 정리되지 않은 검사 권한이 있습니다. 재실행하지 않았습니다.")))); return
        }
        let ticket = Ticket(context: ctx, generation: presenter?.interactor.model.generation ?? 0), progress = RecordingProgress()
        pending = ticket; recording = true
        runOnWork({ [self] () throws -> ViewInspectorContext in
            func fresh() throws {
                guard !ticket.cancellation.isCancelled else { throw ViewInspectorError(String(localized: "검사 대상이 바뀌었습니다.")) }
                try verifyFresh(host: host, scope: s.scope, context: ctx, target: s.context.target, failure: String(localized: "앱 수명, 부팅 또는 화면이 바뀌었습니다. 재실행하지 않았습니다."))
            }
            try fresh(); progress.outcomeUncertain = true
            let rel = try backend.release(.init(context: s.context, reason: .close, sequence: s.sequence), ViewCaptureCancellation())
            guard rel.status == .success, rel.cleanupVerified, rel.content["registryReleased"] as? Bool == true else {
                throw ViewInspectorError(String(localized: "검사 세션 정리를 확인하지 못했습니다. 재실행하지 않았습니다."))
            }
            progress.releaseVerified = true; progress.outcomeUncertain = false; try fresh(); progress.outcomeUncertain = true
            let res = try prepare(s.context.target, s.scope, ticket.cancellation)
            if let stage = res["stage"] as? String, ["notDispatched", "terminated", "newLifetimeBound"].contains(stage) { progress.outcomeUncertain = false }
            guard res["status"] as? String == "success", let tgt = res["target"] as? [String: Any], let pid = (tgt["pid"] as? NSNumber)?.int32Value else {
                throw ViewInspectorError(
                    String(localized: "재실행 결과: \(res["stage"] as? String ?? "unknown")") + " · "
                        + (res["message"] as? String ?? String(localized: "결과 확인 필요")) + " · \(res["evidenceDirectory"] ?? "")")
            }
            let bound = try backend.identity(pid, ctx.deviceID)
            guard NSDictionary(dictionary: bound.json).isEqual(to: tgt), try host.inspectorScope() == s.scope else {
                throw ViewInspectorError(String(localized: "새 실행의 수명 또는 화면을 확인하지 못했습니다. 자동 재시도하지 않습니다."))
            }
            return boundContext(ctx, target: bound, label: String(localized: "새 실행"))
        }, finish: { [self] res in
            recording = false; if progress.releaseVerified { session = nil }; clearPending(ticket)
            if progress.outcomeUncertain { cleanupUncertain = true }
            guard !closing else { return }
            completion(ticket.cancellation.isCancelled ? .failure(ViewInspectorError(String(localized: "검사 대상이 바뀌었습니다. 재실행 결과를 확인한 뒤 새로 캡처하세요."))) : res)
        })
    }

    private static func identities(_ snapshot: [String: Any]) throws -> [UUID: ViewEditIdentity] {
        var out: [UUID: ViewEditIdentity] = [:]
        func visit(_ nodes: [[String: Any]], depth: Int) throws {
            guard depth <= 512 else { throw ViewInspectorError(String(localized: "편집 계층의 깊이가 너무 큽니다.")) }
            for node in nodes {
                let id = try ViewEditIdentity(node: node)
                guard out.count < 20_000, out.updateValue(id, forKey: id.editToken) == nil else { throw ViewInspectorError(String(localized: "편집 노드 식별자가 중복되었거나 한도를 초과했습니다.")) }
                try visit(node["children"] as? [[String: Any]] ?? [], depth: depth + 1)
            }
        }
        try visit(snapshot["roots"] as? [[String: Any]] ?? [], depth: 0); return out
    }

    private func edit(_ ctx: ViewInspectorContext, command cmd: ViewEditCommand, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        mutate(ctx, ids: (cmd.captureID, cmd.inspection.inspectionID, cmd.inspection.ownerID, cmd.inspection.targetEpoch), completion: completion) { s in
            guard let tok = UUID(uuidString: cmd.editToken), let id = s.identities[tok] else { throw ViewInspectorError(String(localized: "선택한 편집 노드가 없습니다.")) }
            let req = ViewEditRequest(context: s.context, identity: id, expected: cmd.expected, value: cmd.requested, operationID: cmd.operationID, sequence: s.sequence)
            return { [backend] in try backend.edit(req, $0) }
        }
    }
    private func revert(_ ctx: ViewInspectorContext, command cmd: ViewRestoreCommand, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        guard let undo = UUID(uuidString: cmd.undoToken) else { completion(.failure(ViewInspectorError(String(localized: "복원 식별자가 잘못되었습니다.")))); return }
        mutate(ctx, ids: (cmd.captureID, cmd.inspection.inspectionID, cmd.inspection.ownerID, cmd.inspection.targetEpoch), completion: completion) { s in
            let req = ViewRevertRequest(context: s.context, undoToken: undo, operationID: cmd.operationID, sequence: s.sequence)
            return { [backend] in try backend.revert(req, $0) }
        }
    }
    /// Runs one edit or restore. Before the helper starts, the process lifetime (PID and start time)
    /// and the host scope are read again; any difference refuses the operation. Nothing is retried.
    private func mutate(_ ctx: ViewInspectorContext, ids: (String, String, String, String), completion: @escaping (Result<[String: Any], Error>) -> Void,
                        prepare: (Session) throws -> (ViewCaptureCancellation) throws -> ViewMutationResult) {
        do {
            guard let host, var s = session, ctx == presenter?.interactor.model.context, s.context.captureID.uuidString == ids.0, s.context.inspectionID.uuidString == ids.1,
                  s.context.ownerID.uuidString == ids.2, s.context.targetEpoch.uuidString == ids.3 else { throw ViewInspectorError(String(localized: "편집 권한이나 대상이 바뀌었습니다. 새로 캡처하세요.")) }
            let body = try prepare(s); s.sequence &+= 1; session = s
            let ticket = try start(ctx, generation: presenter?.interactor.model.generation ?? 0), scope = s.scope, target = s.context.target
            runOnWork({ [backend] in
                guard !ticket.cancellation.isCancelled, try host.inspectorScope() == scope else { throw ViewInspectorError(String(localized: "실행 전에 편집 대상이 바뀌었습니다.")) }
                guard let live = try? backend.identity(target.pid, ctx.deviceID), live == target else { throw ViewRestoreRefusal.targetChanged }
                return try body(ticket.cancellation).content
            }, finish: { [self] res in guard current(ticket) else { return }; pending = nil; completion(res) })
        } catch { completion(.failure(error)) }
    }
    private func release(inspectionID: String?, reason: ViewReleaseReason) {
        guard !recording, let s = session, inspectionID == nil || inspectionID == s.context.inspectionID.uuidString else { return }
        session = nil; release(s.context, sequence: s.sequence, reason: reason)
    }
    private func release(_ ctx: ViewEditingContext, sequence: UInt64, reason: ViewReleaseReason) {
        let req = ViewReleaseRequest(context: ctx, reason: reason, sequence: sequence)
        runOnWork({ [backend] in
            let r = try backend.release(req, ViewCaptureCancellation())
            guard r.status == .success || r.status == .expired else { throw ViewInspectorError("\(r.status.rawValue): \(r.content["message"] ?? "")") }
        }, finish: { [weak self] res in
            if case .failure(let err) = res {
                self?.cleanupUncertain = true
                self?.host?.inspectorReport(String(localized: "편집 권한은 해제했지만 앱 내부 정리는 확인하지 못했습니다. \(err.localizedDescription)"))
            }
        })
    }
}

/// Entry points for the app and command-line tools that embed the inspector.
public enum ViewInspectorIntegration {
    /// The window-based inspector for one host. Call `open()` on the result from a menu or button action.
    public static func controller(host: ViewInspectorHost, backend: ViewInspectorBackend = ViewInspectorBackend()) -> ViewInspectorController {
        ViewInspectorController(host: host, backend: backend)
    }

    /// One admitted capture without a window, for command-line use. Call it only for an explicit
    /// user command, from a background thread. The edit authority that the capture registers is
    /// released before this returns, so the result is read-only.
    ///
    /// - Throws: `ViewTargetEligibility.Refusal` when the target is refused before any helper runs.
    public static func captureOnce(pid: Int32, deviceID: String, scope: ViewInspectionScope? = nil,
                                   backend: ViewInspectorBackend = ViewInspectorBackend(),
                                   cancellation: ViewCaptureCancellation = .init()) throws -> ViewCaptureResult {
        let target = ViewCaptureTarget(try backend.admit(pid, deviceID).identity)
        let result = try backend.capture(ViewEditableCaptureRequest(target: target, inspectionScope: scope), cancellation)
        if let refusal = result.entryPathRefusal { throw refusal }
        if let granted = try? ViewEditingContext(target: target, result: result) {
            _ = try? backend.release(.init(context: granted, reason: .close, sequence: 2), ViewCaptureCancellation())
        }
        return result
    }
}
