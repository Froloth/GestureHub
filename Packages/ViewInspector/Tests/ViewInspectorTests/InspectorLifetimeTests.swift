import XCTest
import AppKit
@testable import ViewInspector

/// A host that answers from memory and counts how often it is asked.
private final class TestHost: ViewInspectorHost {
    var inspectorDeviceID = Fixture.device, inspectorDisplayID = "main"
    let scopeReads = Counter(), frontReads = Counter()
    private let lock = NSLock()
    private var currentScope = ViewInspectionScope(deviceID: Fixture.device, bootIdentity: "boot", displayID: "main", presentation: "portrait", runtime: "runtime|1", generation: 1)
    private var currentFront = ViewInspectorFrontProcess(pid: 4242, label: "Sample")
    private(set) var closed = 0, reports: [String] = []

    var scope: ViewInspectionScope { get { lock.withLock { currentScope } } set { lock.withLock { currentScope = newValue } } }
    var front: ViewInspectorFrontProcess { get { lock.withLock { currentFront } } set { lock.withLock { currentFront = newValue } } }
    func inspectorScope() throws -> ViewInspectionScope { scopeReads.increment(); return scope }
    func inspectorFrontProcess() throws -> ViewInspectorFrontProcess { frontReads.increment(); return front }
    func inspectorDidClose() { closed += 1 }
    func inspectorReport(_ message: String) { reports.append(message) }
}

/// A backend that never starts a process. It records every call and answers like the helper.
private final class BackendProbe {
    let fixture = EditableCapture(target: ViewCaptureTarget(pid: 4242, start: [100, 123], path: Fixture.appPath, deviceID: Fixture.device))
    let admits = Counter(), identities = Counter(), captures = Counter(), edits = Counter(), reverts = Counter(), releases = Counter()
    let undo = UUID()
    private let lock = NSLock()
    private var state = State()
    private struct State {
        var refusal: ViewTargetEligibility.Refusal?, liveTarget: ViewCaptureTarget?, captureResult: (() throws -> ViewCaptureResult)?
        var gate: DispatchSemaphore?, sawCancellation = false
        var editRequests: [ViewEditRequest] = [], revertRequests: [ViewRevertRequest] = [], releaseRequests: [ViewReleaseRequest] = []
    }
    var refusal: ViewTargetEligibility.Refusal? { get { lock.withLock { state.refusal } } set { lock.withLock { state.refusal = newValue } } }
    /// The process the identity probe reports. `nil` means the captured one.
    var liveTarget: ViewCaptureTarget? { get { lock.withLock { state.liveTarget } } set { lock.withLock { state.liveTarget = newValue } } }
    var captureResult: (() throws -> ViewCaptureResult)? { get { lock.withLock { state.captureResult } } set { lock.withLock { state.captureResult = newValue } } }
    /// When set, a capture blocks until the semaphore is signalled.
    var gate: DispatchSemaphore? { get { lock.withLock { state.gate } } set { lock.withLock { state.gate = newValue } } }
    var sawCancellation: Bool { lock.withLock { state.sawCancellation } }
    var editRequests: [ViewEditRequest] { lock.withLock { state.editRequests } }
    var revertRequests: [ViewRevertRequest] { lock.withLock { state.revertRequests } }
    var releaseRequests: [ViewReleaseRequest] { lock.withLock { state.releaseRequests } }
    /// Calls that would start a helper process in the real backend.
    var helperCalls: Int { captures.value + edits.value + reverts.value + releases.value }

