import Foundation

/// The four mutually exclusive phases of an inspector. There is no "loading and failed" combination.
public enum ViewInspectorPhase: Equatable {
    /// No live capture. Either nothing was captured yet, or the last capture was invalidated and is
    /// shown read-only until the next explicit capture.
    case idle
    /// An explicit capture is running. The target app may pause briefly.
    case capturing
    /// A capture is live: nodes can be selected and, while the grant lasts, edited.
    case ready
    /// The last capture or operation failed. The reason is shown; a new explicit capture is the only way on.
    case failed(String)
}

extension ViewEditableValue {
    /// Reads a typed value back out of a receipt field.
    public init?(_ value: ViewInspectorValue) {
        switch value {
        case .bool(let b): self = .hidden(b)
        case .number(let n) where n.isFinite && (0...1).contains(n): self = .alpha(n)
        case .integer(let s):
            guard let n = Double(s), (0...1).contains(n) else { return nil }
            self = .alpha(n)
        default: return nil
        }
    }
}
extension ViewEditReceipt {
    public var beforeValue: ViewEditableValue? { ViewEditableValue(before) }
    public var requestedValue: ViewEditableValue? { ViewEditableValue(requested) }
    public var observedValue: ViewEditableValue? { ViewEditableValue(observed) }
    /// The helper wrote the value and read the same value back.
    public var isObservedApply: Bool { status == "success" && outcome == "appliedObserved" }
}

/// The one edit that may still be restored, with everything it was bound to when it was applied.
public struct ViewAppliedEdit: Equatable {
    /// Process lifetime of the edited app (PID, start time, executable).
    public let targetID: String
    public let captureID: String
    /// The model's capture generation at the time of the edit.
    public let generation: UInt64
    public let nodeID: String
    public let before, applied: ViewEditableValue
    public let undoToken: String
}

/// What is true now, compared against a `ViewAppliedEdit` before a restore is allowed.
public struct ViewRestoreEvidence: Equatable {
    public let targetID, captureID: String
    public let generation: UInt64
    public let nodeID: String
    /// The view's most recent read-back value, or `nil` when it is unknown.
    public let liveValue: ViewEditableValue?
    public init(targetID: String, captureID: String, generation: UInt64, nodeID: String, liveValue: ViewEditableValue?) {
        self.targetID = targetID; self.captureID = captureID; self.generation = generation
        self.nodeID = nodeID; self.liveValue = liveValue
    }
}

public enum ViewRestoreRefusal: Error, LocalizedError, Equatable, CustomStringConvertible {
    case nothingApplied, operationPending, targetChanged, captureChanged, generationChanged, nodeChanged
    case valueDiverged, authorityExpired, recaptureRequired
    public var description: String {
        switch self {
        case .nothingApplied: String(localized: "복원할 적용 기록이 없습니다.")
        case .operationPending: String(localized: "진행 중인 작업이 있습니다.")
        case .targetChanged: String(localized: "대상 앱 프로세스가 바뀌었습니다. 새로 캡처하세요.")
        case .captureChanged, .generationChanged: String(localized: "캡처가 바뀌었습니다. 새로 캡처하세요.")
        case .nodeChanged: String(localized: "적용한 뷰와 다른 뷰가 선택되어 있습니다.")
        case .valueDiverged: String(localized: "현재 값이 마지막 적용값과 다릅니다. 새로 캡처하세요.")
        case .authorityExpired: String(localized: "편집 권한이 만료되었습니다. 새로 캡처하세요.")
        case .recaptureRequired: String(localized: "결과가 불확실합니다. 새로 캡처하세요.")
        }
    }
    public var errorDescription: String? { description }
}

/// Pure state machine of one capture's edit and restore authority.
///
/// `clean → applied → restoring → restored`, and every mismatch or uncertain receipt moves to
/// `recaptureRequired`, which only `reset()` (a new capture) leaves. Nothing here retries.
public struct ViewEditLedger: Equatable {
    public enum State: Equatable {
        case clean
        case applied(ViewAppliedEdit)
        case restoring(ViewAppliedEdit)
        case restored
        case recaptureRequired(ViewRestoreRefusal)
    }
    public private(set) var state: State = .clean
    public init() {}

