import AppKit

/// A plain outline of one captured UIKit hierarchy, for embedding in a host panel.
///
/// It shows a snapshot the host hands in and never captures on its own: the 캡처 button only calls
/// `onCapture`. The view relations come from inside the app; they are not accessibility elements
/// and enable no input to the device.
public final class ViewHierarchyBrowserView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class Node: NSObject {
        let data: [String: Any], children: [Node]
        init(_ data: [String: Any]) { self.data = data; children = (data["children"] as? [[String: Any]] ?? []).map(Node.init) }
    }
    /// Called for an explicit click on the capture button. Main thread.
    public var onCapture: () -> Void = {}
    private let capture = NSButton(title: String(localized: "뷰 구조 캡처…"), target: nil, action: nil)
    private let state = NSTextField(wrappingLabelWithString: String(localized: "뷰 구조는 앱 내부의 UIKit 뷰 관계입니다. 접근성 요소 목록과 다르며 자동으로 캡처하지 않습니다."))
    private let target = NSTextField(wrappingLabelWithString: String(localized: "현재 기기 · 전면 앱"))
    private let properties = NSTextView(), tree = NSOutlineView()
    private var roots: [Node] = [], snapshot: [String: Any]?, context = String(localized: "현재 기기"), isStale = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        capture.target = self; capture.action = #selector(captureViews); capture.isEnabled = false
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("view"))
        tree.addTableColumn(col); tree.outlineTableColumn = col; tree.headerView = nil; tree.rowHeight = 26; tree.delegate = self; tree.dataSource = self
        tree.setAccessibilityLabel(String(localized: "캡처한 UIKit 뷰 구조 · 좌우 방향키로 펼치기와 접기"))
        properties.isEditable = false; properties.isSelectable = true; properties.isVerticallyResizable = true
        properties.isHorizontallyResizable = false; properties.textContainer?.widthTracksTextView = true
        // Frames and alpha are numbers that change between rows: monospaced digits keep them aligned.
        properties.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        properties.setAccessibilityLabel(String(localized: "선택한 뷰의 캡처 속성"))
        properties.string = String(localized: "캡처 후 뷰를 선택하면 클래스·부모·형제 순서·제공된 속성을 확인할 수 있습니다.")
        func scroll(_ doc: NSView, height: CGFloat? = nil) -> NSScrollView {
            let sv = NSScrollView(); sv.hasVerticalScroller = true; sv.documentView = doc
            if let height { sv.heightAnchor.constraint(equalToConstant: height).isActive = true }
            return sv
        }
        let treeScroll = scroll(tree), detail = scroll(properties, height: 170)
        let stack = NSStackView(views: [target, capture, state, treeScroll, detail])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            treeScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80)])
        for v in [target, state, treeScroll, detail] { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        target.font = .systemFont(ofSize: 13, weight: .semibold); state.font = .systemFont(ofSize: 11)
    }
    public required init?(coder: NSCoder) { nil }

    /// The status line under the capture button.
    public var statusText: String { state.stringValue }
    /// The details of the selected row.
    public var detailText: String { properties.string }
    public var rowCount: Int { tree.numberOfRows }

    public func setContext(_ value: String) { guard context != value else { return }; context = value; target.stringValue = String(localized: "\(value) · 전면 앱") }
    /// Enables the capture button, or disables it and shows why.
    public func setAvailability(_ allowed: Bool, reason: String) { capture.isEnabled = allowed; if !allowed { state.stringValue = reason } }
    public func focusTree() { window?.makeFirstResponder(tree) }
    /// The host started the capture it was asked for.
    public func beginCapture() { capture.isEnabled = false; invalidate(); state.stringValue = String(localized: "뷰 구조 캡처 중 · 앱이 잠시 멈출 수 있습니다…") }
    /// The shown snapshot no longer describes the screen. It stays visible, marked as old.
    public func invalidate() { isStale = true; if snapshot != nil { state.stringValue = String(localized: "이전 캡처 · 현재 화면과 다를 수 있습니다. 새 캡처로 확인하세요.") } }
    /// Shows a snapshot from `ViewHierarchySnapshot`, or the failure when there is none.
    public func finishCapture(_ snapshot: [String: Any]?, error: String?) {
        guard let snapshot, let data = snapshot["roots"] as? [[String: Any]] else {
            state.stringValue = String(localized: "캡처 실패 · \(error ?? String(localized: "유효한 뷰 구조 응답이 없습니다."))"); return
        }
        self.snapshot = snapshot; roots = data.map(Node.init); isStale = false
        target.stringValue = context + " · pid " + String(describing: snapshot["pid"] ?? "?")
        state.stringValue = (snapshot["capturedAt"] as? String ?? String(localized: "캡처 시점 미제공")) + " · "
            + (roots.isEmpty ? String(localized: "캡처한 창이 없습니다.") : String(localized: "캡처 당시 구조 · 현재 화면과 다를 수 있습니다."))
        tree.reloadData(); tree.expandItem(nil, expandChildren: false)
        properties.string = String(localized: "뷰를 선택하세요. 화면 좌표 변환이 제공되지 않은 뷰는 기기 화면에 강조를 표시하지 않습니다.")
    }
    /// Selects a row as a click does. Rows are the currently expanded outline rows.
    public func selectRow(_ row: Int) { tree.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? Node)?.children.count ?? roots.count }
    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.children.isEmpty == false }
    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { ((item as? Node)?.children ?? roots)[index] }
    public func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let row = (item as? Node)?.data else { return nil }
        let l = NSTextField(labelWithString: (row["className"] as? String ?? String(localized: "클래스 미제공")) + " · " + (row["id"] as? String ?? String(localized: "ID 미제공")))
        l.font = .systemFont(ofSize: 12); return l
    }
    public func outlineViewSelectionDidChange(_ notification: Notification) {
        guard let node = tree.item(atRow: tree.selectedRow) as? Node else { return }
        let row = node.data
        let v: (String) -> String = { guard let val = row[$0], !(val is NSNull) else { return String(localized: "제공되지 않음") }; return String(describing: val) }
        properties.string = ["✓ \(v("className"))", String(localized: "캡처 내 ID: \(v("id"))"), String(localized: "부모: \(v("parentID"))"), String(localized: "형제 순서: \(v("siblingIndex"))"),
            "frame (superview points): \(v("frame"))", "hidden: \(v("hidden")) · alpha: \(v("alpha"))",
            String(localized: "접근성 ID: \(v("accessibilityIdentifier"))"), String(localized: "접근성 레이블: \(v("accessibilityLabel"))"),
            String(localized: "기기 화면 강조 불가 · 화면 좌표와 transform이 확인되지 않았습니다.")].joined(separator: "\n") + (isStale ? "\n" + String(localized: "이전 캡처입니다.") : "")
        NSAccessibility.post(element: properties, notification: .valueChanged)
    }
    @objc private func captureViews() { onCapture() }
}
