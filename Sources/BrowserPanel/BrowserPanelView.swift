package import SwiftUI

/// 앱 테마에서 받는 색. 강조색은 화면 트리의 tint를 따른다.
package struct BrowserPanelStyle: Sendable {
    let success: Color
    let danger: Color

    package init(success: Color, danger: Color) {
        self.success = success
        self.danger = danger
    }
}

/// 브라우저 창. 왼쪽은 모든 세션과 대기 중인 호출, 오른쪽은 고른 세션의 페이지나 내 브라우저의 탭이다.
package struct BrowserPanelView: View {
    @ObservedObject private var model: BrowserPanelModel
    private let windows: BrowserWindows
    private let window: UUID
    private let style: BrowserPanelStyle
    @Binding private var place: BrowserPlace?

    package init(windows: BrowserWindows, window: UUID, place: Binding<BrowserPlace?>, style: BrowserPanelStyle) {
        self.windows = windows
        self.window = window
        self.style = style
        model = windows.panel
        _place = place
    }

    package var body: some View {
        HSplitView {
            sidebar.frame(minWidth: 210, idealWidth: 240, maxWidth: 340)
            detail.frame(minWidth: 380, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
        }
        .onAppear { windows.show(place, in: window) }
        .onChange(of: place) { _, chosen in windows.show(chosen, in: window) }
    }

    private var chosen: Binding<BrowserPlace?> {
        Binding(get: { place }, set: { wanted in
            guard let wanted, wanted != place, windows.canShow(wanted, in: window) else { return }
            place = wanted
        })
    }

    private var sidebar: some View {
        List(selection: chosen) {
            Section("세션") {
                switch model.area {
                case .stopped:
                    if place != nil { Text("브라우저가 실행 중이 아닙니다").foregroundStyle(.secondary) }
                case .failed:
                    if place != nil { Text("브라우저 상태를 읽지 못했습니다").foregroundStyle(style.danger) }
                case .running(let state):
                    if state.sessions.isEmpty, place != nil {
                        Text("열린 브라우저 세션 없음").foregroundStyle(.secondary)
                    }
                    ForEach(state.sessions) { SessionRow(session: $0).tag(BrowserPlace.session($0.id)) }
                }
            }
            Section("내 브라우저") {
                Label("탭 목록", systemImage: "macwindow.on.rectangle").tag(BrowserPlace.ownBrowser)
            }
            if let state = model.state { activity(state) }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func activity(_ state: BrowserPanelState) -> some View {
        if !state.uses.isEmpty {
            Section("사용과 대기") {
                ForEach(state.uses) { use in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: BrowserPanelText.use(use))
                        WaiterLines(waiters: use.waiters)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        if !state.agents.isEmpty {
            Section("연결된 에이전트") {
                ForEach(state.agents, id: \.pid) { agent in
                    Text(verbatim: agent.label).help("PID \(String(agent.pid))")
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch place {
        case .session(let id):
            BrowserPageView(
                page: windows.page(for: id), panel: model, row: model.state?.session(id), style: style)
                .id(id)
        case .ownBrowser:
            OwnBrowserView(home: model.source?.home, style: style)
        case nil:
            nothingChosen
        }
    }

    @ViewBuilder private var nothingChosen: some View {
        switch model.area {
        case .stopped:
            ContentUnavailableView {
                Label("브라우저가 실행 중이 아닙니다", systemImage: "globe")
            } description: {
                Text("에이전트가 브라우저 도구를 부르면 시작합니다.")
            }
        case .failed(let reason):
            BrowserFailureView(title: "브라우저 상태를 읽지 못했습니다", reason: reason, retryTitle: "다시 시도", style: style) {
                Task { await model.refresh() }
            }
        case .running(let state) where state.sessions.isEmpty:
            ContentUnavailableView("열린 브라우저 세션 없음", systemImage: "globe")
        case .running:
            ContentUnavailableView("세션을 고르세요", systemImage: "globe")
        }
    }
}

/// 읽지 못한 까닭의 전체 글과 다시 해 보는 단추. 설정 파일의 오류는 고칠 파일과 방법을 그 글이 말한다.
struct BrowserFailureView: View {
    let title: LocalizedStringKey
    let reason: String
    let retryTitle: LocalizedStringKey
    let style: BrowserPanelStyle
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(style.danger)
            }
        } description: {
            Text(verbatim: reason).textSelection(.enabled)
        } actions: {
            Button(retryTitle, action: retry)
        }
    }
}

/// 양식 안의 같은 것.
struct BrowserFailureRow: View {
    let reason: String
    /// 작은 글씨로 덧붙이는 원문.
    var detail: String?
    let style: BrowserPanelStyle
    /// 권한을 켜는 곳을 연다.
    var settings: (() -> Void)?
    /// 앞의 시도가 끝나지 않았다.
    var isBusy = false
    let retry: () -> Void

    var body: some View {
        LabeledContent {
            if let settings { Button("시스템 설정 열기", action: settings) }
            Button("다시 시도", action: retry).disabled(isBusy)
        } label: {
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(style.danger)
                .textSelection(.enabled)
            if let detail { Text(verbatim: detail).textSelection(.enabled) }
        }
    }
}

private struct SessionRow: View {
    let session: BrowserSession

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: session.id.name).fontWeight(.medium)
                Spacer(minLength: 4)
                Text(verbatim: BrowserPanelText.backend(session.id.backend))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: BrowserPanelText.controller(session.controller))
                .font(.caption)
                .foregroundStyle(.secondary)
            WaiterLines(waiters: session.waiters)
        }
        .lineLimit(2)
        .help(session.detail)
        .accessibilityElement(children: .combine)
    }
}

private struct WaiterLines: View {
    let waiters: [String]

    var body: some View {
        ForEach(Array(BrowserPanelText.waiting(waiters).enumerated()), id: \.offset) { _, line in
            Text(verbatim: line).font(.caption).foregroundStyle(.secondary)
        }
    }
}