    public var requiresRecapture: Bool { if case .recaptureRequired = state { true } else { false } }
    public var appliedEdit: ViewAppliedEdit? { if case .applied(let edit) = state { edit } else { nil } }

    public mutating func reset() { state = .clean }
    public mutating func requireRecapture(_ reason: ViewRestoreRefusal = .recaptureRequired) { state = .recaptureRequired(reason) }

    /// Records the receipt of an edit. Restore authority exists only when the helper observed the
    /// requested value after writing it, started from the expected value and issued an undo token.
    public mutating func recordApply(_ receipt: ViewEditReceipt, command: ViewEditCommand,
                                     targetID: String, generation: UInt64, nodeID: String) {
        guard receipt.isObservedApply, let token = receipt.undoToken, !token.isEmpty,
              let observed = receipt.observedValue, observed == command.requested,
              receipt.beforeValue.map({ $0 == command.expected }) ?? true else {
            state = .recaptureRequired(receipt.outcome == "notEntered" ? .nothingApplied : .recaptureRequired); return
        }
        state = .applied(ViewAppliedEdit(targetID: targetID, captureID: command.captureID, generation: generation, nodeID: nodeID,
                                         before: command.expected, applied: observed, undoToken: token))
    }

    /// Restore is permitted only when the process lifetime, capture, generation, node and live
    /// value all equal the applied edit. This never changes state.
    public func restoreDecision(_ evidence: ViewRestoreEvidence) -> Result<ViewAppliedEdit, ViewRestoreRefusal> {
        switch state {
        case .clean, .restored: return .failure(.nothingApplied)
        case .restoring: return .failure(.operationPending)
        case .recaptureRequired(let reason): return .failure(reason)
        case .applied(let edit):
            if evidence.targetID != edit.targetID { return .failure(.targetChanged) }
            if evidence.captureID != edit.captureID { return .failure(.captureChanged) }
            if evidence.generation != edit.generation { return .failure(.generationChanged) }
            if evidence.nodeID != edit.nodeID { return .failure(.nodeChanged) }
            if evidence.liveValue != edit.applied { return .failure(.valueDiverged) }
            return .success(edit)
        }
    }

    /// Starts the restore. A refusal that proves the applied edit is no longer restorable
    /// (anything but a different selection) also ends the authority: re-capture is required.
    public mutating func beginRestore(_ evidence: ViewRestoreEvidence) throws -> ViewAppliedEdit {
        switch restoreDecision(evidence) {
        case .success(let edit): state = .restoring(edit); return edit
        case .failure(let refusal):
            if case .applied = state, refusal != .nodeChanged { state = .recaptureRequired(refusal) }
            throw refusal
        }
    }

    /// Records the receipt of a restore. Only an observed write of the original value completes it.
    public mutating func recordRestore(_ receipt: ViewEditReceipt) {
        guard case .restoring(let edit) = state else { return }
        if receipt.isObservedApply, receipt.observedValue == edit.before { state = .restored }
        else { state = .recaptureRequired(receipt.status == "undoConflict" ? .valueDiverged : .recaptureRequired) }
    }
}

/// The restore request for the helper. The undo token comes from the helper's own edit receipt.
public struct ViewRestoreCommand {
    public let operationID: UUID, captureID: String, inspection: ViewEditingGrant, undoToken: String
    public var envelope: [String: Any] {
        ["operationID": operationID.uuidString, "captureID": captureID, "inspectionID": inspection.inspectionID,
         "ownerID": inspection.ownerID, "targetEpoch": inspection.targetEpoch, "undoToken": undoToken]
    }
}

/// Main-thread state of one inspector window. It has no AppKit dependency and no side effects:
/// it never starts a capture, an edit or a process. Callers drive it and perform the work.
public final class ViewInspectorModel {
    private enum PendingKind { case edit(ViewEditCommand), restore }

    public private(set) var context: ViewInspectorContext
    public private(set) var snapshot: ViewInspectorSnapshot?
    public private(set) var phase: ViewInspectorPhase = .idle
    public private(set) var selection: String?
    /// Capture generation. Every capture start and every invalidation advances it, and results that
    /// carry an older generation are ignored.
    public private(set) var generation: UInt64 = 0
    public private(set) var pending: UUID?
    public private(set) var receipt: ViewEditReceipt?
    public private(set) var receiptNode: String?
    public private(set) var edits = ViewEditLedger()
    public var draft: (nodeID: String, value: ViewEditableValue)?

