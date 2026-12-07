import Foundation

/// The process a capture or an edit addresses. It is the wire form of `ViewTargetIdentity`.
public struct ViewCaptureTarget: Equatable {
    public let pid: Int32, start: [UInt64], path: String, deviceID: String
    public init(pid: Int32, start: [UInt64], path: String, deviceID: String) {
        self.pid = pid; self.start = start; self.path = path; self.deviceID = deviceID
    }
    public init(_ identity: ViewTargetIdentity) {
        self.init(pid: identity.pid, start: identity.start, path: identity.path, deviceID: identity.deviceID)
    }
    public var json: [String: Any] { ["pid": pid, "start": start, "path": path, "deviceID": deviceID.uppercased()] }
    /// PID and start time: the same process lifetime, whatever else changed.
    public func hasSameLifetime(as other: ViewCaptureTarget) -> Bool { pid == other.pid && start == other.start }
    var isWellFormed: Bool {
        pid > 0 && start.count == 2 && start[0] > 0 && start[1] < 1_000_000 && path.hasPrefix("/") && !path.contains("\0")
            && UUID(uuidString: deviceID) != nil
    }
}

/// Thread-safe cancellation flag shared between the caller and one helper run.
public final class ViewCaptureCancellation {
    private let lock = NSLock(); private var value = false
    public init() {}
    public func cancel() { lock.withLock { value = true } }
    public var isCancelled: Bool { lock.withLock { value } }
}

public enum ViewCaptureStatus: String {
    case success, unavailable, unsupported, cancelled, timeout, invalidRequest, invalidResponse
    case identityUnknown, identityChanged, targetUnavailable, ownershipFailed, expressionError, cleanupFailed, failed
    case noChange, rejected, conflict, expired, busy, outcomeUncertain, resultUnavailable, undoConflict
    case ownershipConflict, keyCollision, capacityExceeded, unsafeEntry
}

/// A helper result with a known status. `content` is the JSON object the helper returned,
/// plus `snapshot` after a successful capture.
public struct ViewCaptureResult {
    public let status: ViewCaptureStatus, content: [String: Any]
    public init(_ content: [String: Any]) throws {
        guard let raw = content["status"] as? String, let status = ViewCaptureStatus(rawValue: raw),
              JSONSerialization.isValidJSONObject(content) else { throw ViewInspectorError("Invalid view capture result.") }
        self.status = status; self.content = content
    }
    /// Set when the helper refused the app because of its startup path.
    public var entryPathRefusal: ViewTargetEligibility.Refusal? { ViewTargetEligibility.entryPathRefusal(in: content) }
}

/// The only two values an edit can write.
public enum ViewEditableValue: Equatable {
    case hidden(Bool), alpha(Double)
    public var property: String { if case .hidden = self { return "hidden" }; return "alpha" }
    public var json: Any { switch self { case .hidden(let v): return v; case .alpha(let v): return v } }
    public var isValid: Bool { if case .alpha(let n) = self { return n.isFinite && (0...1).contains(n) }; return true }
    /// The value UIKit stores and reads back. `UIView.alpha` is kept as the layer's 32-bit opacity, so a request for
    /// 0.4 reads back as 0.4000000059604645 and the helper's exact read-back check reported `outcomeUncertain`
    /// (live run on an iOS 27.2 Simulator). Requests are rounded to that 32-bit value before they are sent.
    public var canonical: ViewEditableValue {
        if case .alpha(let n) = self, n.isFinite { return .alpha(Double(Float(n))) }
        return self
    }

    /// Decodes a receipt value: a JSON Boolean is `hidden`, a finite number in 0...1 is `alpha`.
    public init?(json raw: Any?) {
        guard let n = raw as? NSNumber else { return nil }
        if n.isJSONBool { self = .hidden(n.boolValue); return }
        guard n.doubleValue.isFinite, (0...1).contains(n.doubleValue) else { return nil }
        self = .alpha(n.doubleValue)
    }
}

/// Everything that authorizes edits against one capture: the process lifetime and the owner,
/// inspection, epoch and capture IDs the helper attested.
public struct ViewEditingContext: Equatable {
    public let target: ViewCaptureTarget
    public let ownerID, inspectionID, targetEpoch, captureID: UUID
    public init(target: ViewCaptureTarget, ownerID: UUID, inspectionID: UUID, targetEpoch: UUID, captureID: UUID) {
        self.target = target; self.ownerID = ownerID; self.inspectionID = inspectionID
        self.targetEpoch = targetEpoch; self.captureID = captureID
    }
    /// Accepts a capture result only when it attests the requested target and carries all four IDs.
    public init(target: ViewCaptureTarget, result: ViewCaptureResult) throws {
        let c = result.content
        guard let o = c.jsonUUID("ownerID"), let i = c.jsonUUID("inspectionID"),
              let e = c.jsonUUID("targetEpoch"), let id = c.jsonUUID("captureID"),
              c["validationOnly"] as? Bool == false, let ret = c["target"] as? [String: Any],
              NSDictionary(dictionary: ret).isEqual(to: target.json) else {
            throw ViewInspectorError("Editable result does not attest the requested target and generation.")
        }
        self.init(target: target, ownerID: o, inspectionID: i, targetEpoch: e, captureID: id)
    }
}