    var backend: ViewInspectorBackend {
        var backend = ViewInspectorBackend()
        let target = fixture.target
        backend.admit = { [self] _, _ in
            admits.increment()
            if let refusal { throw refusal }
            return .init(identity: ViewTargetIdentity(pid: target.pid, start: target.start, path: target.path, deviceID: target.deviceID),
                         bundleID: Fixture.bundleID, appPath: Fixture.appDirectory)
        }
        backend.identity = { [self] _, _ in identities.increment(); return liveTarget ?? target }
        backend.capture = { [self] _, cancellation in
            captures.increment()
            gate?.wait()
            if cancellation.isCancelled { lock.withLock { state.sawCancellation = true } }
            return try captureResult?() ?? fixture.captured()
        }
        backend.edit = { [self] request, _ in
            edits.increment(); lock.withLock { state.editRequests.append(request) }
            return try fixture.mutation(request.operationID, before: request.expected.json, requested: request.value.json, observed: request.value.json, undo: undo)
        }
        backend.revert = { [self] request, _ in
            reverts.increment(); lock.withLock { state.revertRequests.append(request) }
            let original = editRequests.last?.expected.json ?? NSNull(), applied = editRequests.last?.value.json ?? NSNull()
            return try fixture.mutation(request.operationID, before: applied, requested: original, observed: original)
        }
        backend.release = { [self] request, _ in
            releases.increment(); lock.withLock { state.releaseRequests.append(request) }
            return try fixture.mutation(request.operationID, outcome: "notApplicable")
        }
        return backend
    }
}

/// Stands in for the window: it owns the interactor and shows nothing.
private final class HeadlessPresenter: ViewInspectorPresenter {
    let interactor: ViewInspectorInteractor
    private(set) var presentations = 0
    init(context: ViewInspectorContext, callbacks: ViewInspectorCallbacks) { interactor = ViewInspectorInteractor(context: context, callbacks: callbacks) }
    func present() { presentations += 1 }
    func dismiss() { interactor.close() }
}

/// The explicit-capture lifetime, driven through the real controller and interactor with no window.
final class InspectorLifetimeTests: XCTestCase {
    private var host: TestHost!, probe: BackendProbe!, controller: ViewInspectorController!
    private var presenters: [HeadlessPresenter] = []
    private var interactor: ViewInspectorInteractor { presenters.last!.interactor }
    private var child: String { probe.fixture.child.uuidString }

    override func setUp() {
        super.setUp()
        host = TestHost(); probe = BackendProbe(); presenters = []
        controller = ViewInspectorController(host: host, backend: probe.backend) { [unowned self] context, callbacks in
            let presenter = HeadlessPresenter(context: context, callbacks: callbacks); presenters.append(presenter); return presenter
        }
    }
    override func tearDown() {
        probe.gate?.signal(); controller.close()
        waitUntil("controller settles") { self.controller.isSettled }
        controller = nil; host = nil; probe = nil; presenters = []
        XCTAssertTrue(NSApp == nil || NSApp.windows.allSatisfy { !($0.windowController is ViewInspectorWindowController) }, "no inspector window exists in tests")
        super.tearDown()
    }
    private func settle(_ seconds: TimeInterval = 0.25) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    private func captureAndWait() {
        interactor.capture()
        waitUntil("capture finished") { self.interactor.model.phase != .capturing && self.controller.isSettled }
    }
    private func applyAlpha(_ value: Double = 0.25) {
        interactor.select(child); interactor.model.draft = (child, .alpha(value)); interactor.applyDraft()
        waitUntil("edit finished") { self.interactor.model.pending == nil && self.controller.isSettled }
    }

    // MARK: Nothing starts without an explicit trigger

    func testOpeningSelectingAndMovingTheCameraNeverStartACapture() throws {
        XCTAssertFalse(controller.isOpen)
        controller.open()
        XCTAssertEqual(presenters.count, 1); XCTAssertEqual(presenters[0].presentations, 1)
        XCTAssertTrue(controller.isOpen)
        controller.open()
        XCTAssertEqual(presenters.count, 1, "opening again shows the same inspector"); XCTAssertEqual(presenters[0].presentations, 2)
        interactor.select("anything"); interactor.select(nil)
        var camera = ViewInspectorCamera(); camera.orbit(dx: 0.4, dy: 0.2); camera.zoom(by: 1); camera.setDepthSpacing(60)
        settle()
        XCTAssertEqual(probe.admits.value + probe.identities.value + probe.helperCalls, 0, "no admission, identity probe or helper call")
        XCTAssertEqual(host.scopeReads.value + host.frontReads.value, 0, "the host is not even asked which app is in front")
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertTrue(controller.isSettled)

        captureAndWait()
        XCTAssertEqual(controller.phase, .ready)
        let window = probe.fixture.window.uuidString
        for id in [child, window, child, "missing", window] { interactor.select(id) }
        interactor.select(nil)
        for _ in 0..<50 { camera.orbit(dx: 0.05, dy: 0.01); camera.zoom(by: 0.02); camera.setDepthSpacing(camera.explosion + 1) }
        settle()
        XCTAssertEqual(probe.captures.value, 1, "selection and camera changes never capture again")
        XCTAssertEqual(probe.admits.value, 1)
        XCTAssertEqual(probe.edits.value + probe.reverts.value + probe.releases.value, 0)
        XCTAssertEqual(controller.phase, .ready)
    }

