import XCTest
@testable import ViewInspector

/// Typed snapshot parsing for UIKit nodes, textures and the SwiftUI graph section.
final class SnapshotParsingTests: XCTestCase {
    private let context = Fixture.context

    func testUIKitSnapshotRejectsMalformedHierarchies() throws {
        let snapshot = try Fixture.snapshot()
        XCTAssertEqual(snapshot.order, ["a", "b"])
        XCTAssertEqual(snapshot.nodes["a"]?.corners.count, 4)
        XCTAssertEqual(snapshot.editable, ["hidden", "alpha"])
        XCTAssertTrue(snapshot.visibleIDs(query: "missing").isEmpty)
        XCTAssertEqual(snapshot.visibleIDs(query: ""), ["a", "b"])

        assertRejects("duplicate IDs") { _ = try ViewInspectorSnapshot.parse(Fixture.envelope([Fixture.node("a"), Fixture.node("a")]), context: self.context) }
        var bad = Fixture.node("a"); bad["parentID"] = "self"
        assertRejects("parent mismatch") { _ = try ViewInspectorSnapshot.parse(Fixture.envelope([bad]), context: self.context) }
        bad = Fixture.node("a"); bad["geometry"] = ["coordinateSpace": "superview", "corners": [[0.0, 0.0], [1, 0], [1, 1], [0, 1]]]
        assertRejects("wrong coordinate space") { _ = try ViewInspectorSnapshot.parse(Fixture.envelope([bad]), context: self.context) }
        bad = Fixture.node("a"); bad["geometry"] = ["coordinateSpace": "UIScreen.fixedCoordinateSpace points", "corners": [[Double.nan, 0.0], [1, 0], [1, 1], [0, 1]]]
        assertRejects("nonfinite geometry") { _ = try ViewInspectorSnapshot.parse(Fixture.envelope([bad]), context: self.context) }
        bad = Fixture.node("a"); bad["alpha"] = 1.5
        assertRejects("alpha out of range") { _ = try ViewInspectorSnapshot.parse(Fixture.envelope([bad]), context: self.context) }
        bad = Fixture.node("swiftui:capture:host:0")
        assertRejects("UIKit node in the SwiftUI namespace") { _ = try ViewInspectorSnapshot.parse(Fixture.envelope([bad]), context: self.context) }

        var nested = Fixture.node("leaf")
        for i in (0..<130).reversed() {
            nested["parentID"] = "depth-\(i)"
            var parent = Fixture.node("depth-\(i)"); parent["children"] = [nested]; nested = parent
        }
        assertRejects("hierarchy depth bound") { _ = try ViewInspectorSnapshot.parse(Fixture.envelope([nested]), context: self.context) }
    }

    func testTextureAssetsAreBoundedAndJoinedToTheirCapture() throws {
        var images = Fixture.envelope([Fixture.node("a", asset: "one"), Fixture.node("b", asset: "two")])
        images["assets"] = ["one": Fixture.asset("a"), "two": Fixture.asset("b")]
        XCTAssertEqual(try ViewInspectorSnapshot.parse(images, context: context).assets.count, 2, "identical images on distinct nodes are valid")

        var raw = Fixture.asset("a"); raw["data"] = "not PNG"
        assertRejects("malformed PNG") { _ = try ViewTextureAsset.parse("one", raw, captureID: "capture") }
        raw = Fixture.asset("a"); raw["pixelWidth"] = 4097
        assertRejects("declared dimension mismatch") { _ = try ViewTextureAsset.parse("one", raw, captureID: "capture") }
        raw = Fixture.asset("a"); raw["data"] = String(repeating: "A", count: 6 * 1024 * 1024)
        assertRejects("oversized data before decoding") { _ = try ViewTextureAsset.parse("one", raw, captureID: "capture") }
        raw = Fixture.asset("a"); raw["captureID"] = "other"
        assertRejects("asset of another capture") { _ = try ViewTextureAsset.parse("one", raw, captureID: "capture") }

        var many: [String: [String: Any]] = [:]
        for i in 0..<65 { many[String(i)] = Fixture.asset("a") }
        images["assets"] = many
        assertRejects("image count limit") { _ = try ViewInspectorSnapshot.parse(images, context: self.context) }

        // Header-only oversized descriptors fail on the aggregate budget before any pixel is decoded.
        var bigBytes = try XCTUnwrap(Data(base64Encoded: Fixture.png))
        for offset in [16, 20] { bigBytes.replaceSubrange(offset..<offset + 4, with: [0, 0, 16, 0]) }
        var budgetNodes: [[String: Any]] = [], budgetAssets: [String: [String: Any]] = [:]
        for i in 0..<3 {
            let id = "budget-\(i)"; budgetNodes.append(Fixture.node(id, asset: id))
            var asset = Fixture.asset(id); asset["data"] = bigBytes.base64EncodedString(); asset["pixelWidth"] = 4096; asset["pixelHeight"] = 4096
            budgetAssets[id] = asset
        }
        var budget = Fixture.envelope(budgetNodes); budget["assets"] = budgetAssets
        assertRejects("aggregate decoded budget") { _ = try ViewInspectorSnapshot.parse(budget, context: self.context) }
    }