    private var forwardEditConsumed = false, pendingNode: String?, pendingKind: PendingKind?
    private var consumedSwiftUICaptures = Set<String>()
    private var liveValues: [String: ViewEditableValue] = [:]

    public init(context: ViewInspectorContext) { self.context = context }

    /// A capture is running.
    public var loading: Bool { phase == .capturing }
    /// There is no live capture; a retained snapshot is read-only.
    public var stale: Bool { phase != .ready }

    /// Drops all authority: pending work, selection, drafts, receipts and restore records.
    /// A retained snapshot stays visible but read-only.
    public func invalidate(context: ViewInspectorContext? = nil) {
        generation &+= 1; pending = nil; pendingNode = nil; pendingKind = nil; phase = .idle
        selection = nil; receipt = nil; receiptNode = nil; draft = nil; edits.reset(); liveValues.removeAll()
        if let context { self.context = context }
    }
    /// Invalidates and records why. The next explicit capture leaves this phase.
    public func fail(_ reason: String) { invalidate(); phase = .failed(reason) }

    public var canPrepareRecording: Bool {
        !stale && !loading && pending == nil && snapshot?.swiftUI?.hosts.values.contains {
            ($0.status == "empty" || $0.status == "unavailable") && $0.reason == "SwiftUI recording preparation required"
        } == true
    }

    /// Marks an explicit capture as started and returns its generation. `nil` while an operation is pending.
    public func beginCapture() -> UInt64? {
        guard pending == nil else { return nil }
        invalidate(); phase = .capturing; return generation
    }
    @discardableResult public func accept(_ snapshot: ViewInspectorSnapshot, generation: UInt64) -> Bool {
        guard self.generation == generation, snapshot.context == context, loading else { return false }
        if snapshot.swiftUI != nil {
            guard consumedSwiftUICaptures.count < 4096, consumedSwiftUICaptures.insert(snapshot.captureID).inserted else { return false }
        }
        self.snapshot = snapshot; forwardEditConsumed = false; phase = .ready; selection = nil; draft = nil
        edits.reset(); liveValues.removeAll(); return true
    }
    /// Accepts the first capture of a window: it binds the app that the capture attested.
    @discardableResult public func acceptBoundCapture(_ snapshot: ViewInspectorSnapshot, generation: UInt64) -> Bool {
        guard self.generation == generation, loading, snapshot.context.deviceID == context.deviceID,
              snapshot.context.displayID == context.displayID, snapshot.context.presentationRevision == context.presentationRevision else { return false }
        let previous = context
        context = snapshot.context
        if accept(snapshot, generation: generation) { return true }
        context = previous; return false
    }

    /// Selection is local state. It never starts a capture or touches the target app.
    public func select(_ id: String?) {
        selection = id.flatMap { id in
            guard let s = snapshot, let kind = s.kind(id) else { return nil }
            return kind == .swiftUI && (stale || loading || s.context != context) ? nil : id
        }
        if selection.flatMap({ snapshot?.kind($0) }) == .swiftUI { draft = nil }
    }

    private func liveEditing(now: Date) -> ViewEditingGrant? {
        guard !stale, !loading, pending == nil, let s = snapshot, s.context == context,
              let e = s.editing, e.expiresAt > now, ["active", "ready"].contains(e.registryState) else { return nil }
        return e
    }
    private func editTarget(_ prop: String, now: Date) -> (node: ViewNode, editing: ViewEditingGrant, token: String)? {
        guard !forwardEditConsumed, let s = snapshot, let e = liveEditing(now: now), let id = selection, let n = s.nodes[id],
              let tok = n.editToken, !tok.isEmpty, !tok.hasPrefix("swiftui:"), s.editable.contains(prop), n.editable.contains(prop),
              prop == "hidden" ? n.hidden != nil : prop == "alpha" && n.alpha != nil else { return nil }
        return (n, e, tok)
    }
    public func canEdit(_ property: String, now: Date = Date()) -> Bool { editTarget(property, now: now) != nil }