    func testCaptureRunsOnceForOneExplicitTrigger() throws {
        controller.open()
        let gate = DispatchSemaphore(value: 0); probe.gate = gate
        interactor.capture()
        XCTAssertEqual(controller.phase, .capturing)
        interactor.capture(); interactor.capture()
        waitUntil("helper entered") { self.probe.captures.value == 1 }
        XCTAssertFalse(controller.isSettled)
        probe.gate = nil; gate.signal()
        waitUntil("capture finished") { self.controller.phase == .ready && self.controller.isSettled }
        XCTAssertEqual(probe.captures.value, 1, "repeated triggers while capturing are ignored")
        XCTAssertEqual(probe.admits.value, 1)
        XCTAssertNil(controller.lastRefusal)
        let model = interactor.model
        XCTAssertEqual(model.snapshot?.nodes.count, 2)
        XCTAssertEqual(model.context.targetID, ViewInspectorContext.targetID(for: probe.fixture.target), "the capture binds the process it attested")
        XCTAssertEqual(model.context.targetLabel, "Sample · PID 4242")
        XCTAssertNil(model.selection, "a capture selects nothing")
        XCTAssertGreaterThanOrEqual(probe.identities.value, 2, "the process lifetime is re-read before and after the helper runs")
    }

    // MARK: Refusals

    func testRefusedTargetsNeverReachTheHelper() throws {
        controller.open()
        let refusals: [ViewTargetEligibility.Refusal] = [.systemProcess, .alreadyDebugged, .missingDebugEntitlement, .notUserOwned, .unsupportedArchitecture,
                                                        .notAnInstalledApp, .identity(.targetUnavailable)]
        for refusal in refusals {
            probe.refusal = refusal
            captureAndWait()
            guard case .failed(let reason) = controller.phase else { return XCTFail("\(refusal) was not refused: \(String(describing: controller.phase))") }
            XCTAssertTrue(reason.contains(refusal.description), reason)
            XCTAssertEqual(controller.lastRefusal, refusal)
        }
        XCTAssertEqual(probe.admits.value, refusals.count)
        XCTAssertEqual(probe.helperCalls, 0, "a refused target starts no helper, debugger or debug server")
        XCTAssertNil(interactor.model.snapshot)

        probe.refusal = nil
        captureAndWait()
        XCTAssertEqual(controller.phase, .ready, "only a new explicit capture leaves the failed phase")
        XCTAssertNil(controller.lastRefusal)
    }

    func testUnsupportedEntryPathIsReportedAsARefusal() throws {
        controller.open()
        probe.captureResult = {
            try ViewCaptureResult(["schemaVersion": 2, "status": "unsupported", "reasonCode": "unsupportedMainEntry",
                                   "message": "Main thread is not idle in a supported startup path", "needsRefresh": true])
        }
        captureAndWait()
        XCTAssertEqual(controller.lastRefusal, .unsupportedEntryPath("Main thread is not idle in a supported startup path"))
        guard case .failed = controller.phase else { return XCTFail("the capture was not refused") }
        XCTAssertFalse(interactor.model.canEdit("hidden"))
        XCTAssertEqual(probe.edits.value + probe.reverts.value + probe.releases.value, 0, "nothing was registered, so there is nothing to release")
    }