/// Identity of one editable node inside one capture. The token is opaque and is never an address.
public struct ViewEditIdentity: Equatable {
    public let editToken: UUID, expectedParentToken: UUID?, expectedWindowToken: UUID, expectedClass: String
    public init(editToken: UUID, expectedParentToken: UUID?, expectedWindowToken: UUID, expectedClass: String) {
        self.editToken = editToken; self.expectedParentToken = expectedParentToken
        self.expectedWindowToken = expectedWindowToken; self.expectedClass = expectedClass
    }
    /// Builds the identity from a snapshot node.
    public init(node: [String: Any]) throws {
        guard let token = node.jsonUUID("editToken"), let win = node.jsonUUID("windowToken"),
              let name = node["className"] as? String, !name.isEmpty, name.utf8.count <= 512 else {
            throw ViewInspectorError("Selected node has no editable identity.")
        }
        let parent: UUID?
        if node["parentID"] is NSNull { parent = nil }
        else if let v = node.jsonUUID("parentID") { parent = v }
        else { throw ViewInspectorError("Selected node has invalid parent identity.") }
        self.init(editToken: token, expectedParentToken: parent, expectedWindowToken: win, expectedClass: name)
    }
}

/// A capture that also registers editable nodes. `replacing` refreshes an existing inspection.
public struct ViewEditableCaptureRequest {
    public var inspectionScope: ViewInspectionScope?
    public let target: ViewCaptureTarget
    public var ownerID = UUID(), inspectionID = UUID(), operationID = UUID(), sequence: UInt64 = 1
    public var replacing: ViewEditingContext?
    public init(target: ViewCaptureTarget, inspectionScope: ViewInspectionScope? = nil, replacing: ViewEditingContext? = nil) {
        self.target = target; self.inspectionScope = inspectionScope; self.replacing = replacing
    }
}
public struct ViewEditRequest {
    public let context: ViewEditingContext, identity: ViewEditIdentity
    /// The value the capture showed. The helper refuses the edit when the live value differs.
    public let expected: ViewEditableValue
    public let value: ViewEditableValue
    public var operationID: UUID
    public let sequence: UInt64
    public init(context: ViewEditingContext, identity: ViewEditIdentity, expected: ViewEditableValue,
                value: ViewEditableValue, operationID: UUID = UUID(), sequence: UInt64) {
        self.context = context; self.identity = identity; self.expected = expected.canonical
        self.value = value.canonical; self.operationID = operationID; self.sequence = sequence
    }
}
public struct ViewRevertRequest {
    public let context: ViewEditingContext, undoToken: UUID
    public var operationID: UUID
    public let sequence: UInt64
    public init(context: ViewEditingContext, undoToken: UUID, operationID: UUID = UUID(), sequence: UInt64) {
        self.context = context; self.undoToken = undoToken; self.operationID = operationID; self.sequence = sequence
    }
}
public enum ViewReleaseReason: String { case close, refresh, expired, cancel, targetChanged }
public struct ViewReleaseRequest {
    public let context: ViewEditingContext, reason: ViewReleaseReason
    public var operationID: UUID
    public let sequence: UInt64
    public init(context: ViewEditingContext, reason: ViewReleaseReason, operationID: UUID = UUID(), sequence: UInt64) {
        self.context = context; self.reason = reason; self.operationID = operationID; self.sequence = sequence
    }
}
public enum ViewMutationOutcome: String { case notEntered, appliedObserved, enteredUnverified, uncertain, notApplicable }

/// A typed edit, revert or release receipt. It is accepted only for the operation that was sent.
public struct ViewMutationResult {
    public let status: ViewCaptureStatus, operationID: UUID, mutationOutcome: ViewMutationOutcome
    public let before, requested, observed: ViewEditableValue?, undoToken: UUID?
    public let needsRefresh: Bool, cleanup: [String: Any], content: [String: Any]
    public init(_ content: [String: Any], operationID: UUID) throws {
        let parsed = try ViewCaptureResult(content)
        guard let respID = content.jsonUUID("operationID"), respID == operationID,
              let outcome = (content["mutationOutcome"] as? String).flatMap(ViewMutationOutcome.init(rawValue:)),
              let refresh = content["needsRefresh"] as? NSNumber, refresh.isJSONBool,
              let cleanup = content["cleanup"] as? [String: Any] else { throw ViewInspectorError("Invalid edit receipt identity or outcome.") }
        func typed(_ k: String) throws -> ViewEditableValue? {
            guard let raw = content[k], !(raw is NSNull) else { return nil }
            guard let value = ViewEditableValue(json: raw) else { throw ViewInspectorError("Invalid typed edit receipt value.") }
            return value
        }
        status = parsed.status; self.operationID = respID; mutationOutcome = outcome
        before = try typed("before"); requested = try typed("requested"); observed = try typed("observed")
        if content["undoToken"] is String {
            guard let u = content.jsonUUID("undoToken") else { throw ViewInspectorError("Invalid server undo token.") }
            undoToken = u
        } else { undoToken = nil }
        needsRefresh = refresh.boolValue; self.cleanup = cleanup; self.content = content
    }
    /// The helper detached, the app runs again and the helper's own children are gone.
    public var cleanupVerified: Bool {
        cleanup["detach"] as? String == "success" && cleanup["childrenReaped"] as? Bool == true
            && (cleanup["recovery"] as? [String: Any])?["verified"] as? Bool == true
    }
}

