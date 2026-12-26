import Foundation

/// The work an inspector window can ask its owner to do. Every completion runs on the main thread.
/// Cancellation is advisory; model generations decide which results still count.
struct ViewInspectorCallbacks {
    var capture: (ViewInspectorContext, UInt64, @escaping (Result<ViewInspectorCapture, Error>) -> Void) -> Void
    var cancel: (ViewInspectorContext, UInt64) -> Void
    var edit: (ViewInspectorContext, ViewEditCommand, @escaping (Result<[String: Any], Error>) -> Void) -> Void
    var revert: (ViewInspectorContext, ViewRestoreCommand, @escaping (Result<[String: Any], Error>) -> Void) -> Void
    var release: (ViewInspectorContext, String?) -> Void
    var restoreHostFocus: () -> Void
    var prepareRecording: ((ViewInspectorContext, @escaping (Result<ViewInspectorContext, Error>) -> Void) -> Void)? = nil
    static let noop = Self(capture: { _, _, _ in }, cancel: { _, _ in }, edit: { _, _, _ in }, revert: { _, _, _ in }, release: { _, _ in }, restoreHostFocus: {})
}

/// Everything an inspector does, without any view. The window renders this object's state and
/// forwards user actions to it; tests drive it directly.
///
/// Capture, edit, restore and recording preparation start only from the methods of the same name.
/// Selecting a node or changing the camera never calls into `callbacks.capture`.
final class ViewInspectorInteractor {
    enum Change {
        /// Phase, context or gates changed: render everything.
        case state
        /// A new capture was accepted: load its textures.
        case captureReplaced(ViewInspectorSnapshot)
        /// The previous capture's textures are no longer needed.
        case captureReleased
        case selection
        /// The result line or the edit gates changed.
        case result
    }

    let model: ViewInspectorModel
    private var callbacks: ViewInspectorCallbacks
    private(set) var closed = false, preparingRecording = false
    private(set) var status = String(localized: "캡처를 시작하세요. 캡처 중 앱이 일시 정지할 수 있습니다.")
    private(set) var result = ""
    var onChange: (Change) -> Void = { _ in }

    init(context: ViewInspectorContext, callbacks: ViewInspectorCallbacks) {
        model = ViewInspectorModel(context: context); self.callbacks = callbacks
    }

    var supportsRecordingPreparation: Bool { callbacks.prepareRecording != nil }

    private func revoke() {
        callbacks.cancel(model.context, model.generation)
        callbacks.release(model.context, model.snapshot?.editing?.inspectionID)
    }
    private func isCurrent(_ generation: UInt64) -> Bool { !closed && model.generation == generation }

    func updateContext(_ context: ViewInspectorContext) {
        guard context != model.context else { return }
        revoke(); model.invalidate(context: context); onChange(.state)
    }
    func markStale(reason: String) { revoke(); model.invalidate(); status = reason; onChange(.state) }

    // MARK: Capture (explicit trigger only)

    func capture() {
        guard !closed, model.pending == nil, !model.loading, !preparingRecording else { return }
        revoke()
        guard let generation = model.beginCapture() else { return }
        result = ""; status = String(localized: "캡처 중…"); onChange(.captureReleased); onChange(.state)
        callbacks.capture(model.context, generation) { [weak self] response in
            guard let self, self.isCurrent(generation) else { return }
            do {
                let capture = try response.get(), snapshot = try ViewInspectorSnapshot.parse(capture.payload, context: capture.context)
                guard self.model.acceptBoundCapture(snapshot, generation: generation) else {
                    throw ViewInspectorError(String(localized: "이전 캡처이거나 검사 대상이 바뀌었습니다. 새로 캡처하세요."))
                }
                self.status = snapshot.nodes.isEmpty ? String(localized: "캡처에 뷰가 없습니다.") : String(localized: "\(snapshot.nodes.count)개 뷰 · 선택 없음")
                self.onChange(.captureReplaced(snapshot))
            } catch {
                self.model.fail(error.localizedDescription); self.status = String(localized: "캡처 실패: \(error.localizedDescription)")
            }
            self.onChange(.state)
        }
    }
    func cancel() { revoke(); model.invalidate(); status = String(localized: "취소됨 · 이전 캡처는 읽기 전용"); onChange(.state) }

    // MARK: Selection (local only)