    func testSwiftUIGraphNormalization() throws {
        let raw = Fixture.swiftUIEnvelope()
        let snapshot = try ViewInspectorSnapshot.parse(raw, context: context)
        let graph = try XCTUnwrap(snapshot.swiftUI)
        XCTAssertEqual(graph.nodes.count, 5)
        XCTAssertEqual(graph.order, (0..<5).map { "swiftui:capture:host:\($0)" })
        XCTAssertEqual(snapshot.nodes.count, 1, "SwiftUI nodes never enter the UIKit registry")
        XCTAssertTrue(graph.nodes.values.allSatisfy { snapshot.nodes[$0.id] == nil })
        XCTAssertEqual(graph.hosts["host"]?.roots, ["swiftui:capture:host:0", "swiftui:capture:host:4"])
        XCTAssertEqual(snapshot.children("host"), ["swiftui:capture:host:0", "swiftui:capture:host:4"], "graph roots hang under their hosting view")
        XCTAssertEqual(graph.nodes["swiftui:capture:host:0"]?.children, ["swiftui:capture:host:1", "swiftui:capture:host:2"])
        XCTAssertEqual(graph.nodes["swiftui:capture:host:3"]?.depth, 3)
        XCTAssertEqual(snapshot.parent("swiftui:capture:host:3"), "swiftui:capture:host:2")
        XCTAssertEqual(snapshot.kind("swiftui:capture:host:3"), .swiftUI)
        XCTAssertEqual(snapshot.kind("host"), .uiKit)
        XCTAssertFalse(snapshot.paintsTexture("swiftui:capture:host:3"), "SwiftUI nodes are tree-only: they have no texture and no geometry")
        XCTAssertEqual(snapshot.visibleIDs(query: "SYNTHETIC text 3"), ["host", "swiftui:capture:host:0", "swiftui:capture:host:2", "swiftui:capture:host:3"],
                       "a property match keeps its ancestors")
        XCTAssertTrue(snapshot.title("swiftui:capture:host:1").hasPrefix("SwiftUI · "))

        for state in ["empty", "unavailable", "error", "overbudget"] {
            let parsed = try ViewInspectorSnapshot.parse(Fixture.alterHost(raw) { $0["status"] = state; $0["nodes"] = [[String: Any]]() }, context: context)
            XCTAssertEqual(parsed.swiftUI?.hosts["host"]?.status, state)
            XCTAssertEqual(parsed.swiftUI?.nodes.isEmpty, true, "a \(state) graph reports its state and no nodes")
        }
    }

    func testSwiftUIGraphRejectsInconsistentSections() throws {
        let raw = Fixture.swiftUIEnvelope()
        func rejectHost(_ name: String, _ change: @escaping (inout [String: Any]) -> Void) {
            assertRejects(name) { _ = try ViewInspectorSnapshot.parse(Fixture.alterHost(raw, change), context: self.context) }
        }
        func nodes(_ host: inout [String: Any], _ change: (inout [[String: Any]]) -> Void) {
            var list = host["nodes"] as! [[String: Any]]; change(&list); host["nodes"] = list
        }
        rejectHost("scene mismatch") { $0["sceneID"] = "foreign-scene" }
        rejectHost("unknown hosting view") { $0["hostingNodeID"] = "other" }
        rejectHost("available but empty") { $0["nodes"] = [[String: Any]]() }
        rejectHost("nodes on a failed graph") { $0["status"] = "error" }
        rejectHost("node of another capture") { nodes(&$0) { $0[0]["id"] = "swiftui:old:host:0" } }
        rejectHost("duplicate node IDs") { nodes(&$0) { $0[1]["id"] = $0[0]["id"] } }
        rejectHost("forward or cyclic edge") { nodes(&$0) { $0[0]["parentID"] = $0[4]["id"] } }
        rejectHost("wrong child ordinal") { nodes(&$0) { $0[0]["childOrdinal"] = 2 } }
        rejectHost("non-preorder children") { nodes(&$0) { $0[4]["parentID"] = $0[1]["id"]; $0[4]["childOrdinal"] = 0; $0[3]["parentID"] = $0[1]["id"]; $0[3]["childOrdinal"] = 1 } }
        rejectHost("Boolean property ID") { nodes(&$0) { $0[0]["properties"] = [["id": true, "attribute": [String: Any]()]] } }
        rejectHost("duplicate property IDs") { nodes(&$0) { $0[0]["properties"] = [["id": 0, "attribute": [String: Any]()], ["id": 0, "attribute": [String: Any]()]] } }
        rejectHost("malformed subattributes") { nodes(&$0) { $0[0]["properties"] = [["id": 0, "attribute": ["subattributes": true]]] } }
        rejectHost("metadata string budget") { $0["reason"] = String(repeating: "a", count: 262145) }
        rejectHost("node count budget") { $0["nodes"] = Array(repeating: ["id": "x"], count: 4097) }
        rejectHost("unknown representation") { var r = $0["rendering"] as! [String: Any]; r["representation"] = "guessed"; $0["rendering"] = r }

        var mismatch = raw
        mismatch["inspectionScope"] = Fixture.scope.merging(["bootIdentity": "other"]) { _, new in new }
        assertRejects("boot scope mismatch") { _ = try ViewInspectorSnapshot.parse(mismatch, context: self.context) }
        var section = raw["swiftUI"] as! [String: Any]
        section["hosts"] = (section["hosts"] as! [[String: Any]]) + (section["hosts"] as! [[String: Any]])
        mismatch = raw; mismatch["swiftUI"] = section
        assertRejects("duplicate hosting views") { _ = try ViewInspectorSnapshot.parse(mismatch, context: self.context) }
        mismatch = raw; mismatch["swiftUI"] = NSNull()
        assertRejects("a malformed section is not ignored") { _ = try ViewInspectorSnapshot.parse(mismatch, context: self.context) }
        let otherDevice = ViewInspectorContext(deviceID: "other-device", displayID: "display", targetID: "target", targetLabel: "Fixture", presentationRevision: 1)
        assertRejects("graph of another device") { _ = try ViewInspectorSnapshot.parse(raw, context: otherDevice) }
    }