    /// Turns the draft into the single edit this capture allows. A second edit needs a new capture.
    public func beginEdit(now: Date = Date()) -> ViewEditCommand? {
        guard let d = draft, d.nodeID == selection, d.value.isValid, let t = editTarget(d.value.property, now: now), let s = snapshot else { return nil }
        let exp: ViewEditableValue = switch d.value { case .hidden: .hidden(t.node.hidden!); case .alpha: .alpha(t.node.alpha!) }
        forwardEditConsumed = true
        // The request carries the 32-bit value UIKit will read back, so the observed value can match it exactly.
        let command = ViewEditCommand(operationID: UUID(), captureID: s.captureID, inspection: t.editing,
                                      editToken: t.token, property: d.value.property, expected: exp.canonical, requested: d.value.canonical)
        pending = command.operationID; pendingNode = t.node.id; pendingKind = .edit(command)
        return command
    }

    /// Records a newer read-back of a view's edited property. A value that differs from the applied
    /// one ends the restore authority for this capture: a later matching value does not bring it back.
    public func noteLiveValue(_ value: ViewEditableValue, nodeID: String) {
        liveValues[nodeID] = value
        if let edit = edits.appliedEdit, edit.nodeID == nodeID, value != edit.applied { edits.requireRecapture(.valueDiverged) }
    }

    private func restoreEvidence() -> ViewRestoreEvidence? {
        guard let s = snapshot, let id = selection else { return nil }
        return ViewRestoreEvidence(targetID: context.targetID, captureID: s.captureID, generation: generation, nodeID: id, liveValue: liveValues[id])
    }
    /// Why a restore is or is not allowed right now.
    public func restoreAuthorization(now: Date = Date()) -> Result<ViewAppliedEdit, ViewRestoreRefusal> {
        if pending != nil { return .failure(.operationPending) }
        if case .recaptureRequired(let reason) = edits.state { return .failure(reason) }
        guard edits.appliedEdit != nil else { return .failure(.nothingApplied) }
        guard liveEditing(now: now) != nil else { return .failure(.authorityExpired) }
        guard let evidence = restoreEvidence() else { return .failure(.nodeChanged) }
        return edits.restoreDecision(evidence)
    }
    public func canRevert(now: Date = Date()) -> Bool { if case .success = restoreAuthorization(now: now) { true } else { false } }

    /// Starts the restore of the applied edit, or returns `nil` when it is refused.
    public func beginRevert(now: Date = Date()) -> ViewRestoreCommand? {
        guard pending == nil, edits.appliedEdit != nil, let s = snapshot else { return nil }
        // An expired or revoked grant never comes back: the applied edit is no longer restorable from here.
        guard let grant = liveEditing(now: now) else { edits.requireRecapture(.authorityExpired); return nil }
        // `beginRestore` ends the authority on every mismatch except a different selection.
        guard let evidence = restoreEvidence(), let edit = try? edits.beginRestore(evidence) else { return nil }
        let command = ViewRestoreCommand(operationID: UUID(), captureID: s.captureID, inspection: grant, undoToken: edit.undoToken)
        pending = command.operationID; pendingNode = selection; pendingKind = .restore
        return command
    }

    /// Accepts the receipt of the pending operation. Receipts for another operation, node or generation are ignored.
    @discardableResult public func complete(_ receipt: ViewEditReceipt, generation: UInt64, nodeID: String) -> Bool {
        guard self.generation == generation, pending?.uuidString == receipt.operationID, pendingNode == nodeID,
              snapshot?.nodes[nodeID] != nil, let kind = pendingKind else { return false }
        pending = nil; pendingNode = nil; pendingKind = nil; self.receipt = receipt; receiptNode = nodeID
        if let observed = receipt.observedValue { liveValues[nodeID] = observed } else { liveValues.removeValue(forKey: nodeID) }
        switch kind {
        case .edit(let command):
            edits.recordApply(receipt, command: command, targetID: context.targetID, generation: generation, nodeID: nodeID)
        case .restore:
            edits.recordRestore(receipt)
        }
        return true
    }
    /// The pending operation ended without a usable receipt, or was refused before it started.
    /// Either way this capture's edit and restore authority ends: re-capture is required.
    public func failOperation(generation: UInt64, reason: ViewRestoreRefusal = .recaptureRequired) {
        guard self.generation == generation, pending != nil else { return }
        pending = nil; pendingNode = nil; pendingKind = nil; edits.requireRecapture(reason)
    }
}