    func testCaptureIsRefusedWhenTheAdmittedProcessIsNotInFront() throws {
        controller.open()
        // The host reports PID 4243 in front, but the admitted identity is PID 4242.
        host.front = ViewInspectorFrontProcess(pid: 4243, label: "Other")
        captureAndWait()
        guard case .failed = controller.phase else { return XCTFail("a capture of a process that is not in front was accepted") }
        XCTAssertEqual(probe.captures.value, 0)
    }

    // MARK: Edit and restore

    func testEditThenMatchingRestore() throws {
        controller.open(); captureAndWait()
        let probesBefore = probe.identities.value
        applyAlpha(0.25)
        XCTAssertEqual(probe.edits.value, 1)
        let edit = try XCTUnwrap(probe.editRequests.first)
        XCTAssertEqual(edit.expected, .alpha(0.5)); XCTAssertEqual(edit.value, .alpha(0.25))
        XCTAssertEqual(edit.identity.editToken, probe.fixture.child)
        XCTAssertEqual(edit.identity.expectedParentToken, probe.fixture.window)
        XCTAssertEqual(edit.context.captureID, probe.fixture.capture)
        XCTAssertEqual(edit.sequence, 2)
        XCTAssertGreaterThan(probe.identities.value, probesBefore, "the process lifetime is re-read before the edit")
        XCTAssertNotNil(interactor.model.edits.appliedEdit)
        XCTAssertTrue(interactor.model.canRevert())
        XCTAssertFalse(interactor.model.canEdit("alpha"), "one edit per capture")

        interactor.revert()
        waitUntil("restore finished") { self.interactor.model.pending == nil && self.controller.isSettled }
        XCTAssertEqual(probe.reverts.value, 1)
        let revert = try XCTUnwrap(probe.revertRequests.first)
        XCTAssertEqual(revert.undoToken, probe.undo, "the restore names the helper's own undo token")
        XCTAssertEqual(revert.sequence, 3)
        XCTAssertEqual(interactor.model.edits.state, .restored)
        interactor.revert(); settle()
        XCTAssertEqual(probe.reverts.value, 1, "a completed restore is not repeated")
        XCTAssertEqual(probe.captures.value, 1, "editing and restoring never capture")
    }

    func testRestoreIsRefusedWhenTheProcessLifetimeChanged() throws {
        controller.open(); captureAndWait(); applyAlpha()
        XCTAssertTrue(interactor.model.canRevert())
        // Same PID, later start time: the app was relaunched and the PID reused.
        probe.liveTarget = ViewCaptureTarget(pid: 4242, start: [200, 5], path: Fixture.appPath, deviceID: Fixture.device)
        interactor.revert()
        waitUntil("restore refused") { self.interactor.model.pending == nil && self.controller.isSettled }
        XCTAssertEqual(probe.reverts.value, 0, "the helper is not started for another process lifetime")
        XCTAssertEqual(interactor.model.restoreAuthorization(), .failure(.targetChanged))
        XCTAssertTrue(interactor.result.contains("거부"), interactor.result)

        probe.liveTarget = nil
        interactor.revert(); settle()
        XCTAssertEqual(probe.reverts.value, 0, "nothing is retried, even when the identity matches again")
        XCTAssertTrue(interactor.result.contains("복원 거부"), interactor.result)
        XCTAssertTrue(interactor.model.edits.requiresRecapture)
    }

    func testEditIsRefusedWhenTheHostScopeChanged() throws {
        controller.open(); captureAndWait()
        host.scope = ViewInspectionScope(deviceID: Fixture.device, bootIdentity: "boot-2", displayID: "main", presentation: "portrait", runtime: "runtime|1", generation: 2)
        applyAlpha()
        XCTAssertEqual(probe.edits.value, 0, "an edit after a reboot or display change never reaches the helper")
        XCTAssertTrue(interactor.model.edits.requiresRecapture)
        XCTAssertFalse(interactor.model.canEdit("alpha"))
    }