    func testHostingCompositeSuppressesDescendantTextures() throws {
        var representable = Fixture.node("representable", asset: "child-image"); representable["parentID"] = "host"
        var nestedHost = Fixture.node("nested"); nestedHost["parentID"] = "representable"; representable["children"] = [nestedHost]
        var hosting = Fixture.node("host", asset: "composite"); hosting["children"] = [representable]
        var composite = Fixture.swiftUIEnvelope(); composite["roots"] = [hosting]
        var compositeAsset = Fixture.asset("host"); compositeAsset["representation"] = "hostingSubtreeComposite"; compositeAsset["descendantContent"] = "all"
        composite["assets"] = ["composite": compositeAsset, "child-image": Fixture.asset("representable")]
        composite = Fixture.alterHost(composite) {
            $0["rendering"] = ["status": "available", "representation": "hostingSubtreeComposite", "assetID": "composite", "drawHierarchyReturned": true, "reason": NSNull()]
        }
        let snapshot = try ViewInspectorSnapshot.parse(composite, context: context)
        XCTAssertTrue(snapshot.paintsTexture("host"))
        XCTAssertFalse(snapshot.paintsTexture("representable"), "the composite already contains this view's pixels")
        XCTAssertFalse(snapshot.paintsTexture("nested"))
        XCTAssertEqual(snapshot.nodes["representable"]?.corners.count, 4, "a suppressed view keeps its outline and selection geometry")

        assertRejects("composite without a successful draw") {
            _ = try ViewInspectorSnapshot.parse(Fixture.alterHost(composite) { var r = $0["rendering"] as! [String: Any]; r["drawHierarchyReturned"] = false; $0["rendering"] = r }, context: self.context)
        }
        assertRejects("composite without a SwiftUI section") { var d = composite; d["swiftUI"] = nil; _ = try ViewInspectorSnapshot.parse(d, context: self.context) }
    }

    func testPropertyValuesAreBoundedAndExact() throws {
        let huge = try ViewInspectorValue(["nested": [String(repeating: "x", count: 10000)]])
        XCTAssertEqual(huge.displayText(limit: 100).count, 101)
        XCTAssertEqual(try ViewInspectorValue(NSNumber(value: UInt64.max)).text, String(UInt64.max), "integers are not rounded through Double")
    }
}

/// The inspector model: capture generations, selection, the one forward edit and the restore contract.
final class InspectorModelTests: XCTestCase {
    private let context = Fixture.context

    private func readyModel(_ ids: [String] = ["a", "b"]) throws -> (ViewInspectorModel, UInt64) {
        let model = ViewInspectorModel(context: context)
        let generation = try XCTUnwrap(model.beginCapture())
        XCTAssertTrue(model.accept(try Fixture.snapshot(ids), generation: generation))
        return (model, generation)
    }
    /// Applies `value` to node `a` and completes it with an observed receipt.
    private func applied(_ value: ViewEditableValue = .alpha(0.5)) throws -> (ViewInspectorModel, UInt64, ViewEditCommand) {
        let (model, generation) = try readyModel()
        model.select("a"); model.draft = ("a", value)
        let command = try XCTUnwrap(model.beginEdit())
        let receipt = try Fixture.receipt(operation: command.operationID, before: command.expected.json, requested: value.json, observed: value.json)
        XCTAssertTrue(model.complete(receipt, generation: generation, nodeID: "a"))
        return (model, generation, command)
    }

