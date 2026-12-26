import AppKit
import MacControl
package import SwiftUI

/// 설정의 권한 탭. 상태를 보고, macOS에 요청하고, 앱의 서명이 바뀌어 듣지 않는 권한을 고친다.
package struct PermissionsView: View {
    @ObservedObject private var model: PermissionsModel
    @State private var confirming: [PermissionService]?
    private let style: MacPanelStyle

    package init(model: PermissionsModel, style: MacPanelStyle) {
        self.model = model
        self.style = style
    }

    package var body: some View {
        Form {
            if let problem = model.problem { ProblemRow(problem: problem, style: style) }
            ForEach(MacMenu.Access.allCases, id: \.self, content: access)
            appSection
            automation
            allPermissions
        }
        .formStyle(.grouped)
        .disabled(model.isRelaunching)
        .watchingPermissions(model, .everything)
        .alert(
            Text(verbatim: PermissionsText.resetTitle(confirming ?? [])),
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            presenting: confirming
        ) { services in
            Button("초기화하고 다시 시작", role: .destructive) { model.perform(.relaunch(resetting: services)) }
            Button("취소", role: .cancel) {}
        } message: { services in
            Text(verbatim: PermissionsText.resetMessage(services))
        }
    }

    private func access(_ access: MacMenu.Access) -> some View {
        let status = model.state.access[access]
        return Section {
            LabeledContent {
                PermissionBadge(status, style: style)
            } label: {
                Text(verbatim: PermissionsText.access(access))
                Text(verbatim: PermissionsText.purpose(access))
            }
            HStack {
                if status == .missing {
                    Button("허용 요청…") { model.perform(.request(access)) }
                        .buttonStyle(.borderedProminent)
                }
                Button("시스템 설정 열기") { model.perform(.openSettings(access.pane)) }
                if access == .screenRecording { restart(status) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(PermissionsText.access(access))
            resetRow([access.service], label: "시스템 설정에서 켰는데도 허용되지 않으면 초기화하세요.")
        }
    }

    @ViewBuilder
    private func restart(_ status: AccessStatus?) -> some View {
        let button = Button("앱 다시 시작") { model.perform(.relaunch(resetting: [])) }
        switch RestartOffer(status) {
        case .hidden: EmptyView()
        case .main: button.buttonStyle(.borderedProminent)
        case .plain: button
        }
    }

    private var appSection: some View {
        Section {
            HStack {
                Text("시스템 설정 목록에 앱이 없으면 끌어다 놓으세요.")
                Spacer()
                AppPill(app: model.application)
                Button("Finder에서 보기") { model.perform(.revealApp) }
            }
        }
    }

    private var automation: some View {
        Section("브라우저 자동화") {
            if let browsers = model.state.browsers {
                if browsers.isEmpty { Text("자동화할 수 있는 브라우저가 없습니다").foregroundStyle(.secondary) }
                ForEach(browsers) { BrowserRow(row: $0, model: model, style: style) }
            } else {
                Text("확인 중").foregroundStyle(.secondary)
            }
            Button("자동화 설정 열기") { model.perform(.openSettings(.automation)) }
            if model.state.browsers?.isEmpty != true {
                resetRow([.automation], label: "거부한 브라우저 권한을 다시 요청하려면 초기화하세요.")
            }
        }
    }

    private var allPermissions: some View {
        Section {
            resetRow(PermissionService.allCases, label: "앱을 바꾼 뒤 켜 둔 권한이 모두 듣지 않으면 한 번에 초기화하세요.")
        }
    }

    private func resetRow(_ services: [PermissionService], label: LocalizedStringKey) -> some View {
        let title = PermissionsText.resetButton(services, asks: model.state.asksBeforeReset(services))
        return LabeledContent {
            Button(title, role: .destructive) {
                if model.state.asksBeforeReset(services) {
                    confirming = services
                } else {
                    model.perform(.relaunch(resetting: services))
                }
            }
        } label: {
            Text(label).font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// 아이콘을 찾지 못해도 자리를 비우지 않아 이름이 줄을 맞춘다.
struct BrowserIcon: View {
    let id: String

    var body: some View {
        Group {
            if let icon = MacPanelText.icon(id) {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "globe").foregroundStyle(.secondary)
            }
        }
        .frame(width: 18, height: 18)
    }
}

/// 한 브라우저의 상태와 할 일. 거부한 브라우저는 macOS가 다시 묻지 않으므로 설정으로 보낸다.
private struct BrowserRow: View {
    let row: PermissionsState.Browser
    @ObservedObject var model: PermissionsModel
    let style: MacPanelStyle

    var body: some View {
        LabeledContent {
            if model.state.asking.contains(row.id) {
                ProgressView().controlSize(.small)
                Text("macOS 권한 요청에 답하세요")
            } else {
                PermissionBadge(row.status, style: style)
                action
            }
        } label: {
            Label {
                Text(verbatim: row.browser.name)
            } icon: {
                BrowserIcon(id: row.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.browser.name)
    }

    @ViewBuilder private var action: some View {
        switch row.status {
        case .allowed, nil: EmptyView()
        case .denied: Button("설정에서 켜기…") { model.perform(.openSettings(.automation)) }
        case .notRunning: Button("열고 권한 요청") { model.perform(.requestAutomation(row.browser)) }
        case .notAsked, .failed: Button("권한 요청") { model.perform(.requestAutomation(row.browser)) }
        }
    }
}