    func testRestoreIsRefusedLocallyWhenTheValueDiverged() throws {
        controller.open(); captureAndWait(); applyAlpha(0.25)
        interactor.model.noteLiveValue(.alpha(0.8), nodeID: child)
        interactor.revert(); settle()
        XCTAssertEqual(probe.reverts.value, 0)
        XCTAssertEqual(interactor.model.restoreAuthorization(), .failure(.valueDiverged))
        XCTAssertTrue(interactor.result.contains("복원 거부"), interactor.result)
    }

    // MARK: Invalidation, cancellation and close

    func testInvalidationReleasesAuthorityAndKeepsAReadOnlyCapture() throws {
        controller.open(); captureAndWait()
        interactor.select(child)
        XCTAssertTrue(interactor.model.canEdit("alpha"))
        controller.invalidate(reason: "화면이 바뀌었습니다.")
        waitUntil("release finished") { self.probe.releases.value == 1 && self.controller.isSettled }
        XCTAssertEqual(probe.releaseRequests.first?.reason, .targetChanged)
        XCTAssertEqual(probe.releaseRequests.first?.context.inspectionID, probe.fixture.inspection)
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertEqual(interactor.status, "화면이 바뀌었습니다.")
        XCTAssertNotNil(interactor.model.snapshot, "the previous capture stays visible")
        XCTAssertNil(interactor.model.selection)
        interactor.select(child)
        XCTAssertFalse(interactor.model.canEdit("alpha"), "a retained capture is read-only")
        XCTAssertEqual(interactor.model.context.presentationRevision, 2)
        XCTAssertEqual(probe.captures.value, 1, "an invalidation never captures by itself")
        settle()
        XCTAssertEqual(probe.releases.value, 1, "the authority is released exactly once")
    }

    func testCancellingARunningCaptureReleasesWhatArrivesLate() throws {
        controller.open()
        let gate = DispatchSemaphore(value: 0); probe.gate = gate
        interactor.capture()
        waitUntil("helper entered") { self.probe.captures.value == 1 }
        interactor.cancel()
        XCTAssertEqual(controller.phase, .idle)
        probe.gate = nil; gate.signal()
        waitUntil("late result released") { self.probe.releases.value == 1 && self.controller.isSettled }
        XCTAssertTrue(probe.sawCancellation, "the helper run saw the cancellation flag")
        XCTAssertEqual(probe.releaseRequests.first?.reason, .cancel)
        XCTAssertNil(interactor.model.snapshot, "a cancelled capture is never shown")
        XCTAssertEqual(controller.phase, .idle)
    }

    func testClosingTheInspectorReleasesAuthorityAndTellsTheHost() throws {
        controller.open(); captureAndWait()
        let first = presenters[0]
        first.dismiss() // What the window does when the user closes it.
        waitUntil("release finished") { self.probe.releases.value == 1 && self.controller.isSettled }
        XCTAssertEqual(probe.releaseRequests.first?.reason, .refresh)
        XCTAssertEqual(host.closed, 1)
        XCTAssertFalse(controller.isOpen)
        XCTAssertNil(controller.phase)
        XCTAssertTrue(first.interactor.closed)
        first.interactor.capture(); first.interactor.applyDraft(); first.interactor.revert(); settle()
        XCTAssertEqual(probe.captures.value, 1, "a closed inspector starts nothing")

        controller.open()
        XCTAssertEqual(presenters.count, 2, "reopening creates a fresh inspector")
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(interactor.model.snapshot, "the previous capture does not carry over")
        settle()
        XCTAssertEqual(probe.captures.value, 1, "reopening does not capture")

        controller.close()
        XCTAssertFalse(controller.isOpen)
        controller.open()
        XCTAssertEqual(presenters.count, 2, "a closed controller does not reopen")
        XCTAssertEqual(host.closed, 1, "the host is not called back for its own close")
    }