    func testPhasesAreExclusive() throws {
        let model = ViewInspectorModel(context: context)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(model.stale && !model.loading)
        let generation = try XCTUnwrap(model.beginCapture())
        XCTAssertEqual(model.phase, .capturing)
        XCTAssertTrue(model.accept(try Fixture.snapshot(), generation: generation))
        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.stale || model.loading)
        model.fail("helper refused")
        XCTAssertEqual(model.phase, .failed("helper refused"))
        XCTAssertTrue(model.stale && !model.loading, "a failure is never also loading or ready")
        XCTAssertNotNil(model.snapshot, "the previous capture stays visible, read-only")
        XCTAssertFalse(model.canEdit("hidden"))
        _ = try XCTUnwrap(model.beginCapture())
        XCTAssertEqual(model.phase, .capturing, "only an explicit capture leaves the failed phase")
    }

    func testCaptureGenerationsAndBinding() throws {
        let (model, generation) = try readyModel()
        XCTAssertNil(model.selection, "a capture selects nothing")
        model.invalidate()
        XCTAssertTrue(model.selection == nil && model.stale)
        let next = try XCTUnwrap(model.beginCapture()); model.invalidate()
        XCTAssertFalse(model.accept(try Fixture.snapshot(), generation: next), "a capture that was invalidated while running is ignored")
        XCTAssertNotEqual(next, generation)

        let other = ViewInspectorContext(deviceID: "other", displayID: "display", targetID: "target", targetLabel: "Fixture", presentationRevision: 1)
        let otherModel = ViewInspectorModel(context: other), otherGeneration = try XCTUnwrap(otherModel.beginCapture())
        XCTAssertFalse(otherModel.accept(try Fixture.snapshot(), generation: otherGeneration), "context mismatch")
        XCTAssertFalse(otherModel.acceptBoundCapture(try Fixture.snapshot(), generation: otherGeneration), "a capture cannot bind another device")

        let unresolved = ViewInspectorContext(deviceID: context.deviceID, displayID: context.displayID, targetID: "", targetLabel: "Capture pending", presentationRevision: 1)
        let binding = ViewInspectorModel(context: unresolved)
        XCTAssertFalse(binding.acceptBoundCapture(try Fixture.snapshot(), generation: 0), "binding needs an explicit pending capture")
        let bindingGeneration = try XCTUnwrap(binding.beginCapture())
        XCTAssertTrue(binding.acceptBoundCapture(try Fixture.snapshot(), generation: bindingGeneration))
        XCTAssertEqual(binding.context, context)
        XCTAssertNil(binding.selection)
        let changed = ViewInspectorContext(deviceID: context.deviceID, displayID: context.displayID, targetID: "target", targetLabel: "Fixture", presentationRevision: 2)
        let replacement = try XCTUnwrap(binding.beginCapture())
        XCTAssertFalse(binding.acceptBoundCapture(try Fixture.snapshot(context: changed), generation: replacement), "a capture cannot bind a changed presentation")
        XCTAssertEqual(binding.context, context, "a rejected binding leaves the context unchanged")
    }

    func testSelectionNeverChangesPhaseGenerationOrAuthority() throws {
        let (model, generation) = try readyModel()
        for id in ["a", "b", "missing", "a"] { model.select(id) }
        model.select(nil)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.generation, generation)
        XCTAssertNil(model.pending)
        model.select("missing")
        XCTAssertNil(model.selection, "an unknown ID selects nothing")
    }

    func testOneForwardEditPerCapture() throws {
        let (model, generation) = try readyModel()
        model.select("a")
        XCTAssertTrue(model.canEdit("hidden") && model.canEdit("alpha"))
        XCTAssertFalse(model.canEdit("frame"), "only hidden and alpha are editable")
        model.draft = ("a", .alpha(.nan)); XCTAssertNil(model.beginEdit(), "a nonfinite draft is rejected")
        model.draft = ("b", .alpha(0.5)); XCTAssertNil(model.beginEdit(), "a draft for another node is rejected")
        model.draft = ("a", .alpha(0.5))
        let command = try XCTUnwrap(model.beginEdit())
        XCTAssertEqual(command.editToken, "opaque-a")
        XCTAssertNil(command.envelope["nodeID"], "the request names the opaque token, never a node ID or an address")
        XCTAssertEqual(command.expected, .alpha(1)); XCTAssertEqual(command.requested, .alpha(0.5))
        XCTAssertNil(model.beginCapture(), "a pending operation blocks a capture")
        XCTAssertFalse(model.canEdit("hidden"), "a pending operation blocks other edits")

        let wrong = try Fixture.receipt(operation: UUID(), observed: 0.5)
        XCTAssertFalse(model.complete(wrong, generation: generation, nodeID: "a"), "a receipt of another operation is ignored")
        let receipt = try Fixture.receipt(operation: command.operationID, before: 1.0, requested: 0.5, observed: 0.5)
        XCTAssertFalse(model.complete(receipt, generation: generation, nodeID: "b"), "a receipt for another node is ignored")
        XCTAssertTrue(model.complete(receipt, generation: generation, nodeID: "a"))
        XCTAssertFalse(model.canEdit("alpha") || model.canEdit("hidden"), "a second edit needs a new capture")
        XCTAssertFalse(model.canEdit("hidden", now: .distantFuture))
        model.invalidate()
        XCTAssertFalse(model.complete(receipt, generation: generation, nodeID: "a"), "a late receipt is ignored")
    }

    func testSwiftUINodesAreNeverEditable() throws {
        let model = ViewInspectorModel(context: context)
        let first = try ViewInspectorSnapshot.parse(Fixture.swiftUIEnvelope(), context: context)
        let generation = try XCTUnwrap(model.beginCapture())
        XCTAssertTrue(model.accept(first, generation: generation))
        let swiftID = try XCTUnwrap(first.swiftUI?.order.last)
        model.select("host"); model.draft = ("host", .alpha(0.4))
        let pending = try XCTUnwrap(model.beginEdit())
        model.select(swiftID)
        XCTAssertEqual(model.selection, swiftID)
        XCTAssertNil(model.draft)
        XCTAssertFalse(model.canEdit("alpha") || model.canRevert())
        model.draft = (swiftID, .hidden(true))
        XCTAssertNil(model.beginEdit(), "a SwiftUI node never produces an edit")
        let receipt = try Fixture.receipt(operation: pending.operationID, before: 1.0, requested: 0.4, observed: 0.4)
        XCTAssertFalse(model.complete(receipt, generation: generation, nodeID: swiftID), "a UIKit receipt cannot be moved to a SwiftUI node")
        XCTAssertTrue(model.complete(receipt, generation: generation, nodeID: "host"))
        XCTAssertFalse(model.canRevert(), "a SwiftUI selection has no restore authority")

        let replacement = try XCTUnwrap(model.beginCapture())
        let second = try ViewInspectorSnapshot.parse(Fixture.swiftUIEnvelope(capture: "next"), context: context)
        XCTAssertTrue(model.accept(second, generation: replacement))
        model.select(swiftID)
        XCTAssertNil(model.selection, "IDs of the previous graph are rejected")
        let replay = try XCTUnwrap(model.beginCapture())
        XCTAssertFalse(model.accept(second, generation: replay), "a consumed SwiftUI capture cannot be accepted again")
        let third = try XCTUnwrap(model.beginCapture())
        let fresh = try ViewInspectorSnapshot.parse(Fixture.swiftUIEnvelope(capture: "third"), context: context)
        XCTAssertTrue(model.accept(fresh, generation: third), "a fresh graph is accepted after the rejected replay")
        let nextID = try XCTUnwrap(fresh.swiftUI?.order.first)
        model.select(nextID); XCTAssertEqual(model.selection, nextID)
        model.invalidate(); model.select(nextID)
        XCTAssertNil(model.selection, "a read-only capture does not select SwiftUI nodes")
    }

    // MARK: Restore contract

    /// Regression: UIKit reads `alpha` back through a 32-bit opacity. An edit to 0.4 must ask for that 32-bit value,
    /// and a receipt that observed it must grant restore authority instead of `recaptureRequired`.
    func testAlphaRequestsUseTheValueUIKitReadsBack() throws {
        let float32 = Double(Float(0.4))
        XCTAssertEqual(float32, 0.4000000059604645, accuracy: 1e-16)
        XCTAssertEqual(ViewEditableValue.alpha(0.4).canonical, .alpha(float32))
        XCTAssertEqual(ViewEditableValue.alpha(0.5).canonical, .alpha(0.5), "values that 32 bits represent are unchanged")
        XCTAssertEqual(ViewEditableValue.hidden(true).canonical, .hidden(true))

        let (model, generation) = try readyModel()
        model.select("a"); model.draft = ("a", .alpha(0.4))
        let command = try XCTUnwrap(model.beginEdit())
        XCTAssertEqual(command.requested, .alpha(float32))
        XCTAssertEqual((command.envelope["value"] as? Double), float32)
        let receipt = try Fixture.receipt(operation: command.operationID, before: command.expected.json, requested: float32, observed: float32)
        XCTAssertTrue(model.complete(receipt, generation: generation, nodeID: "a"))
        guard case .applied(let edit) = model.edits.state else { return XCTFail("the observed apply was not recorded: \(model.edits.state)") }
        XCTAssertEqual(edit.applied, .alpha(float32))
        XCTAssertTrue(model.canRevert())
    }

    func testApplyThenMatchingRestore() throws {
        let (model, generation, command) = try applied(.alpha(0.5))
        guard case .applied(let edit) = model.edits.state else { return XCTFail("the observed apply was not recorded: \(model.edits.state)") }
        XCTAssertEqual(edit.before, .alpha(1)); XCTAssertEqual(edit.applied, .alpha(0.5))
        XCTAssertEqual(edit.targetID, context.targetID); XCTAssertEqual(edit.captureID, "capture")
        XCTAssertEqual(edit.generation, generation); XCTAssertEqual(edit.nodeID, "a"); XCTAssertEqual(edit.undoToken, "server-undo")
        XCTAssertTrue(model.canRevert())

        let restore = try XCTUnwrap(model.beginRevert())
        XCTAssertEqual(restore.undoToken, "server-undo")
        XCTAssertEqual(restore.captureID, command.captureID)
        XCTAssertNotEqual(restore.operationID, command.operationID)
        XCTAssertEqual(model.restoreAuthorization(), .failure(.operationPending))
        XCTAssertNil(model.beginRevert(), "a restore is never started twice")
        let receipt = try Fixture.receipt(operation: restore.operationID, before: 0.5, requested: 1.0, observed: 1.0, undo: nil)
        XCTAssertTrue(model.complete(receipt, generation: generation, nodeID: "a"))
        XCTAssertEqual(model.edits.state, .restored)
        XCTAssertEqual(model.restoreAuthorization(), .failure(.nothingApplied), "a completed restore cannot be repeated")
        XCTAssertFalse(model.canEdit("alpha"), "the capture's single edit stays consumed")
    }

    func testRestoreIsRefusedWhenTheLiveValueDiverged() throws {
        let (model, _, _) = try applied(.hidden(true))
        XCTAssertTrue(model.canRevert())
        model.noteLiveValue(.hidden(false), nodeID: "a")
        XCTAssertEqual(model.restoreAuthorization(), .failure(.valueDiverged))
        XCTAssertNil(model.beginRevert())
        XCTAssertNil(model.pending, "a refused restore starts nothing")
        // The refusal is final for this capture: matching again later does not bring the authority back.
        model.noteLiveValue(.hidden(true), nodeID: "a")
        XCTAssertEqual(model.restoreAuthorization(), .failure(.valueDiverged))
        XCTAssertTrue(model.edits.requiresRecapture)
        let next = try XCTUnwrap(model.beginCapture())
        XCTAssertTrue(model.accept(try Fixture.snapshot(capture: "second"), generation: next))
        XCTAssertEqual(model.edits.state, .clean, "only a new capture clears the refusal")
        XCTAssertEqual(model.restoreAuthorization(), .failure(.nothingApplied), "the old edit is not restorable from the new capture")
    }

    func testRestoreIsBoundToNodeAuthorityAndCapture() throws {
        let (model, _, _) = try applied()
        model.select("b")
        XCTAssertEqual(model.restoreAuthorization(), .failure(.nodeChanged))
        XCTAssertNil(model.beginRevert())
        model.select("a")
        XCTAssertTrue(model.canRevert(), "selecting another node and coming back keeps the authority")
        XCTAssertEqual(model.restoreAuthorization(now: .distantFuture), .failure(.authorityExpired))
        XCTAssertFalse(model.canRevert(now: .distantFuture))

        model.invalidate()
        XCTAssertEqual(model.restoreAuthorization(), .failure(.nothingApplied), "an invalidated capture has no restore authority")
        XCTAssertNil(model.beginRevert())

        let (changed, _, _) = try applied()
        changed.invalidate(context: ViewInspectorContext(deviceID: context.deviceID, displayID: context.displayID, targetID: "other-process", targetLabel: "Other", presentationRevision: 1))
        XCTAssertEqual(changed.restoreAuthorization(), .failure(.nothingApplied))
        XCTAssertEqual(changed.edits.state, .clean)
    }

    func testUnverifiedReceiptsRequireRecapture() throws {
        // The helper wrote the value but could not read it back.
        var (model, generation) = try readyModel()
        model.select("a"); model.draft = ("a", .hidden(true))
        var command = try XCTUnwrap(model.beginEdit())
        XCTAssertTrue(model.complete(try Fixture.receipt(operation: command.operationID, outcome: "enteredUnverified", requested: true, undo: nil, needsRefresh: true),
                                     generation: generation, nodeID: "a"))
        XCTAssertEqual(model.restoreAuthorization(), .failure(.recaptureRequired))
        XCTAssertNil(model.beginRevert())

        // The observed value differs from the requested one.
        (model, generation) = try readyModel()
        model.select("a"); model.draft = ("a", .alpha(0.5))
        command = try XCTUnwrap(model.beginEdit())
        XCTAssertTrue(model.complete(try Fixture.receipt(operation: command.operationID, before: 1.0, requested: 0.5, observed: 0.75), generation: generation, nodeID: "a"))
        XCTAssertTrue(model.edits.requiresRecapture)

        // The edit never ran: nothing to restore.
        (model, generation) = try readyModel()
        model.select("a"); model.draft = ("a", .alpha(0.5))
        command = try XCTUnwrap(model.beginEdit())
        XCTAssertTrue(model.complete(try Fixture.receipt(operation: command.operationID, status: "conflict", outcome: "notEntered", undo: nil), generation: generation, nodeID: "a"))
        XCTAssertEqual(model.restoreAuthorization(), .failure(.nothingApplied))

        // The operation ended without a receipt.
        (model, generation) = try readyModel()
        model.select("a"); model.draft = ("a", .alpha(0.5))
        _ = try XCTUnwrap(model.beginEdit())
        model.failOperation(generation: generation)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.restoreAuthorization(), .failure(.recaptureRequired))
    }

    func testFailedRestoreIsNotRetried() throws {
        let (model, generation, _) = try applied(.alpha(0.5))
        let restore = try XCTUnwrap(model.beginRevert())
        let conflict = try Fixture.receipt(operation: restore.operationID, status: "undoConflict", outcome: "notEntered", undo: nil, needsRefresh: true)
        XCTAssertTrue(model.complete(conflict, generation: generation, nodeID: "a"))
        XCTAssertEqual(model.edits.state, .recaptureRequired(.valueDiverged), "the helper found a live value that is not the applied one")
        XCTAssertNil(model.beginRevert(), "there is no automatic or manual retry without a new capture")
        XCTAssertNil(model.pending)
    }
}