    func select(_ id: String?) {
        if model.pending != nil && id != model.selection && id.flatMap({ model.snapshot?.kind($0) }) != .swiftUI {
            revoke(); model.invalidate(); model.select(id)
            status = String(localized: "선택 변경으로 작업 권한이 해제되었습니다. 새 캡처 필요"); onChange(.state); return
        }
        model.select(id)
        if let s = model.snapshot {
            status = [String(localized: "\(s.nodes.count)개 뷰"),
                      model.selection.map { String(localized: "선택: \(s.title($0))") } ?? String(localized: "선택 없음"),
                      model.stale ? String(localized: "오래됨 / 읽기 전용") : nil].compactMap { $0 }.joined(separator: " · ")
        }
        onChange(.selection)
    }

    // MARK: Edit and restore (explicit trigger only)

    func applyDraft() {
        guard !closed, let command = model.beginEdit() else { return }
        runMutation(String(localized: "적용 중…")) { callbacks.edit(model.context, command, $0) }
    }
    func revert() {
        guard !closed else { return }
        guard let command = model.beginRevert() else {
            if case .failure(let refusal) = model.restoreAuthorization(), refusal != .nothingApplied {
                result = String(localized: "복원 거부 · \(refusal.description)"); onChange(.result)
            }
            return
        }
        runMutation(String(localized: "복원 중…")) { callbacks.revert(model.context, command, $0) }
    }
    private func runMutation(_ text: String, _ call: (@escaping (Result<[String: Any], Error>) -> Void) -> Void) {
        guard let node = model.selection else { return }
        let generation = model.generation
        result = text; onChange(.result)
        call { [weak self] in self?.finish($0, generation: generation, node: node) }
    }
    private func finish(_ response: Result<[String: Any], Error>, generation: UInt64, node: String) {
        guard isCurrent(generation) else { return }
        do {
            let receipt = try ViewEditReceipt(response.get())
            guard model.complete(receipt, generation: generation, nodeID: node) else { return }
            let recapture = receipt.needsRefresh || model.edits.requiresRecapture
            result = [String(localized: "대상: \(node)"), String(localized: "상태: \(receipt.status)"), String(localized: "변경: \(receipt.outcome)"),
                      String(localized: "관측: \(receipt.observed.text)"), Self.cleanupSummary(receipt.cleanup),
                      recapture ? String(localized: "새 캡처 필요") : nil].compactMap { $0 }.joined(separator: "\n")
        } catch let refusal as ViewRestoreRefusal {
            // Refused before the helper started: the app was not touched.
            model.failOperation(generation: generation, reason: refusal)
            result = String(localized: "거부됨 · 앱을 변경하지 않았습니다. \(refusal.description)")
        } catch {
            model.failOperation(generation: generation)
            result = String(localized: "결과 불확실 · 재실행 전 새 캡처 필요: \(error.localizedDescription)")
        }
        onChange(.result)
    }
    static func cleanupSummary(_ value: ViewInspectorValue) -> String {
        guard case .object(let c) = value else { return String(localized: "정리 상태 미확인") }
        let ok: (Bool) -> String = { $0 ? String(localized: "확인") : String(localized: "미확인") }
        let recovered = if case .object(let r) = c["recovery"] { r["verified"] == .bool(true) } else { false }
        return [String(localized: "debugger 분리: \(ok(c["detach"] == .string("success")))"), String(localized: "앱 복구: \(ok(recovered))"),
                String(localized: "자식 프로세스 종료: \(ok(c["childrenReaped"] == .bool(true)))")].joined(separator: "\n")
    }

    // MARK: SwiftUI recording (explicit trigger only)

    func prepareRecording() {
        guard !closed, !preparingRecording, model.canPrepareRecording, let action = callbacks.prepareRecording else { return }
        let context = model.context
        preparingRecording = true; model.invalidate()
        status = String(localized: "검사 권한을 정리하고 SwiftUI 기록을 준비하는 중…"); onChange(.captureReleased); onChange(.state)
        action(context) { [weak self] response in
            guard let self else { return }
            self.preparingRecording = false
            guard !self.closed else { return }
            switch response {
            case .success(let bound):
                self.model.invalidate(context: bound)
                self.status = String(localized: "SwiftUI 기록 설정으로 다시 실행했습니다. 화면이 준비되면 새로 캡처하세요.")
            case .failure(let error): self.status = error.localizedDescription
            }
            self.onChange(.state)
        }
    }

    // MARK: Close

    func close() {
        guard !closed else { return }
        closed = true; revoke(); model.invalidate(); onChange(.captureReleased)
        callbacks.restoreHostFocus(); callbacks = .noop; onChange = { _ in }
    }
}