    func testRecordingPreparationIsOffUnlessTheHostOptsIn() throws {
        controller.open()
        XCTAssertFalse(interactor.supportsRecordingPreparation)
        XCTAssertNil(ViewInspectorBackend().prepareRecording)
        XCTAssertNotNil(ViewInspectorBackend(allowsRecordingPreparation: true).prepareRecording)
        interactor.prepareRecording(); settle()
        XCTAssertEqual(probe.helperCalls, 0)
    }

    // MARK: Command-line entry point

    func testCaptureOnceAdmitsCapturesAndReleases() throws {
        let backend = probe.backend
        let result = try offMain { try ViewInspectorIntegration.captureOnce(pid: 4242, deviceID: Fixture.device, backend: backend) }
        XCTAssertEqual(result.status, .success)
        XCTAssertEqual(probe.admits.value, 1); XCTAssertEqual(probe.captures.value, 1)
        XCTAssertEqual(probe.releases.value, 1, "the edit authority is released before returning")
        XCTAssertEqual(probe.releaseRequests.first?.reason, .close)
        XCTAssertEqual(probe.releaseRequests.first?.sequence, 2)

        probe.refusal = .systemProcess
        assertThrows(ViewTargetEligibility.Refusal.systemProcess) { _ = try offMain { try ViewInspectorIntegration.captureOnce(pid: 4242, deviceID: Fixture.device, backend: backend) } }
        XCTAssertEqual(probe.captures.value, 1, "a refused target is never captured")

        probe.refusal = nil
        probe.captureResult = { try ViewCaptureResult(["status": "unsafeEntry", "message": "unsupported startup path"]) }
        assertThrows(ViewTargetEligibility.Refusal.unsupportedEntryPath("unsupported startup path")) {
            _ = try offMain { try ViewInspectorIntegration.captureOnce(pid: 4242, deviceID: Fixture.device, backend: backend) }
        }
        XCTAssertEqual(probe.releases.value, 1)
    }
}

/// The interactor alone, with callbacks that only count.
final class InteractorTests: XCTestCase {
    func testOnlyExplicitActionsReachTheCallbacks() throws {
        var captures = 0, cancels = 0, edits = 0, reverts = 0, releases = 0, focus = 0
        var complete: ((Result<ViewInspectorCapture, Error>) -> Void)?
        var callbacks = ViewInspectorCallbacks.noop
        callbacks.capture = { _, _, completion in captures += 1; complete = completion }
        callbacks.cancel = { _, _ in cancels += 1 }
        callbacks.edit = { _, _, _ in edits += 1 }
        callbacks.revert = { _, _, _ in reverts += 1 }
        callbacks.release = { _, _ in releases += 1 }
        callbacks.restoreHostFocus = { focus += 1 }
        let interactor = ViewInspectorInteractor(context: Fixture.context, callbacks: callbacks)
        var changes: [String] = []
        interactor.onChange = { change in
            switch change {
            case .state: changes.append("state")
            case .captureReplaced: changes.append("replaced")
            case .captureReleased: changes.append("released")
            case .selection: changes.append("selection")
            case .result: changes.append("result")
            }
        }

        interactor.select("a"); interactor.select(nil); interactor.applyDraft(); interactor.revert()
        XCTAssertEqual(captures + edits + reverts, 0, "selection, an empty draft and an empty restore start nothing")
        XCTAssertEqual(changes, ["selection", "selection"])

        interactor.capture()
        XCTAssertEqual(captures, 1)
        XCTAssertEqual(interactor.model.phase, .capturing)
        interactor.capture()
        XCTAssertEqual(captures, 1, "a second trigger while capturing is ignored")

        let payload = Fixture.envelope([Fixture.node("a"), Fixture.node("b")])
        complete?(.success(ViewInspectorCapture(context: Fixture.context, payload: payload)))
        XCTAssertEqual(interactor.model.phase, .ready)
        XCTAssertTrue(changes.contains("replaced"))
        XCTAssertTrue(interactor.status.contains("2개 뷰"))

        interactor.select("a")
        XCTAssertEqual(interactor.model.selection, "a")
        interactor.model.draft = ("a", .hidden(true)); interactor.applyDraft()
        XCTAssertEqual(edits, 1)
        XCTAssertNotNil(interactor.model.pending)
        interactor.select("b")
        XCTAssertNil(interactor.model.pending, "changing the selection during an edit gives up the authority")
        XCTAssertEqual(interactor.model.phase, .idle)
        XCTAssertEqual(captures, 1, "and it does not capture again by itself")

        interactor.capture()
        complete?(.failure(ViewInspectorError("helper refused")))
        XCTAssertEqual(interactor.model.phase, .failed("helper refused"))
        XCTAssertTrue(interactor.status.contains("helper refused"))

        interactor.close()
        XCTAssertEqual(focus, 1)
        interactor.close(); interactor.capture()
        XCTAssertEqual(focus, 1); XCTAssertEqual(captures, 2)
        XCTAssertGreaterThan(cancels, 0); XCTAssertGreaterThan(releases, 0)
    }

