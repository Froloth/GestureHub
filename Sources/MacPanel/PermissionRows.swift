import AppKit
import MacControl
import SwiftUI

/// 상태를 기호, 글, 색으로 함께 보인다.
struct PermissionBadge: View {
    let text: String
    let symbol: String
    let color: Color

    init(_ status: AccessStatus?, style: MacPanelStyle) {
        text = PermissionsText.status(status)
        (symbol, color) = switch status {
        case .allowed: ("checkmark.circle.fill", style.success)
        case .needsRestart: ("arrow.clockwise.circle.fill", .primary)
        case .missing: ("exclamationmark.triangle.fill", style.danger)
        case nil: ("ellipsis.circle", .secondary)
        }
    }

    init(_ status: AutomationStatus?, style: MacPanelStyle) {
        text = PermissionsText.status(status)
        (symbol, color) = switch status {
        case .allowed: ("checkmark.circle.fill", style.success)
        case .denied: ("xmark.circle.fill", style.danger)
        case .notAsked: ("questionmark.circle", .primary)
        case .notRunning: ("moon.zzz", .secondary)
        case .failed: ("exclamationmark.triangle.fill", style.danger)
        case nil: ("ellipsis.circle", .secondary)
        }
    }

    /// 색은 기호에만 쓴다. 밝은 배경의 초록과 빨강 글은 대비가 4.5:1에 못 미친다.
    var body: some View {
        Label {
            Text(verbatim: text).foregroundStyle(.primary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
    }
}

struct ProblemRow: View {
    let problem: PermissionProblem
    let style: MacPanelStyle

    var body: some View {
        Label {
            Text(verbatim: PermissionsText.problem(problem))
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(style.danger)
        }
    }
}

/// Mac 창의 권한 구역. 상태와 가장 급한 동작만 보이고, 나머지는 설정의 권한 탭에 있다.
struct PermissionsSection: View {
    @ObservedObject var model: PermissionsModel
    let style: MacPanelStyle
    let openPermissions: () -> Void

    var body: some View {
        Section(PermissionsText.title) {
            ForEach(MacMenu.Access.allCases, id: \.self) { access in
                let name = PermissionsText.access(access), status = model.state.access[access]
                LabeledContent {
                    PermissionBadge(status, style: style)
                    if status == .missing {
                        Button("허용 요청…") { model.perform(.request(access)) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityLabel(Text("\(name) 허용 요청…"))
                    } else if status == .needsRestart {
                        Button("앱 다시 시작") { model.perform(.relaunch(resetting: [])) }
                            .buttonStyle(.borderedProminent)
                    }
                } label: {
                    Text(verbatim: name)
                }
            }
            if let problem = model.problem { ProblemRow(problem: problem, style: style) }
            Button("권한 설정…", action: openPermissions)
        }
        .disabled(model.isRelaunching)
    }
}

/// 시스템 설정의 목록으로 끌어다 놓는 앱.
struct AppPill: View {
    let app: URL

    var body: some View {
        let name = PermissionsText.name(of: app)
        HStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 24, height: 24)
            Text(verbatim: name).lineLimit(1)
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .background(.quaternary, in: .capsule)
        .overlay(AppDragHandle(app: app))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("시스템 설정으로 끌어다 놓을 앱: \(name)"))
    }
}

/// 앱 번들의 파일 URL을 끈다. 떠 있는 권한 안내와 같은 방법이라 시스템 설정이 받는다.
private struct AppDragHandle: NSViewRepresentable {
    let app: URL

    func makeNSView(context _: Context) -> AppDragView { AppDragView(app: app) }

    func updateNSView(_ view: AppDragView, context: Context) {
        view.app = app
        view.isEnabled = context.environment.isEnabled
    }
}

final class AppDragView: NSView, NSDraggingSource {
    var app: URL
    /// AppKit은 SwiftUI의 `disabled`를 모른다.
    var isEnabled = true {
        didSet { if isEnabled != oldValue { window?.invalidateCursorRects(for: self) } }
    }
    /// 검사는 이것을 바꿔 끼워 진짜 끌기를 시작하지 않는다.
    lazy var begin: (NSDraggingItem, NSEvent) -> Void = { [weak self] item, event in
        guard let self else { return }
        beginDraggingSession(with: [item], event: event, source: self)
    }

    init(app: URL) {
        self.app = app
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .openHand) } }
    /// 받지 않으면 끌기도 오지 않는다.
    override func mouseDown(with _: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        begin(draggingItem(at: convert(event.locationInWindow, from: nil)), event)
    }

    func draggingItem(at point: NSPoint) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: app as NSURL), side = 48.0
        item.setDraggingFrame(NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                              contents: NSWorkspace.shared.icon(forFile: app.path))
        return item
    }

    func draggingSession(_: NSDraggingSession, sourceOperationMaskFor _: NSDraggingContext) -> NSDragOperation { .copy }
}

/// 닫힌 창과 가려진 탭도 내용을 지닐 수 있으므로, 화면에 있는지를 직접 본다.
private struct PermissionsWatch: ViewModifier {
    @MainActor
    final class Host {
        weak var view: NSView?
        var isShown = false
        var isVisible: Bool {
            guard isShown, let view, !view.isHiddenOrHasHiddenAncestor else { return false }
            return view.window?.isVisible == true
        }
    }

    private struct Reader: NSViewRepresentable {
        let host: Host

        func makeNSView(context _: Context) -> NSView {
            let view = NSView()
            host.view = view
            return view
        }

        func updateNSView(_ view: NSView, context _: Context) { host.view = view }
    }

    let model: PermissionsModel
    let scope: PermissionsModel.Scope
    @State private var host = Host()

    func body(content: Content) -> some View {
        content
            .background(Reader(host: host))
            .onAppear { host.isShown = true }
            .onDisappear { host.isShown = false }
            .task { [host] in await model.watch(scope) { host.isVisible } }
    }
}

extension View {
    func watchingPermissions(_ model: PermissionsModel, _ scope: PermissionsModel.Scope) -> some View {
        modifier(PermissionsWatch(model: model, scope: scope))
    }
}