/// The pure edit ledger: `clean → applied → restoring → restored`, with every mismatch ending in `recaptureRequired`.
final class EditLedgerTests: XCTestCase {
    private let grant = ViewEditingGrant(inspectionID: "inspection", ownerID: "owner", targetEpoch: "epoch", registryState: "active", expiresAt: .distantFuture)
    private let target = "42:100.123:/Sample.app/Sample"
    private func command(_ expected: ViewEditableValue = .hidden(false), _ requested: ViewEditableValue = .hidden(true)) -> ViewEditCommand {
        ViewEditCommand(operationID: UUID(), captureID: "capture", inspection: grant, editToken: "token", property: requested.property, expected: expected, requested: requested)
    }
    private func appliedLedger() throws -> (ViewEditLedger, ViewEditCommand) {
        var ledger = ViewEditLedger(); let command = command()
        ledger.recordApply(try Fixture.receipt(operation: command.operationID, before: false, requested: true, observed: true), command: command,
                           targetID: target, generation: 7, nodeID: "node")
        return (ledger, command)
    }
    private func evidence(target: String? = nil, capture: String = "capture", generation: UInt64 = 7, node: String = "node", live: ViewEditableValue? = .hidden(true)) -> ViewRestoreEvidence {
        ViewRestoreEvidence(targetID: target ?? self.target, captureID: capture, generation: generation, nodeID: node, liveValue: live)
    }

