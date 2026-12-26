import AppKit
import MetalKit
import SwiftUI

private final class InspectorDetailStack: NSStackView { override var isFlipped: Bool { true } }

/// What the controller needs from whatever shows an inspector. The window controller is the real
/// one; tests use a presenter without any window.
protocol ViewInspectorPresenter: AnyObject {
    var interactor: ViewInspectorInteractor { get }
    func present()
    func dismiss()
}

/// The inspector window: tree on the left, 3D scene in the middle, details and edit controls on the right.
///
/// It only renders `ViewInspectorInteractor` state. Opening it, selecting a node, orbiting, zooming and
/// changing the depth spacing are local display changes. A capture starts from the 캡처 button alone.
final class ViewInspectorWindowController: NSWindowController, NSWindowDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate, ViewInspectorPresenter {
    private static let orbitSteps: [(String, Float, Float)] = [(String(localized: "왼쪽 회전"), -0.15, 0), (String(localized: "오른쪽 회전"), 0.15, 0), (String(localized: "위로 회전"), 0, -0.15), (String(localized: "아래로 회전"), 0, 0.15)]
    private static let zoomSteps: [(String, Float)] = [(String(localized: "확대"), 0.15), (String(localized: "축소"), -0.15)]
    private static func wrap(_ s: String = "") -> NSTextField { NSTextField(wrappingLabelWithString: s) }
    private static func btn(_ title: String) -> NSButton { NSButton(title: title, target: nil, action: nil) }
    private static let numericFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

    let interactor: ViewInspectorInteractor
    private var model: ViewInspectorModel { interactor.model }
    private let metrics = ViewInspectorMetrics()
    private let tree = NSOutlineView(), search = NSSearchField(), scene = ViewInspectorSceneView(), alpha = NSTextField(string: "")
    private let header = wrap(), status = wrap(), detail = wrap(String(localized: "뷰를 선택하세요."))
    private let result = wrap(), rendererState = wrap(), recordingNotice = wrap(String(localized: "현재 실행 상태가 사라집니다. 기존 실행 인자와 환경 변수는 복원되지 않습니다."))
    private let captureButton = btn(String(localized: "캡처")), cancelButton = btn(String(localized: "취소")), recordingButton = btn(String(localized: "SwiftUI 기록을 켜고 다시 실행"))
    private let hidden = NSButton(checkboxWithTitle: String(localized: "hidden 초안"), target: nil, action: nil)
    private let applyHidden = btn(String(localized: "hidden 적용")), applyAlpha = btn(String(localized: "alpha 적용")), revertButton = btn(String(localized: "복원"))
    private let depth = NSSlider(value: 12, minValue: 0, maxValue: 80, target: nil, action: nil), candidates = NSPopUpButton()
    private var renderer: ViewInspectorRenderer?, timer: Timer?, visible = Set<String>(), candidateIDs: [String] = []
    private var updatingTreeSelection = false

    init(context: ViewInspectorContext, callbacks: ViewInspectorCallbacks) {
        interactor = ViewInspectorInteractor(context: context, callbacks: callbacks)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        win.title = String(localized: "3D 뷰 검사"); win.minSize = NSSize(width: 900, height: 600); win.isReleasedWhenClosed = false
        super.init(window: win); win.delegate = self; build()
        interactor.onChange = { [weak self] in self?.apply($0) }
        renderState()
        // Edit authority expires by time, so the gates are re-evaluated once a second. This reads the model only.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateGates() }
    }
    required init?(coder: NSCoder) { nil }
    deinit { timer?.invalidate() }

    // MARK: ViewInspectorPresenter

    func present() { window?.center(); showWindow(nil); window?.makeKeyAndOrderFront(nil) }
    func dismiss() { close() }

    // MARK: Layout