    func testCleanupSummaryNamesEachVerifiedStep() throws {
        let verified = try ViewInspectorValue(["detach": "success", "childrenReaped": true, "recovery": ["verified": true]])
        XCTAssertEqual(ViewInspectorInteractor.cleanupSummary(verified), "debugger 분리: 확인\n앱 복구: 확인\n자식 프로세스 종료: 확인")
        let partial = try ViewInspectorValue(["detach": "failed", "childrenReaped": false, "recovery": ["verified": false]])
        XCTAssertEqual(ViewInspectorInteractor.cleanupSummary(partial), "debugger 분리: 미확인\n앱 복구: 미확인\n자식 프로세스 종료: 미확인")
        XCTAssertEqual(ViewInspectorInteractor.cleanupSummary(try ViewInspectorValue(NSNull())), "정리 상태 미확인")
    }
}

/// The embeddable outline view. It is created without a window and never captures by itself.
final class HierarchyBrowserViewTests: XCTestCase {
    func testBrowserShowsSnapshotsAndOnlyForwardsTheCaptureClick() throws {
        let view = ViewHierarchyBrowserView(frame: NSRect(x: 0, y: 0, width: 320, height: 480))
        var requests = 0
        view.onCapture = { requests += 1 }
        XCTAssertNil(view.window)
        XCTAssertEqual(view.rowCount, 0)
        XCTAssertTrue(view.statusText.contains("자동으로 캡처하지 않습니다"))

        view.setContext("Sample"); view.setAvailability(false, reason: "캡처할 수 없는 대상입니다.")
        XCTAssertEqual(view.statusText, "캡처할 수 없는 대상입니다.")
        view.setAvailability(true, reason: "")
        view.beginCapture()
        XCTAssertTrue(view.statusText.contains("캡처 중"))

        let leaf: [String: Any] = ["objectID": "child", "className": "UIView", "properties": [["propertyName": "alpha", "propertyValue": "0x1p-1"]]]
        let root: [String: Any] = ["objectID": "window", "className": "UIWindow", "childGroup": ["debugHierarchyObjects": [leaf]]]
        let snapshot = try ViewHierarchySnapshot.debugHierarchy(groups: ["com.apple.UIKit.UIWindow": ["debugHierarchyObjects": [root]]],
                                                                pid: 42, captureID: "fixture", capturedAt: "fixture-time")
        view.finishCapture(snapshot, error: nil)
        let rows = view.rowCount
        XCTAssertGreaterThanOrEqual(rows, 1, "the window row is shown")
        XCTAssertTrue(view.statusText.hasPrefix("fixture-time"))
        view.selectRow(0)
        XCTAssertTrue(view.detailText.contains("UIWindow") && view.detailText.contains("window"), view.detailText)

        view.invalidate()
        XCTAssertTrue(view.statusText.hasPrefix("이전 캡처"))
        XCTAssertEqual(view.rowCount, rows, "an old capture stays visible")
        view.finishCapture(nil, error: "helper refused")
        XCTAssertEqual(view.statusText, "캡처 실패 · helper refused")
        XCTAssertEqual(requests, 0, "showing, invalidating and selecting never ask for a capture")
    }
}