    func testApplyThenMatchingRestore() throws {
        var (ledger, _) = try appliedLedger()
        XCTAssertNotNil(ledger.appliedEdit)
        XCTAssertEqual(try ledger.restoreDecision(evidence()).get().undoToken, "server-undo")
        let edit = try ledger.beginRestore(evidence())
        XCTAssertEqual(ledger.state, .restoring(edit))
        XCTAssertEqual(ledger.restoreDecision(evidence()), .failure(.operationPending))
        ledger.recordRestore(try Fixture.receipt(operation: UUID(), before: true, requested: false, observed: false, undo: nil))
        XCTAssertEqual(ledger.state, .restored)
        XCTAssertEqual(ledger.restoreDecision(evidence()), .failure(.nothingApplied))
    }

    func testEveryMismatchIsRefused() throws {
        let (ledger, _) = try appliedLedger()
        let cases: [(ViewRestoreEvidence, ViewRestoreRefusal)] = [
            (evidence(target: "43:100.123:/Sample.app/Sample"), .targetChanged),     // another PID
            (evidence(target: "42:200.5:/Sample.app/Sample"), .targetChanged),       // same PID, later start time
            (evidence(capture: "other"), .captureChanged),
            (evidence(generation: 8), .generationChanged),
            (evidence(node: "other"), .nodeChanged),
            (evidence(live: .hidden(false)), .valueDiverged),
            (evidence(live: nil), .valueDiverged),                                    // unknown is not a match
            (evidence(live: .alpha(1)), .valueDiverged)]
        for (evidence, refusal) in cases {
            XCTAssertEqual(ledger.restoreDecision(evidence), .failure(refusal))
            var copy = ledger
            assertThrows(refusal) { _ = try copy.beginRestore(evidence) }
            if refusal == .nodeChanged {
                XCTAssertNotNil(copy.appliedEdit, "another selection does not end the authority")
            } else {
                XCTAssertEqual(copy.state, .recaptureRequired(refusal))
                XCTAssertEqual(copy.restoreDecision(self.evidence()), .failure(refusal), "matching evidence afterwards does not bring the authority back")
            }
        }
        XCTAssertNotNil(ledger.appliedEdit, "deciding never changes state")
    }