    private func button(_ title: String, _ action: Selector, tag: Int = 0) -> NSButton { let b = NSButton(title: title, target: self, action: action); b.tag = tag; return b }
    private func stack<S: NSStackView>(_ s: S, h: Bool = false) -> S { s.orientation = h ? .horizontal : .vertical; s.alignment = h ? .centerY : .leading; s.spacing = 8; return s }
    private func stack(_ views: [NSView], h: Bool = false) -> NSStackView { stack(NSStackView(views: views), h: h) }
    private func pinWidth(_ views: [NSView], to p: NSView) { views.forEach { $0.widthAnchor.constraint(equalTo: p.widthAnchor).isActive = true } }
    private func scroll(_ v: NSView, h: Bool = false, inset: CGFloat? = nil) -> NSScrollView {
        let s = NSScrollView(); s.hasVerticalScroller = true; s.hasHorizontalScroller = h; s.documentView = v
        if let inset {
            v.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: s.contentView.leadingAnchor, constant: inset),
                v.topAnchor.constraint(equalTo: s.contentView.topAnchor, constant: inset), v.widthAnchor.constraint(equalTo: s.contentView.widthAnchor, constant: -inset * 2)])
        }
        return s
    }
    private func build() {
        guard let content = window?.contentView else { return }
        let controls: [(NSControl, Selector, String?)] = [
            (captureButton, #selector(captureNow), nil), (cancelButton, #selector(cancelNow), nil), (recordingButton, #selector(prepareRecordingNow), nil),
            (hidden, #selector(draftHidden), nil), (applyHidden, #selector(editHidden), nil), (applyAlpha, #selector(editAlpha), nil),
            (revertButton, #selector(revertNow), nil), (depth, #selector(changeDepth), String(localized: "표시용 깊이 간격")), (candidates, #selector(chooseCandidate), String(localized: "겹친 뷰 후보"))]
        for (c, act, a11y) in controls { c.target = self; c.action = act; if let a11y { c.setAccessibilityLabel(a11y) } }
        search.placeholderString = String(localized: "뷰 검색"); search.delegate = self; search.setAccessibilityLabel(String(localized: "뷰 검색"))
        tree.columnAutoresizingStyle = .noColumnAutoresizing; tree.headerView = nil; tree.allowsEmptySelection = true; tree.allowsMultipleSelection = false
        let col = NSTableColumn(identifier: .init("view")); col.title = String(localized: "뷰"); tree.addTableColumn(col); tree.outlineTableColumn = col
        tree.delegate = self; tree.dataSource = self; tree.setAccessibilityLabel(String(localized: "캡처 뷰 계층"))
        let treeScroll = scroll(tree, h: true), left = stack([search, treeScroll])
        left.widthAnchor.constraint(greaterThanOrEqualToConstant: 190).isActive = true
        pinWidth([search, treeScroll], to: left); treeScroll.heightAnchor.constraint(equalTo: left.heightAnchor, constant: -36).isActive = true
        let orbitRow = stack(Self.orbitSteps.enumerated().map { button($0.element.0, #selector(orbitStep(_:)), tag: $0.offset) }, h: true)
        let zoomRow = stack(Self.zoomSteps.enumerated().map { button($0.element.0, #selector(zoomStep(_:)), tag: $0.offset) } + [button(String(localized: "카메라 초기화"), #selector(resetCamera))], h: true)
        let center = stack([rendererState, scene, orbitRow, zoomRow, NSTextField(labelWithString: String(localized: "표시용 깊이 간격 (pt)")), depth, candidates])
        pinWidth([scene, depth], to: center); scene.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        scene.setContentHuggingPriority(.defaultLow, for: .vertical)
        alpha.placeholderString = "alpha 0…1"; alpha.setAccessibilityLabel(String(localized: "alpha 초안 0부터 1")); alpha.delegate = self
        // Frames, coordinates, depth and alpha use monospaced digits so values do not shift while they change.
        [detail, result, alpha].forEach { $0.font = Self.numericFont }
        let editor = stack(InspectorDetailStack(views: [detail, hidden, applyHidden, NSTextField(labelWithString: String(localized: "alpha 초안")), alpha, applyAlpha, revertButton, result]))
        let right = scroll(editor, inset: 8); right.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true; pinWidth([detail, result], to: editor)
        let split = NSSplitView(); split.isVertical = true; split.dividerStyle = .thin; [left, center, right].forEach(split.addArrangedSubview)
        let metricsHost = NSHostingView(rootView: ViewInspectorMetricsView(metrics: metrics))
        let root = stack([header, stack([captureButton, cancelButton], h: true), recordingButton, recordingNotice, metricsHost, status, split])
        root.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            split.widthAnchor.constraint(equalTo: root.widthAnchor), split.heightAnchor.constraint(greaterThanOrEqualToConstant: 300),
            metricsHost.widthAnchor.constraint(equalTo: root.widthAnchor)])
        split.setPosition(240, ofDividerAt: 0); split.setPosition(830, ofDividerAt: 1)
        do { renderer = try ViewInspectorRenderer(view: scene) } catch { rendererState.stringValue = error.localizedDescription; scene.isHidden = true }
        scene.onPick = { [weak self] in self?.pick($0) }; scene.onOrbit = { [weak self] in self?.orbit($0, $1) }; scene.onZoom = { [weak self] in self?.zoom($0) }
        window?.initialFirstResponder = search
    }

    // MARK: Rendering interactor state

    private func apply(_ change: ViewInspectorInteractor.Change) {
        switch change {
        case .captureReleased: renderer?.releaseCapture()
        case .captureReplaced(let s):
            renderer?.replace(s)
            let issue = renderer.map { $0.textureFailures.isEmpty ? "" : String(localized: "텍스처 \($0.textureFailures.count)개 사용 불가 · 윤곽 표시") } ?? String(localized: "3D 사용 불가")
            let hosts = s.swiftUI?.hosts.values.sorted { $0.hostingNodeID < $1.hostingNodeID }.map(\.message) ?? []
            rendererState.stringValue = ([issue] + s.renderingLimitations + hosts).filter { !$0.isEmpty }.joined(separator: "\n")
        case .state: renderState()
        case .selection: status.stringValue = interactor.status; renderDetail()
        case .result: result.stringValue = interactor.result; updateGates()
        }
    }
    private func resetCandidates(_ title: String, ids: [String] = []) {
        candidateIDs = ids; candidates.removeAllItems(); candidates.addItem(withTitle: title); candidates.isEnabled = !ids.isEmpty
    }
    private func renderState() {
        resetCandidates(String(localized: "장면을 눌러 뷰 후보 확인")); result.stringValue = interactor.result; status.stringValue = interactor.status
        header.stringValue = model.context.targetLabel + " · "
            + String(localized: "기기 \(model.context.deviceID) · 화면 \(String(describing: model.context.displayID))") + "\n"
            + String(localized: "캡처: \(model.snapshot?.capturedAt ?? String(localized: "없음"))")
            + (model.stale ? " · " + String(localized: "오래됨 / 읽기 전용") : "")
        captureButton.title = model.snapshot == nil ? String(localized: "캡처") : String(localized: "새로 캡처"); reloadTree(); renderDetail(); updateGates()
    }
    private func reloadTree() {
        visible = model.snapshot?.visibleIDs(query: search.stringValue) ?? []
        if model.stale { visible = visible.filter { model.snapshot?.kind($0) == .uiKit } }
        let selected = model.selection.flatMap { visible.contains($0) ? $0 : nil }
        updatingTreeSelection = true
        if let s = model.snapshot, let col = tree.outlineTableColumn {
            let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            var widest: CGFloat = 190
            for id in visible {
                let depth = (s.nodes[id]?.depth ?? s.swiftUI?.nodes[id]?.depth ?? 0) + 1
                let indent = CGFloat(depth) * tree.indentationPerLevel
                let titleWidth = (s.title(id) as NSString).size(withAttributes: attrs).width
                let rowWidth = indent + titleWidth + 32
                if rowWidth > widest { widest = rowWidth }
            }
            col.width = widest
        }
        tree.reloadData(); tree.deselectAll(nil); if let selected { reveal(selected) }
        updatingTreeSelection = false; if selected != model.selection { interactor.select(selected) }
    }
    private func updateMetrics() {
        metrics.phase = model.phase; metrics.retainsCapture = model.stale && model.snapshot != nil
        metrics.viewCount = model.snapshot?.nodes.count ?? 0
        if let camera = renderer?.camera { metrics.camera = camera }
        if let id = model.selection, let s = model.snapshot, let n = s.nodes[id] {
            let box = ViewInspectorMetricsFormat.bounds(corners: n.corners)
            metrics.selection = .init(title: n.className, origin: box?.origin, size: box?.size, depth: n.depth, alpha: n.alpha, hidden: n.hidden)
        } else if let id = model.selection, let s = model.snapshot, let n = s.swiftUI?.nodes[id] {
            metrics.selection = .init(title: String(n.typeName.prefix(200)), origin: nil, size: nil, depth: n.depth, alpha: nil, hidden: nil)
        } else { metrics.selection = nil }
    }
    private func updateGates() {
        let showRec = (model.canPrepareRecording && interactor.supportsRecordingPreparation) || interactor.preparingRecording
        [recordingButton, recordingNotice].forEach { $0.isHidden = !showRec }
        recordingButton.isEnabled = model.canPrepareRecording && !interactor.preparingRecording
        captureButton.isEnabled = model.pending == nil && !model.loading && !interactor.preparingRecording
        cancelButton.isEnabled = model.loading || model.pending != nil
        [applyHidden, hidden].forEach { $0.isEnabled = model.canEdit("hidden") }
        [applyAlpha, alpha].forEach { $0.isEnabled = model.canEdit("alpha") }
        let restore = model.restoreAuthorization()
        if case .success = restore { revertButton.isEnabled = true; revertButton.toolTip = nil }
        else if case .failure(let refusal) = restore { revertButton.isEnabled = false; revertButton.toolTip = refusal == .nothingApplied ? nil : refusal.description }
        updateMetrics()
    }
    private func renderDetail() {
        defer { updateGates() }
        renderer?.selection = model.selection; scene.needsDisplay = true; hidden.state = .off; alpha.stringValue = ""
        if let id = model.selection, let n = model.snapshot?.swiftUI?.nodes[id] {
            renderer?.selection = nil; result.stringValue = ""
            let host = model.snapshot?.swiftUI?.hosts[n.hostingNodeID], img = host?.compositeAssetID == nil ? String(localized: "사용 불가") : String(localized: "hosting subtree 합성 이미지")
            let props = n.properties.map { "property \($0.id): \($0.original.displayText(limit: 1500))" }.joined(separator: "\n")
            detail.stringValue = [String(localized: "SwiftUI · 읽기 전용"), String(n.typeName.prefix(2000)), "ID: \(n.id)", host?.message ?? "",
                                  String(localized: "소스 위치: 사용 불가"), String(localized: "좌표: 검증되지 않음 · 트리에만 표시"),
                                  String(localized: "이미지: \(img)"), "", props].joined(separator: "\n")
            return
        }
        guard let id = model.selection, let n = model.snapshot?.nodes[id] else { detail.stringValue = String(localized: "뷰를 선택하세요."); return }
        let hostNote = model.snapshot?.swiftUI?.hosts[id].map { "\n\($0.message)\n" + String(localized: "렌더링: \($0.rendering.displayText(limit: 1000))") } ?? ""
        let prov = (n.assetID.flatMap { model.snapshot?.assets[$0]?.provenance } ?? n.unavailableReason ?? String(localized: "텍스처 없음 · 윤곽만 표시")) + hostNote
        let props = n.properties.map { "\($0.name): \($0.name == "snapshotImage" ? "Image payload (see texture provenance)" : $0.value.displayText()) [fetchStatus: \($0.fetchStatus.displayText(limit: 200))]" }.joined(separator: "\n")
        detail.stringValue = String(localized: "선택: \(n.className)") + "\n\(n.label)\n" + String(localized: "뷰 ID: \(n.id)")
            + "\nwindow: \(n.windowID ?? "Unavailable")\nscreen: \(n.screenID ?? "Unavailable")\nhidden: \(n.hidden.map { "\($0)" } ?? "Unavailable") · alpha: \(n.alpha.map { "\($0)" } ?? "Unavailable")\n\(prov)\n\(n.assetID.flatMap { renderer?.textureFailures[$0] } ?? "")\n\n\(props)"
        hidden.state = n.hidden == true ? .on : .off; alpha.stringValue = n.alpha.map { "\($0)" } ?? ""
        if let d = model.draft, d.nodeID == id { switch d.value { case .hidden(let b): hidden.state = b ? .on : .off; case .alpha(let a): alpha.stringValue = "\(a)" } }
    }

    // MARK: Selection (local)

    private func reveal(_ id: String) {
        guard model.snapshot?.kind(id) != nil else { return }
        func expand(_ nodeID: String) { guard let p = model.snapshot?.parent(nodeID) else { return }; expand(p); tree.expandItem(p as NSString) }
        let prev = updatingTreeSelection; updatingTreeSelection = true; defer { updatingTreeSelection = prev }
        expand(id); let row = tree.row(forItem: id as NSString)
        if row >= 0 { tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false); tree.scrollRowToVisible(row) }
    }
    private func selectAndReveal(_ id: String) { interactor.select(id); reveal(id) }
    private func pick(_ p: SIMD2<Float>) {
        let ids = renderer?.candidates(at: p) ?? []
        resetCandidates(ids.isEmpty ? String(localized: "선택 후보 없음") : String(localized: "겹친 뷰 \(ids.count)개 — 선택"), ids: ids)
        for id in ids { let n = model.snapshot?.nodes[id]; candidates.addItem(withTitle: "\(n?.className ?? "") \(n?.label ?? "") · \(id)") }
        if ids.count == 1 { selectAndReveal(ids[0]) }
    }
    @objc private func chooseCandidate() { let i = candidates.indexOfSelectedItem - 1; if candidateIDs.indices.contains(i) { selectAndReveal(candidateIDs[i]) } }
    private func children(_ item: Any?) -> [String] {
        ((item as? String).flatMap { model.snapshot?.children($0) } ?? model.snapshot?.roots ?? []).filter { visible.contains($0) }
    }
    func outlineView(_ ov: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { children(item).count }
    func outlineView(_ ov: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { children(item)[index] as NSString }
    func outlineView(_ ov: NSOutlineView, isItemExpandable item: Any) -> Bool { !children(item).isEmpty }
    func outlineView(_ ov: NSOutlineView, viewFor col: NSTableColumn?, item: Any) -> NSView? {
        guard let id = item as? String, let s = model.snapshot, s.kind(id) != nil else { return nil }
        return NSTextField(labelWithString: s.title(id))
    }
    func outlineViewSelectionDidChange(_ n: Notification) { if !updatingTreeSelection { interactor.select(tree.item(atRow: tree.selectedRow) as? String) } }
    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSSearchField === search {
            reloadTree(); status.stringValue = visible.isEmpty ? String(localized: "검색 결과 없음") : String(localized: "검색 결과 · 선택하려면 행을 누르세요.")
        } else if obj.object as? NSTextField === alpha, let id = model.selection, model.canEdit("alpha"), let a = Double(alpha.stringValue) {
            model.draft = (id, .alpha(a))
        }
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if c === search, sel == #selector(NSResponder.moveDown(_:)) { window?.makeFirstResponder(tree); return true }; return false
    }
    override func cancelOperation(_ sender: Any?) {
        if !candidateIDs.isEmpty { candidateIDs = []; candidates.removeAllItems(); return }
        if model.draft != nil { model.draft = nil; renderDetail(); return }
        if model.loading || model.pending != nil { cancelNow(); return }; close()
    }

    // MARK: Explicit actions

    @objc private func captureNow() { interactor.capture() }
    @objc private func cancelNow() { interactor.cancel() }
    @objc private func prepareRecordingNow() { interactor.prepareRecording() }
    @objc private func draftHidden() { if let id = model.selection { model.draft = (id, .hidden(hidden.state == .on)) } }
    @objc private func editHidden() { draftHidden(); interactor.applyDraft() }
    @objc private func editAlpha() {
        guard let id = model.selection, model.canEdit("alpha"), let a = Double(alpha.stringValue), a.isFinite, (0...1).contains(a) else {
            result.stringValue = String(localized: "alpha는 0…1의 유한값이어야 합니다."); return
        }
        model.draft = (id, .alpha(a)); interactor.applyDraft()
    }
    @objc private func revertNow() { interactor.revert() }

    // MARK: Camera (display only)

    private func orbit(_ x: Float, _ y: Float) {
        guard var camera = renderer?.camera else { return }
        camera.orbit(dx: x, dy: y); renderer?.setCamera(camera); updateMetrics()
    }
    private func zoom(_ d: Float) {
        guard var camera = renderer?.camera else { return }
        camera.zoom(by: d); renderer?.setCamera(camera); updateMetrics()
    }
    /// Step buttons and reset are discrete moves: eased unless Reduce Motion is on.
    private func move(_ change: (inout ViewInspectorCamera) -> Void) {
        guard var camera = renderer?.camera else { return }
        change(&camera); renderer?.moveCamera(to: camera); metrics.camera = camera
    }
    @objc private func orbitStep(_ b: NSButton) { let s = Self.orbitSteps[b.tag]; move { $0.orbit(dx: s.1, dy: s.2) } }
    @objc private func zoomStep(_ b: NSButton) { let s = Self.zoomSteps[b.tag]; move { $0.zoom(by: s.1) } }
    @objc private func resetCamera() { depth.doubleValue = 12; move { $0 = ViewInspectorCamera() } }
    @objc private func changeDepth() {
        guard var camera = renderer?.camera else { return }
        camera.setDepthSpacing(depth.floatValue); renderer?.setCamera(camera); updateMetrics()
    }

    func windowWillClose(_ n: Notification) {
        timer?.invalidate(); timer = nil
        scene.onPick = { _ in }; scene.onOrbit = { _, _ in }; scene.onZoom = { _ in }
        interactor.close(); renderer?.releaseCapture()
    }
}
