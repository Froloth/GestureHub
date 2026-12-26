import ABPortal
import AppKit
import SwiftUI

/// 세션 하나의 페이지. 위 줄은 누가 제어하는지와 사람이 할 수 있는 일을 보여 준다.
struct BrowserPageView: View {
    @ObservedObject var page: BrowserPageModel
    @ObservedObject var panel: BrowserPanelModel
    let row: BrowserSession?
    let style: BrowserPanelStyle
    @State private var asksToRecover = false

    var body: some View {
        VStack(spacing: 0) {
            strip.padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            ZStack {
                PageHost(page: page)
                content
            }
        }
        .onChange(of: row != nil) { _, exists in
            if exists { page.retry() }
        }
        .confirmationDialog("제어권을 강제로 되돌릴까요?", isPresented: $asksToRecover) {
            Button("에이전트에게 되돌리기", role: .destructive) { Task { await panel.recover(page.id) } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("지금 제어하는 사람의 입력이 끊깁니다. 그 터미널이 없어졌을 때 쓰세요.")
        }
    }

    // MARK: - 위 줄

    private enum Holder: Equatable {
        case me, other(String?), agent(String)
    }

    private var holder: Holder {
        if page.holdsControl || page.control == .holder { return .me }
        if case .person(let name) = row?.controller {
            return name == BrowserSession.person ? .me : .other(name)
        }
        if page.control == .otherPerson { return .other(nil) }
        return .agent(BrowserPanelText.controller(row?.controller ?? .nobody))
    }

    private var isOver: Bool { page.phase == .ended }
    private var isBroken: Bool {
        guard case .failed = page.phase else { return false }
        return true
    }

    private var strip: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(verbatim: status).fontWeight(.medium)
                        if let gate = BrowserPanelText.gate(page.strip.gate) {
                            Text(verbatim: gate).foregroundStyle(.secondary)
                        }
                    }
                    Text(verbatim: subtitle).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if !isOver { buttons }
            }
            if case .requested(let reason?) = page.control, holder != .me { request(reason) }
            if case .other(let name?) = holder, !name.isEmpty { command(name) }
            if let problem = page.refusal ?? panel.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(style.danger)
            }
            if !page.strip.composition.isEmpty {
                Text("입력 중: \(page.strip.composition)").foregroundStyle(.secondary)
            }
        }
    }

    private var status: String {
        if isOver { return page.id.name }
        return switch holder {
        case .me: String(localized: "이 앱에서 제어 중")
        case .other(let name): name.map { String(localized: "사람이 제어 중 · \($0)") } ?? String(localized: "다른 사람이 제어 중")
        case .agent(let text): text
        }
    }

    private var subtitle: String {
        [BrowserPanelText.backend(page.id.backend), row?.detail, page.strip.host]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var buttons: some View {
        switch holder {
        case .me:
            if page.id.backend == .webkit {
                Button("WebKit 창 앞으로") { WebKitWindow.bringForward(page.id.name) }
            } else if page.strip.hasRegion {
                Button(page.strip.showsFull ? "영역만 보기" : "전체 보기") { page.page.toggleFull() }
            }
            Button("제어권 반환") { page.returnControl() }.buttonStyle(.borderedProminent)
        case .other:
            Button("제어권 강제 반환…", role: .destructive) { asksToRecover = true }
        case .agent where isBroken:
            // 읽지 못하는 페이지는 먼저 다시 연결한다.
            EmptyView()
        case .agent:
            if page.id.backend == .webkit, row?.detail.hasPrefix("visible") == true {
                Button("WebKit 창 앞으로") { WebKitWindow.bringForward(page.id.name) }
            }
            Button("제어하기") { page.takeControl() }
                .buttonStyle(.borderedProminent)
                .accessibilityHint("에이전트의 입력과 페이지 읽기가 반환할 때까지 멈춥니다")
        }
    }

    private func request(_ reason: String) -> some View {
        Label {
            Text(verbatim: reason)
        } icon: {
            Image(systemName: "hand.raised.fill").foregroundStyle(.tint)
        }
        .accessibilityLabel(Text("에이전트가 사람의 도움을 기다립니다. \(reason)"))
    }

    private func command(_ name: String) -> some View {
        HStack(spacing: 6) {
            Text("그 터미널에서 돌려주는 명령:")
            Text(verbatim: BrowserPanelText.returnCommand(page.id, person: name))
                .monospaced()
                .textSelection(.enabled)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    // MARK: - 페이지

    @ViewBuilder private var content: some View {
        switch page.phase {
        case .idle, .connecting:
            if !page.strip.hasPicture, page.picture == nil { ProgressView("페이지를 여는 중") }
        case .live:
            if let picture = page.picture {
                Image(nsImage: picture)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel(Text("\(page.id.name) 페이지 그림"))
            } else if page.id.backend == .webkit {
                Text("아직 연 페이지가 없습니다").foregroundStyle(.secondary)
            }
        case .ended:
            ContentUnavailableView("세션이 끝났습니다", systemImage: "globe.badge.chevron.backward")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
        case .failed(let reason):
            BrowserFailureView(title: "페이지를 읽지 못했습니다", reason: reason, retryTitle: "다시 연결", style: style) {
                page.retry()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
        }
    }
}

/// 포털의 캔버스를 창에 넣고, 창이 보이는지를 모델에 알린다.
private struct PageHost: NSViewRepresentable {
    let page: BrowserPageModel

    func makeNSView(context _: Context) -> Host { Host(page: page) }
    func updateNSView(_: Host, context _: Context) {}
    static func dismantleNSView(_ host: Host, coordinator _: ()) { host.page.setShown(false) }

    final class Host: NSView {
        let page: BrowserPageModel

        init(page: BrowserPageModel) {
            self.page = page
            super.init(frame: .zero)
            let canvas = page.page.canvasView
            canvas.frame = bounds
            canvas.autoresizingMask = [.width, .height]
            canvas.isHidden = page.id.backend == .webkit
            canvas.setAccessibilityElement(true)
            canvas.setAccessibilityRole(.image)
            canvas.setAccessibilityLabel(String(localized: "\(page.id.name) 페이지"))
            addSubview(canvas)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("the page host is built in code") }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if let window { NotificationCenter.default.removeObserver(self, name: nil, object: window) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            page.page.isPresented = window != nil
            guard let window else {
                page.setShown(false)
                return
            }
            NotificationCenter.default.addObserver(
                self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification,
                object: window)
            visibilityChanged()
        }

        @objc private func visibilityChanged() {
            page.setShown(window?.occlusionState.contains(.visible) == true)
        }
    }
}