    func testOnlyAnObservedApplyGrantsRestoreAuthority() throws {
        func ledger(_ receipt: (ViewEditCommand) throws -> ViewEditReceipt) throws -> ViewEditLedger {
            var ledger = ViewEditLedger(); let command = command()
            ledger.recordApply(try receipt(command), command: command, targetID: target, generation: 7, nodeID: "node")
            return ledger
        }
        XCTAssertNotNil(try ledger { try Fixture.receipt(operation: $0.operationID, before: false, requested: true, observed: true) }.appliedEdit)
        XCTAssertNotNil(try ledger { try Fixture.receipt(operation: $0.operationID, requested: true, observed: true) }.appliedEdit, "a missing before value falls back to the captured one")
        let refused: [(ViewEditCommand) throws -> ViewEditReceipt] = [
            { try Fixture.receipt(operation: $0.operationID, before: false, requested: true, observed: true, undo: nil) },           // no undo token
            { try Fixture.receipt(operation: $0.operationID, before: false, requested: true, observed: true, undo: "") },
            { try Fixture.receipt(operation: $0.operationID, before: false, requested: true, observed: false) },                     // read-back differs
            { try Fixture.receipt(operation: $0.operationID, before: true, requested: true, observed: true) },                       // started elsewhere
            { try Fixture.receipt(operation: $0.operationID, outcome: "enteredUnverified", before: false, requested: true) },
            { try Fixture.receipt(operation: $0.operationID, status: "cleanupFailed", before: false, requested: true, observed: true) },
            { try Fixture.receipt(operation: $0.operationID, outcome: "uncertain") }]
        for receipt in refused {
            let state = try ledger(receipt)
            XCTAssertNil(state.appliedEdit)
            XCTAssertTrue(state.requiresRecapture)
            XCTAssertEqual(state.restoreDecision(evidence()), .failure(.recaptureRequired))
        }
        XCTAssertEqual(try ledger { try Fixture.receipt(operation: $0.operationID, status: "conflict", outcome: "notEntered", undo: nil) }.state,
                       .recaptureRequired(.nothingApplied))
    }