/// Builds the schema-2 request objects the helper accepts. Pure functions, so the framing is testable.
/// There is no field that turns on a validation or fixture route: `validationOnly` is always `false`.
public enum ViewCaptureWire {
    public static let schemaVersion = 2

    static func null(_ value: String?) -> Any { value ?? NSNull() }

    public static func capture(_ req: ViewEditableCaptureRequest) throws -> [String: Any] {
        guard req.target.isWellFormed else { throw ViewInspectorError("Invalid view capture target.") }
        if let old = req.replacing, old.target != req.target {
            throw ViewInspectorError("Refresh target lifetime differs from the existing inspection.")
        }
        var wire: [String: Any] = [
            "schemaVersion": schemaVersion, "kind": "capture", "target": req.target.json, "validationOnly": false,
            "ownerID": (req.replacing?.ownerID ?? req.ownerID).uuidString,
            "inspectionID": (req.replacing?.inspectionID ?? req.inspectionID).uuidString,
            "targetEpoch": null(req.replacing?.targetEpoch.uuidString),
            "replaceCaptureID": null(req.replacing?.captureID.uuidString),
            "operationID": req.operationID.uuidString, "sequence": req.sequence]
        if let scope = req.inspectionScope {
            guard scope.deviceID.uppercased() == req.target.deviceID.uppercased() else {
                throw ViewInspectorError("Inspection scope belongs to another device.")
            }
            var scopeWire = scope.wire; scopeWire["deviceID"] = scope.deviceID.uppercased()
            wire["inspectionScope"] = scopeWire
        }
        return wire
    }
    static func mutation(_ ctx: ViewEditingContext, kind: String, operationID: UUID, sequence: UInt64, extra: [String: Any]) throws -> [String: Any] {
        guard ctx.target.isWellFormed, (1...4096).contains(sequence) else { throw ViewInspectorError("Invalid edit context or sequence.") }
        var wire: [String: Any] = [
            "schemaVersion": schemaVersion, "kind": kind, "target": ctx.target.json, "validationOnly": false,
            "ownerID": ctx.ownerID.uuidString, "inspectionID": ctx.inspectionID.uuidString, "targetEpoch": ctx.targetEpoch.uuidString,
            "captureID": ctx.captureID.uuidString, "operationID": operationID.uuidString, "sequence": sequence]
        wire.merge(extra) { _, new in new }
        return wire
    }
    public static func edit(_ req: ViewEditRequest) throws -> [String: Any] {
        guard req.expected.isValid, req.value.isValid, req.expected.property == req.value.property else {
            throw ViewInspectorError("Edit requires matching hidden Boolean or finite alpha values in 0...1.")
        }
        return try mutation(req.context, kind: "edit", operationID: req.operationID, sequence: req.sequence, extra: [
            "nodeToken": req.identity.editToken.uuidString, "expectedParentToken": null(req.identity.expectedParentToken?.uuidString),
            "expectedWindowToken": req.identity.expectedWindowToken.uuidString, "expectedClass": req.identity.expectedClass,
            "property": req.value.property, "expectedValue": req.expected.json, "value": req.value.json])
    }
    public static func revert(_ req: ViewRevertRequest) throws -> [String: Any] {
        try mutation(req.context, kind: "revert", operationID: req.operationID, sequence: req.sequence,
                     extra: ["undoToken": req.undoToken.uuidString])
    }
    public static func release(_ req: ViewReleaseRequest) throws -> [String: Any] {
        try mutation(req.context, kind: "release", operationID: req.operationID, sequence: req.sequence,
                     extra: ["reason": req.reason.rawValue])
    }
    /// Sent only after an explicit click on the recording button.
    public static func recordingPreparation(target: ViewCaptureTarget, scope: ViewInspectionScope) throws -> [String: Any] {
        guard target.isWellFormed, scope.deviceID.uppercased() == target.deviceID.uppercased() else {
            throw ViewInspectorError("Invalid recording preparation target or scope.")
        }
        return ["explicitClick": true, "target": target.json, "scope": scope.recordingWire]
    }
    /// The receipt reported when the helper could not be supervised to a verified end.
    static func uncertainReceipt(for wire: [String: Any], message: String, evidence: String) -> [String: Any] {
        ["schemaVersion": schemaVersion, "status": "cleanupFailed", "operationID": wire["operationID"] ?? NSNull(),
         "mutationOutcome": "uncertain", "setterEntered": false, "needsRefresh": true, "before": NSNull(),
         "requested": wire["value"] ?? NSNull(), "observed": NSNull(), "undoToken": NSNull(),
         "cleanup": ["verified": false], "message": message, "evidenceDirectory": evidence]
    }
}
