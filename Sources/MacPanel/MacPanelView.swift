import AppKit
import MacControl
package import SwiftUI

/// 앱 테마에서 받는 색. 강조색은 화면 트리의 tint를 따른다.
package struct MacPanelStyle: Sendable {
    let success: Color
    let danger: Color

    package init(success: Color, danger: Color) {
        self.success = success
        self.danger = danger
    }
}

/// Mac 창. 세션, 포커스와 대기열, 대상 창, 튜터, 모드, 권한, 허용한 앱을 보여 준다.
package struct MacPanelView: View {
    @ObservedObject private var model: MacPanelModel
    @ObservedObject private var permissions: PermissionsModel
    private let style: MacPanelStyle
    private let openPermissions: () -> Void

    package init(model: MacPanelModel, permissions: PermissionsModel, style: MacPanelStyle,
                 openPermissions: @escaping () -> Void) {
        self.model = model
        self.permissions = permissions
        self.style = style
        self.openPermissions = openPermissions
    }

    package var body: some View {
        Group {
            if let state = model.state {
                Form {
                    if needsAttention { access }
                    sessions(state)
                    if !state.occupancy.isEmpty { occupancy(state) }
                    if let target = state.target { picture(of: target) }
                    if let tutor = state.tutor { tutorSection(tutor) }
                    modes(state)
                    if !needsAttention { access }
                    allowedApps(state)
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            } else {
                ContentUnavailableView {
                    Label("Mac 제어가 실행 중이 아닙니다", systemImage: "rectangle.and.hand.point.up.left")
                } description: {
                    Text("이전 mac-cu 앱이 실행 중이면 종료하세요. 에이전트가 Mac 도구를 부르면 다시 시작합니다.")
                }
            }
        }
        .watchingPermissions(permissions, .access)
    }

    private var needsAttention: Bool { !permissions.state.missing.isEmpty || permissions.state.needsRestart }

    private var access: some View {
        PermissionsSection(model: permissions, style: style, openPermissions: openPermissions)
    }

    private func sessions(_ state: MacPanelState) -> some View {
        Section("에이전트 세션") {
            if state.sessions.isEmpty {
                Text("활성 에이전트 세션 없음").foregroundStyle(.secondary)
            }
            ForEach(state.sessions) { session in
                let activity = session.activity
                PartyRow(title: session.label, detail: MacPanelText.activity(activity), since: activity.since)
                    .help("PID \(String(session.pid))")
            }
        }
    }

    private func occupancy(_ state: MacPanelState) -> some View {
        Section("포커스와 대기열") {
            ForEach(state.occupancy) { entry in
                let name = MacPanelText.resource(entry.resource)
                HStack {
                    PartyRow(title: name, detail: entry.holder?.label ?? String(localized: "사용 중인 세션 없음"),
                             since: entry.holder?.since)
                    if let session = state.releasableSession(of: entry) {
                        Button("포커스 해제") { model.perform(.releaseFocus(session: session)) }
                            .accessibilityHint(entry.holder?.label ?? "")
                    }
                }
                ForEach(Array(entry.waiters.enumerated()), id: \.offset) { index, waiter in
                    PartyRow(title: waiter.label, detail: String(localized: "대기 #\(index + 1)"), since: waiter.since)
                        .padding(.leading, 16)
                }
            }
        }
    }

    @ViewBuilder
    private func picture(of target: String) -> some View {
        let name = MacPanelText.app(target)
        Section {
            if !model.canCapture {
                Text("화면 기록을 허용하고 GestureHub를 다시 시작하면 창 그림이 나옵니다.").foregroundStyle(.secondary)
            } else if let picture = model.picture {
                if let image = picture.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 280)
                        .clipShape(.rect(cornerRadius: 8))
                        .accessibilityElement()
                        .accessibilityLabel(Text("\(name) 창 그림"))
                        .accessibilityAddTraits(.isImage)
                } else {
                    Text("화면에 보이는 창이 없습니다").foregroundStyle(.secondary)
                }
                Button("새로 고침") { model.perform(.showPicture) }
            } else {
                Button("창 그림 보기") { model.perform(.showPicture) }
            }
        } header: {
            Text("대상 창 · \(name)")
        }
    }

    private func tutorSection(_ tutor: String) -> some View {
        Section("튜터") {
            HStack {
                Text(verbatim: tutor)
                Spacer()
                Button("창 앞으로") { model.perform(.showTutor) }
                Button("튜터 종료", role: .destructive) { model.perform(.endTutor) }
            }
        }
    }

    private func modes(_ state: MacPanelState) -> some View {
        Section("모드") {
            ForEach(state.modes) { mode in
                Picker(MacPanelText.mode(mode.name), selection: Binding(
                    get: { mode.value }, set: { model.perform(.setMode(name: mode.name, value: $0)) }
                )) {
                    ForEach(mode.values, id: \.self) { Text(verbatim: MacPanelText.value($0, of: mode.name)).tag($0) }
                }
            }
            if model.modesNotSaved {
                Label("모드를 저장하지 못했습니다", systemImage: "exclamationmark.triangle.fill").foregroundStyle(style.danger)
            }
        }
    }

    private func allowedApps(_ state: MacPanelState) -> some View {
        Section("항상 허용한 앱") {
            if state.allowedApps.isEmpty { Text("항상 허용한 앱 없음").foregroundStyle(.secondary) }
            ForEach(state.allowedApps, id: \.self) { app in
                Label {
                    Text(verbatim: MacPanelText.app(app)).help(app)
                } icon: {
                    if let icon = MacPanelText.icon(app) {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 18, height: 18)
                    }
                }
            }
            Button("Finder에서 보기") { model.perform(.revealAllowedApps) }
        }
    }
}

/// 이름, 하는 일, 흐른 시간.
private struct PartyRow: View {
    let title: String
    let detail: String
    let since: Date?

    var body: some View {
        LabeledContent {
            if let since {
                Text(since, style: .timer).monospacedDigit().foregroundStyle(.secondary)
            }
        } label: {
            Text(verbatim: title)
            Text(verbatim: detail)
        }
        .accessibilityElement(children: .combine)
    }
}

extension MacSession.Activity {
    var since: Date? {
        switch self {
        case .idle: nil
        case .running(_, _, let since), .waiting(_, _, let since): since
        }
    }
}