    func testRestoreReceiptMustObserveTheOriginalValue() throws {
        func restored(_ receipt: ViewEditReceipt) throws -> ViewEditLedger.State {
            var (ledger, _) = try appliedLedger()
            _ = try ledger.beginRestore(evidence()); ledger.recordRestore(receipt)
            return ledger.state
        }
        XCTAssertEqual(try restored(Fixture.receipt(operation: UUID(), observed: false, undo: nil)), .restored)
        XCTAssertEqual(try restored(Fixture.receipt(operation: UUID(), observed: true, undo: nil)), .recaptureRequired(.recaptureRequired), "the applied value is still there")
        XCTAssertEqual(try restored(Fixture.receipt(operation: UUID(), outcome: "enteredUnverified", undo: nil)), .recaptureRequired(.recaptureRequired))
        XCTAssertEqual(try restored(Fixture.receipt(operation: UUID(), status: "undoConflict", outcome: "notEntered", undo: nil)), .recaptureRequired(.valueDiverged))
        XCTAssertEqual(try restored(Fixture.receipt(operation: UUID(), status: "expired", outcome: "notEntered", undo: nil)), .recaptureRequired(.recaptureRequired))

        var ledger = ViewEditLedger()
        ledger.recordRestore(try Fixture.receipt(operation: UUID(), observed: false))
        XCTAssertEqual(ledger.state, .clean, "a restore receipt without a restore in progress changes nothing")
        ledger.requireRecapture(); ledger.reset()
        XCTAssertEqual(ledger.state, .clean)
    }

    func testReceiptValuesDecodeStrictly() throws {
        XCTAssertEqual(ViewEditableValue(json: true), .hidden(true))
        XCTAssertEqual(ViewEditableValue(json: 0.25), .alpha(0.25))
        XCTAssertEqual(ViewEditableValue(json: 1), .alpha(1), "a JSON number is alpha, never hidden")
        XCTAssertNil(ViewEditableValue(json: 1.5)); XCTAssertNil(ViewEditableValue(json: "true")); XCTAssertNil(ViewEditableValue(json: NSNull()))
        XCTAssertEqual(ViewEditableValue(try ViewInspectorValue(false)), .hidden(false))
        XCTAssertEqual(ViewEditableValue(try ViewInspectorValue(0.5)), .alpha(0.5))
        XCTAssertNil(ViewEditableValue(try ViewInspectorValue("0.5")))
        for refusal in [ViewRestoreRefusal.nothingApplied, .operationPending, .targetChanged, .captureChanged, .generationChanged, .nodeChanged, .valueDiverged, .authorityExpired, .recaptureRequired] {
            XCTAssertFalse(refusal.description.isEmpty)
            XCTAssertEqual(refusal.localizedDescription, refusal.description)
        }
    }
}
