import MacControl
package import SwiftUI

/// 메뉴의 Mac 구역을 값으로 만든다. 메뉴를 열지 않고도 검사할 수 있다.
package enum MacMenuItem: Equatable, Sendable {
    case text(String)
    case button(String, MacPanelAction)
    case choice(String, isOn: Bool, MacPanelAction)
    case menu(String, [Self])
}

extension MacPanelState {
    @MainActor package var menuItems: [MacMenuItem] {
        var items = sessions.map { MacMenuItem.text("\($0.label) · \(MacPanelText.activity($0.activity))") }
        items += occupancy.map { entry in
            let parts = [MacPanelText.resource(entry.resource), entry.holder?.label]
            let name = parts.compactMap(\.self).joined(separator: " · ")
            var rows = entry.waiters.enumerated().map { index, waiter in
                MacMenuItem.text(String(localized: "대기 #\(index + 1) · \(waiter.label)"))
            }
            if let session = releasableSession(of: entry) {
                rows.append(.button(String(localized: "포커스 해제"), .releaseFocus(session: session)))
            }
            let title = entry.waiters.isEmpty ? name : String(localized: "\(name) (대기 \(entry.waiters.count))")
            return rows.isEmpty ? .text(title) : .menu(title, rows)
        }
        if let tutor {
            items.append(.menu(String(localized: "튜터 · \(tutor)"), [
                .button(String(localized: "튜터 창 앞으로"), .showTutor),
                .button(String(localized: "튜터 종료"), .endTutor)
            ]))
        }
        items += modes.map { mode in
            .menu(MacPanelText.mode(mode.name), mode.values.map { value in
                let action = MacPanelAction.setMode(name: mode.name, value: value)
                return .choice(MacPanelText.value(value, of: mode.name), isOn: value == mode.value, action)
            })
        }
        return items
    }
}

/// 메뉴 막대 항목의 Mac 구역.
package struct MacMenuContent: View {
    @ObservedObject private var model: MacPanelModel

    package init(model: MacPanelModel) { self.model = model }

    package var body: some View {
        if let state = model.state {
            MacMenuRows(items: state.menuItems, perform: model.perform)
        } else {
            Text("Mac 제어가 실행 중이 아닙니다")
        }
    }
}

/// 권한 설정을 여는 메뉴 항목. 빠진 권한이 있으면 경고 기호와 그 이름을 보인다.
package struct PermissionsMenuItem: View {
    @ObservedObject private var model: PermissionsModel
    private let open: () -> Void

    package init(model: PermissionsModel, open: @escaping () -> Void) {
        self.model = model
        self.open = open
    }

    package var body: some View {
        let title = PermissionsText.menuTitle(model.state)
        Button(action: open) {
            if model.state.missing.isEmpty, !model.state.needsRestart {
                Text(verbatim: title)
            } else {
                Label(title, systemImage: "exclamationmark.triangle.fill")
            }
        }
    }
}

private struct MacMenuRows: View {
    let items: [MacMenuItem]
    let perform: (MacPanelAction) -> Void

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            switch item {
            case .text(let title): Text(verbatim: title)
            case let .button(title, action): Button(title) { perform(action) }
            case let .choice(title, isOn, action):
                Toggle(title, isOn: Binding(get: { isOn }, set: { _ in perform(action) }))
            case let .menu(title, rows):
                Menu(title) { Self(items: rows, perform: perform) }
            }
        }
    }
}
