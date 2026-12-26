import XCTest
import CoreFoundation
@testable import ViewInspector

/// Request framing, receipt parsing, UIKit hierarchy normalization and the supervised helper session.
final class CaptureProtocolTests: XCTestCase {
    private let fixture = EditableCapture(target: ViewCaptureTarget(pid: 42, start: [100, 123], path: "/not-an-app", deviceID: Fixture.device))
    private var target: ViewCaptureTarget { fixture.target }
    private var owner: UUID { fixture.owner }
    private var inspection: UUID { fixture.inspection }
    private var epoch: UUID { fixture.epoch }
    private var capture: UUID { fixture.capture }
    private var window: UUID { fixture.window }
    private var child: UUID { fixture.child }
    private var context: ViewEditingContext { ViewEditingContext(target: target, ownerID: owner, inspectionID: inspection, targetEpoch: epoch, captureID: capture) }
    private var identity: ViewEditIdentity { ViewEditIdentity(editToken: child, expectedParentToken: window, expectedWindowToken: window, expectedClass: "UIView") }

    private func isJSONBool(_ value: Any?) -> Bool { (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }
    private func roundTrip(_ wire: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: wire)) as? [String: Any])
    }

    private func editableResult() -> [String: Any] { fixture.result() }

    // MARK: Request framing

    func testCaptureRequestFrame() throws {
        let scope = ViewInspectionScope(deviceID: Fixture.device.lowercased(), bootIdentity: "boot", displayID: "main", presentation: "portrait", runtime: "runtime|1", generation: 3)
        let request = ViewEditableCaptureRequest(target: target, inspectionScope: scope)
        let wire = try roundTrip(ViewCaptureWire.capture(request))
        XCTAssertEqual(wire["schemaVersion"] as? Int, 2)
        XCTAssertEqual(wire["kind"] as? String, "capture")
        XCTAssertTrue(isJSONBool(wire["validationOnly"]) && wire["validationOnly"] as? Bool == false, "no request can turn on a validation route")
        XCTAssertEqual(wire["ownerID"] as? String, request.ownerID.uuidString)
        XCTAssertEqual(wire["inspectionID"] as? String, request.inspectionID.uuidString)
        XCTAssertEqual(wire["operationID"] as? String, request.operationID.uuidString)
        XCTAssertEqual(wire["sequence"] as? Int, 1)
        XCTAssertTrue(wire["targetEpoch"] is NSNull && wire["replaceCaptureID"] is NSNull)
        let wireTarget = try XCTUnwrap(wire["target"] as? [String: Any])
        XCTAssertEqual(wireTarget["pid"] as? Int, 42)
        XCTAssertEqual(wireTarget["start"] as? [Int], [100, 123])
        XCTAssertEqual(wireTarget["path"] as? String, "/not-an-app")
        XCTAssertEqual(wireTarget["deviceID"] as? String, Fixture.device)
        let wireScope = try XCTUnwrap(wire["inspectionScope"] as? [String: Any])
        XCTAssertEqual(wireScope["deviceID"] as? String, Fixture.device, "the scope device is sent in canonical upper case")
        XCTAssertEqual(wireScope["generation"] as? Int, 3)
        XCTAssertEqual(Set(wire.keys), ["schemaVersion", "kind", "target", "validationOnly", "ownerID", "inspectionID", "targetEpoch",
                                       "replaceCaptureID", "operationID", "sequence", "inspectionScope"])

        var refresh = ViewEditableCaptureRequest(target: target, replacing: context)
        let refreshed = try ViewCaptureWire.capture(refresh)
        XCTAssertEqual(refreshed["ownerID"] as? String, owner.uuidString)
        XCTAssertEqual(refreshed["inspectionID"] as? String, inspection.uuidString)
        XCTAssertEqual(refreshed["targetEpoch"] as? String, epoch.uuidString)
        XCTAssertEqual(refreshed["replaceCaptureID"] as? String, capture.uuidString)
        XCTAssertNil(refreshed["inspectionScope"])

        let otherLifetime = ViewCaptureTarget(pid: 42, start: [101, 0], path: "/not-an-app", deviceID: Fixture.device)
        refresh = ViewEditableCaptureRequest(target: otherLifetime, replacing: context)
        assertRejects("refresh across process lifetimes") { _ = try ViewCaptureWire.capture(refresh) }
        let foreign = ViewInspectionScope(deviceID: "00000000-0000-4000-8000-000000000001", bootIdentity: "boot", displayID: "main", presentation: "p", runtime: "r", generation: 1)
        assertRejects("scope of another device") { _ = try ViewCaptureWire.capture(ViewEditableCaptureRequest(target: target, inspectionScope: foreign)) }
        let malformed = [ViewCaptureTarget(pid: 0, start: [100, 1], path: "/a", deviceID: Fixture.device), ViewCaptureTarget(pid: 1, start: [100], path: "/a", deviceID: Fixture.device),
                         ViewCaptureTarget(pid: 1, start: [0, 1], path: "/a", deviceID: Fixture.device), ViewCaptureTarget(pid: 1, start: [100, 1_000_000], path: "/a", deviceID: Fixture.device),
                         ViewCaptureTarget(pid: 1, start: [100, 1], path: "relative", deviceID: Fixture.device), ViewCaptureTarget(pid: 1, start: [100, 1], path: "/a", deviceID: "device")]
        for target in malformed { assertRejects("malformed target \(target)") { _ = try ViewCaptureWire.capture(ViewEditableCaptureRequest(target: target)) } }
    }

    func testEditRevertAndReleaseFrames() throws {
        let operation = UUID(), undo = UUID()
        let hidden = try roundTrip(ViewCaptureWire.edit(ViewEditRequest(context: context, identity: identity, expected: .hidden(false), value: .hidden(true), operationID: operation, sequence: 2)))
        XCTAssertEqual(hidden["kind"] as? String, "edit")
        XCTAssertEqual(hidden["property"] as? String, "hidden")
        XCTAssertTrue(isJSONBool(hidden["value"]) && isJSONBool(hidden["expectedValue"]), "hidden stays a JSON Boolean, never 0 or 1")
        XCTAssertEqual(hidden["value"] as? Bool, true)
        XCTAssertEqual(hidden["nodeToken"] as? String, child.uuidString)
        XCTAssertEqual(hidden["expectedParentToken"] as? String, window.uuidString)
        XCTAssertEqual(hidden["expectedWindowToken"] as? String, window.uuidString)
        XCTAssertEqual(hidden["expectedClass"] as? String, "UIView")
        XCTAssertEqual(hidden["captureID"] as? String, capture.uuidString)
        XCTAssertEqual(hidden["targetEpoch"] as? String, epoch.uuidString)
        XCTAssertEqual(hidden["operationID"] as? String, operation.uuidString)
        XCTAssertEqual(hidden["sequence"] as? Int, 2)
        XCTAssertEqual(hidden["validationOnly"] as? Bool, false)

        let alpha = try roundTrip(ViewCaptureWire.edit(ViewEditRequest(context: context, identity: identity, expected: .alpha(0.5), value: .alpha(0.25), sequence: 3)))
        XCTAssertEqual(alpha["property"] as? String, "alpha")
        XCTAssertFalse(isJSONBool(alpha["value"]))
        XCTAssertEqual(alpha["value"] as? Double, 0.25)
        XCTAssertEqual(alpha["expectedValue"] as? Double, 0.5)

        let root = ViewEditIdentity(editToken: window, expectedParentToken: nil, expectedWindowToken: window, expectedClass: "UIWindow")
        XCTAssertTrue(try ViewCaptureWire.edit(ViewEditRequest(context: context, identity: root, expected: .alpha(1), value: .alpha(0), sequence: 2))["expectedParentToken"] is NSNull)

        assertRejects("mixed properties") { _ = try ViewCaptureWire.edit(ViewEditRequest(context: self.context, identity: self.identity, expected: .hidden(false), value: .alpha(0.5), sequence: 2)) }
        for bad in [Double.nan, .infinity, -0.01, 1.01] {
            XCTAssertFalse(ViewEditableValue.alpha(bad).isValid)
            assertRejects("alpha \(bad)") { _ = try ViewCaptureWire.edit(ViewEditRequest(context: self.context, identity: self.identity, expected: .alpha(1), value: .alpha(bad), sequence: 2)) }
        }
        XCTAssertTrue(ViewEditableValue.alpha(0).isValid && ViewEditableValue.alpha(1).isValid)
        // An alpha request is sent as the 32-bit value UIKit reads back (0.4 → 0.4000000059604645).
        let rounded = try ViewCaptureWire.edit(ViewEditRequest(context: context, identity: identity, expected: .alpha(1), value: .alpha(0.4), sequence: 2))
        XCTAssertEqual(rounded["value"] as? Double, Double(Float(0.4)))
        for sequence: UInt64 in [0, 4097] {
            assertRejects("sequence \(sequence)") { _ = try ViewCaptureWire.revert(ViewRevertRequest(context: self.context, undoToken: undo, sequence: sequence)) }
        }

        let revert = try ViewCaptureWire.revert(ViewRevertRequest(context: context, undoToken: undo, operationID: operation, sequence: 3))
        XCTAssertEqual(revert["kind"] as? String, "revert")
        XCTAssertEqual(revert["undoToken"] as? String, undo.uuidString)
        XCTAssertNil(revert["value"], "a restore carries no value: the helper holds the original")
        let release = try ViewCaptureWire.release(ViewReleaseRequest(context: context, reason: .targetChanged, sequence: 4))
        XCTAssertEqual(release["kind"] as? String, "release")
        XCTAssertEqual(release["reason"] as? String, "targetChanged")
    }

    func testRecordingPreparationFrame() throws {
        let scope = ViewInspectionScope(deviceID: Fixture.device, bootIdentity: "boot", displayID: "main", presentation: "portrait", runtime: "runtime|1", generation: 3)
        let wire = try ViewCaptureWire.recordingPreparation(target: target, scope: scope)
        XCTAssertEqual(wire["explicitClick"] as? Bool, true)
        XCTAssertEqual(Set(wire.keys), ["explicitClick", "target", "scope"])
        XCTAssertNil((wire["scope"] as? [String: Any])?["displayID"])
        let foreign = ViewInspectionScope(deviceID: "00000000-0000-4000-8000-000000000001", bootIdentity: "boot", displayID: "main", presentation: "p", runtime: "r", generation: 1)
        assertRejects("scope of another device") { _ = try ViewCaptureWire.recordingPreparation(target: self.target, scope: foreign) }
    }

    // MARK: Receipts

    func testMutationReceiptParsing() throws {
        let operation = UUID(), undo = UUID()
        var receipt: [String: Any] = ["status": "cleanupFailed", "operationID": operation.uuidString, "mutationOutcome": "appliedObserved",
                                      "before": false, "requested": true, "observed": true, "undoToken": undo.uuidString, "needsRefresh": true,
                                      "cleanup": ["detach": "failed"]]
        let parsed = try ViewMutationResult(receipt, operationID: operation)
        XCTAssertEqual(parsed.status, .cleanupFailed)
        XCTAssertEqual(parsed.mutationOutcome, .appliedObserved)
        XCTAssertEqual(parsed.before, .hidden(false))
        XCTAssertEqual(parsed.observed, .hidden(true))
        XCTAssertEqual(parsed.undoToken, undo)
        XCTAssertTrue(parsed.needsRefresh)
        XCTAssertFalse(parsed.cleanupVerified)
        assertRejects("receipt of another operation") { _ = try ViewMutationResult(receipt, operationID: UUID()) }

        receipt["cleanup"] = ["detach": "success", "childrenReaped": true, "recovery": ["verified": true]]
        receipt["before"] = 1.0; receipt["requested"] = 0.25; receipt["observed"] = 0.25
        let alpha = try ViewMutationResult(receipt, operationID: operation)
        XCTAssertTrue(alpha.cleanupVerified)
        XCTAssertEqual(alpha.observed, .alpha(0.25))
        receipt["observed"] = 2.0
        assertRejects("out-of-range observed value") { _ = try ViewMutationResult(receipt, operationID: operation) }
        receipt["observed"] = 0.25; receipt["undoToken"] = "not-a-uuid"
        assertRejects("malformed undo token") { _ = try ViewMutationResult(receipt, operationID: operation) }
        receipt["undoToken"] = NSNull(); receipt["mutationOutcome"] = "guessed"
        assertRejects("unknown outcome") { _ = try ViewMutationResult(receipt, operationID: operation) }
        receipt["mutationOutcome"] = "notEntered"; receipt["needsRefresh"] = 1
        assertRejects("numeric needsRefresh") { _ = try ViewMutationResult(receipt, operationID: operation) }
        assertRejects("unknown status") { _ = try ViewCaptureResult(["status": "invented"]) }

        let uncertain = ViewCaptureWire.uncertainReceipt(for: ["operationID": operation.uuidString, "value": true], message: "lost", evidence: "/evidence")
        let typed = try ViewMutationResult(uncertain, operationID: operation)
        XCTAssertEqual(typed.status, .cleanupFailed)
        XCTAssertEqual(typed.mutationOutcome, .uncertain)
        XCTAssertTrue(typed.needsRefresh && !typed.cleanupVerified && typed.undoToken == nil)
    }

    // MARK: UIKit hierarchy normalization

    func testDebugHierarchyNormalization() throws {
        func capture(_ windows: [Any]) throws -> [String: Any] {
            try ViewHierarchySnapshot.debugHierarchy(groups: ["com.apple.UIKit.UIWindow": ["debugHierarchyObjects": windows]],
                                                     pid: 42, captureID: "fixture", capturedAt: "fixture-time")
        }
        let leaf: [String: Any] = ["objectID": "child", "className": "UIView", "properties": [
            ["propertyName": "frame", "propertyValue": ["0x1p+1", "0x1p+2", "0x1p+5", "0x1p+6"]],
            ["propertyName": "hidden", "propertyValue": "1"], ["propertyName": "alpha", "propertyValue": "0x1p-1"]]]
        let root: [String: Any] = ["objectID": "window", "className": "UIWindow", "childGroup": ["debugHierarchyObjects": [leaf]]]
        let snapshot = try capture([root])
        let roots = try XCTUnwrap(snapshot["roots"] as? [[String: Any]])
        let children = try XCTUnwrap(roots[0]["children"] as? [[String: Any]])
        XCTAssertEqual(children[0]["parentID"] as? String, "window")
        XCTAssertEqual(children[0]["siblingIndex"] as? Int, 0)
        XCTAssertEqual(children[0]["frame"] as? [Double], [2, 4, 32, 64])
        XCTAssertEqual(children[0]["hidden"] as? Bool, true)
        XCTAssertEqual(children[0]["alpha"] as? Double, 0.5)
        XCTAssertTrue(children[0]["editToken"] is NSNull && snapshot["editing"] is NSNull, "a read-only capture grants no edit authority")
        XCTAssertEqual((children[0]["editableProperties"] as? [String])?.isEmpty, true)
        XCTAssertEqual((children[0]["properties"] as? [[String: Any]])?.count, 3)
        XCTAssertTrue(children[0]["children"] is NSNull, "missing children are unknown, not an invented empty subtree")
        XCTAssertTrue(snapshot["screenGeometry"] is NSNull, "a superview frame never becomes a screen rectangle")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(snapshot))

        XCTAssertEqual((try capture([])["roots"] as? [[String: Any]])?.isEmpty, true)
        assertRejects("duplicate identities") { _ = try capture([root, root]) }
        assertRejects("missing window group") { _ = try ViewHierarchySnapshot.debugHierarchy(groups: [:], pid: 42, captureID: "fixture", capturedAt: "fixture-time") }
        assertRejects("invalid child group") { _ = try capture([["objectID": "w", "className": "UIWindow", "childGroup": "broken"]]) }

        let text = ViewHierarchySnapshot.text(groups: ["com.apple.UIKit.UIWindow": ["debugHierarchyObjects": [root]]], pid: 42, query: "UIView", seconds: 1)
        XCTAssertTrue(text.contains("UIView") && text.contains("2,4 32×64") && text.contains("unverified"), text)
    }

    func testEditableSnapshotNormalization() throws {
        var result = editableResult()
        let snapshot = try ViewHierarchySnapshot.editable(result: result, target: target.json)
        let assets = try XCTUnwrap(snapshot["assets"] as? [String: [String: Any]])
        XCTAssertEqual(assets.count, 2)
        XCTAssertEqual(Set(assets.values.compactMap { $0["nodeID"] as? String }), [window.uuidString, child.uuidString])
        XCTAssertTrue(assets.values.allSatisfy { $0["descendantContent"] as? String == "unknown" })
        XCTAssertTrue((snapshot["editing"] as? [String: Any])?["expiresAt"] is String)
        let roots = try XCTUnwrap(snapshot["roots"] as? [[String: Any]])
        let selected = try XCTUnwrap((roots[0]["children"] as? [[String: Any]])?.first)
        XCTAssertEqual(selected["editToken"] as? String, child.uuidString)
        XCTAssertEqual(selected["parentID"] as? String, window.uuidString)
        XCTAssertEqual(selected["windowToken"] as? String, window.uuidString)
        XCTAssertEqual(selected["alpha"] as? Double, 0.5)
        let assetID = try XCTUnwrap(selected["assetID"] as? String)
        XCTAssertEqual(assets[assetID]?["nodeID"] as? String, child.uuidString)
        XCTAssertEqual(try ViewEditIdentity(node: selected), identity)
        XCTAssertEqual(try ViewEditingContext(target: target, result: ViewCaptureResult(result)), context)

        // The typed model accepts exactly what the normalizer produced.
        var content = result; content["snapshot"] = snapshot
        let bound = ViewInspectorContext(deviceID: Fixture.device, displayID: "main", targetID: ViewInspectorContext.targetID(for: target), targetLabel: "Sample", presentationRevision: 1)
        let parsed = try ViewInspectorSnapshot.parse(content, context: bound)
        XCTAssertEqual(parsed.nodes.count, 2)
        XCTAssertEqual(parsed.editing?.inspectionID, inspection.uuidString)
        XCTAssertEqual(parsed.nodes[child.uuidString]?.alpha, 0.5)

        var joins = try XCTUnwrap(result["textureJoins"] as? [String: [String: Any]])
        joins["0x2"]?["nodeToken"] = window.uuidString; result["textureJoins"] = joins
        XCTAssertEqual((try ViewHierarchySnapshot.editable(result: result, target: target.json)["assets"] as? [String: Any])?.isEmpty, true, "an ambiguous join grants no texture")
        joins["0x2"]?["nodeToken"] = child.uuidString; joins["0x2"]?["className"] = "OtherClass"; result["textureJoins"] = joins
        XCTAssertEqual((try ViewHierarchySnapshot.editable(result: result, target: target.json)["assets"] as? [String: Any])?.count, 1, "a class mismatch never joins a texture")

        result = editableResult(); result["cleanup"] = ["childrenReaped": true, "detach": "failed", "recovery": ["verified": true]]
        assertRejects("tokens after a failed cleanup") { _ = try ViewHierarchySnapshot.editable(result: result, target: self.target.json) }
        result = editableResult(); var nodes = try XCTUnwrap(result["editableNodes"] as? [[String: Any]])
        nodes[1]["hidden"] = 1; result["editableNodes"] = nodes
        assertRejects("numeric hidden") { _ = try ViewHierarchySnapshot.editable(result: result, target: self.target.json) }
        nodes[1]["hidden"] = false; nodes[1]["parentToken"] = child.uuidString; result["editableNodes"] = nodes
        assertRejects("cyclic registry") { _ = try ViewHierarchySnapshot.editable(result: result, target: self.target.json) }

        result = editableResult(); result["validationOnly"] = true
        assertRejects("a validation-only result grants no editing context") { _ = try ViewEditingContext(target: self.target, result: ViewCaptureResult(result)) }
        result = editableResult(); result["target"] = ViewCaptureTarget(pid: 43, start: [100, 123], path: "/not-an-app", deviceID: Fixture.device).json
        assertRejects("a result for another process grants no editing context") { _ = try ViewEditingContext(target: self.target, result: ViewCaptureResult(result)) }
    }

    // MARK: Supervised session

    func testSessionWritesPrivateRequestsAndKeepsEvidenceOnlyOnFailure() throws {
        let scratch = try Fixture.scratch("session"); defer { try? FileManager.default.removeItem(at: scratch) }
        let success = editableResult()
        var seen: [(arguments: [String], wire: [String: Any], mode: Int)] = []
        var response: [String: Any] = success
        let session = ViewCaptureSession(resources: { throw TestFailure("the launcher replaces the helper") }, scratchRoot: scratch) { arguments, folder, _ in
            let file = URL(fileURLWithPath: arguments[1])
            XCTAssertEqual(file.deletingLastPathComponent().path, folder.path)
            let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let mode = (try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
            seen.append((arguments, wire, mode))
            return response
        }
        func folders() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: scratch.path) }

        XCTAssertTrue(Thread.isMainThread)
        assertRejects("capture on the main thread") { _ = try session.capture(ViewEditableCaptureRequest(target: self.target)) }
        XCTAssertTrue(seen.isEmpty, "the main thread never reaches the helper")

        let request = ViewEditableCaptureRequest(target: target)
        let captured = try offMain { try session.capture(request) }
        XCTAssertEqual(captured.status, .success)
        XCTAssertNotNil(captured.content["snapshot"] as? [String: Any], "a successful capture carries the normalized snapshot")
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen[0].arguments.first, "--capture")
        XCTAssertEqual(seen[0].wire["kind"] as? String, "capture")
        XCTAssertEqual(seen[0].wire["operationID"] as? String, request.operationID.uuidString)
        XCTAssertEqual(seen[0].mode, 0o700, "the request directory is private")
        XCTAssertEqual(try folders(), [], "a verified success leaves no files")

        let operation = UUID()
        response = ["schemaVersion": 2, "status": "conflict", "operationID": operation.uuidString, "mutationOutcome": "notEntered",
                    "needsRefresh": true, "before": NSNull(), "requested": true, "observed": NSNull(), "undoToken": NSNull(), "cleanup": [String: Any]()]
        let edit = ViewEditRequest(context: context, identity: identity, expected: .hidden(false), value: .hidden(true), operationID: operation, sequence: 2)
        let refused = try offMain { try session.edit(edit) }
        XCTAssertEqual(refused.status, .conflict)
        XCTAssertEqual(refused.mutationOutcome, .notEntered)
        let evidence = try XCTUnwrap(refused.content["evidenceDirectory"] as? String)
        XCTAssertTrue(FileManager.default.fileExists(atPath: evidence + "/request.json"), "evidence is kept for every outcome that is not a verified success")
        XCTAssertEqual(seen[1].wire["kind"] as? String, "edit")

        // A capture whose payload cannot be normalized is reported as invalid, never as success.
        response = success; response["editableNodes"] = "broken"
        let invalid = try offMain { try session.capture(ViewEditableCaptureRequest(target: self.target)) }
        XCTAssertEqual(invalid.status, .invalidResponse)
        XCTAssertNil(invalid.content["snapshot"])
    }

    func testSessionReportsAnUnsupervisedHelperAsUncertain() throws {
        let scratch = try Fixture.scratch("session-lost"); defer { try? FileManager.default.removeItem(at: scratch) }
        let session = ViewCaptureSession(scratchRoot: scratch) { _, _, _ in throw ViewInspectorError("supervisor exceeded its deadline") }
        let operation = UUID()
        let request = ViewRevertRequest(context: context, undoToken: UUID(), operationID: operation, sequence: 3)
        let receipt = try offMain { try session.revert(request) }
        XCTAssertEqual(receipt.status, .cleanupFailed)
        XCTAssertEqual(receipt.mutationOutcome, .uncertain)
        XCTAssertTrue(receipt.needsRefresh, "an unverified end always requires a new capture")
        XCTAssertFalse(receipt.cleanupVerified)
        XCTAssertNotNil(receipt.content["evidenceDirectory"])
    }

    func testHelperEnvironmentDropsInterpreterAndLoaderOverrides() {
        let filtered = ViewCaptureSession.helperEnvironment([
            "PATH": "/usr/bin", "HOME": "/Users/tester", "PYTHONPATH": "/elsewhere", "PYTHONSTARTUP": "/elsewhere/start.py",
            "DYLD_INSERT_LIBRARIES": "/elsewhere/lib.dylib", "DYLD_LIBRARY_PATH": "/elsewhere", "GESTUREHUB_VI_RESIDENT_WORKER": "1"])
        XCTAssertEqual(filtered, ["PATH": "/usr/bin", "HOME": "/Users/tester"])
    }
}
