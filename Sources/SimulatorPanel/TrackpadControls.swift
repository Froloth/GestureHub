import SwiftUI

extension TrackpadMode {
    var label: String {
        switch self {
        case .off: return String(localized: "끔")
        case .seamless: return String(localized: "심리스 모드")
        case .focus: return String(localized: "포커스 모드")
        }
    }
}

package struct TrackpadModePicker: View {
    @ObservedObject var model: AppModel

    package init(model: AppModel) { self.model = model }

    package var body: some View {
        Picker("트랙패드", selection: Binding(get: { model.trackpadMode }, set: { model.setTrackpadMode($0) })) {
            ForEach(TrackpadMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.inline)
        .disabled(model.agentLease != nil || model.isRunning)
    }
}

struct TrackpadModeMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Menu {
            TrackpadModePicker(model: model)
        } label: {
            Label("트랙패드", systemImage: "trackpad")
        }
        .help(Text("트랙패드 · \(model.trackpadMode.label)"))
        .accessibilityValue(Text(model.trackpadMode.label))
    }
}

struct TrackpadModeBadge: View {
    let mode: TrackpadMode

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("트랙패드 · \(mode.label)", systemImage: "trackpad")
                .font(.system(size: 11.5, weight: .semibold))
            if mode == .focus {
                Text("Esc로 포커스 해제")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassPanel(cornerRadius: 12)
        .accessibilityElement(children: .combine)
        .allowsHitTesting(false)
    }
}
