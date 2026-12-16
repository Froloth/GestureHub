import SwiftUI
import AppKit
import GestureKit
import SimBridge

/// simbox/x86Sim 스타일의 좌측 통합 시뮬레이터 허브 사이드바.
/// 실행 중·일시정지 기기, 기기군별 빠른 부팅, 런타임/새 기기 관리, Linux·Windows 웹 허브 공유,
/// 하단 실시간 메모리 합계 상태 막대를 한 곳에 모은다.
struct HubSidebarView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject private var themes: ThemeStore
    @ObservedObject private var coordinator = WorkspaceCoordinator.shared
    @Environment(\.theme) private var theme
    @Environment(\.themeTranslucency) private var translucency
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    @State private var searchText = ""
    @State private var showWebPopover = false
    @State private var expandedFamilies: Set<String> = ["iPhone"]

    private var filteredDevices: [GHSimDeviceInfo] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return model.devices }
        return model.devices.filter {
            $0.name.localizedCaseInsensitiveContains(q) ||
            $0.runtimeName.localizedCaseInsensitiveContains(q) ||
            $0.productFamily.localizedCaseInsensitiveContains(q)
        }
    }

    private var bootedDevices: [GHSimDeviceInfo] {
        filteredDevices.filter(\.isBooted)
    }

    private var shutdownByFamily: [(String, [GHSimDeviceInfo])] {
        let off = filteredDevices.filter { !$0.isBooted }
        let grouped = Dictionary(grouping: off, by: \.productFamily)
        let order = ["iPhone", "iPad", "Apple Watch", "Apple TV", "Apple Vision"]
        return order.compactMap { fam in
            guard let list = grouped[fam], !list.isEmpty else { return nil }
            return (fam, list)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 검색창
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("기기 검색", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    // 실행 중 섹션
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("실행 중")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(bootedDevices.count)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .padding(.horizontal, 6)

                        if bootedDevices.isEmpty {
                            Text("실행 중인 시뮬레이터 없음")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(bootedDevices, id: \.udid) { device in
                                BootedSidebarRow(device: device)
                            }
                        }
                    }

                    // 꺼진 기기(기기군별 접이식 목록)
                    if !shutdownByFamily.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("보관함")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)

                            ForEach(shutdownByFamily, id: \.0) { family, list in
                                DisclosureGroup(
                                    isExpanded: Binding(
                                        get: { !searchText.isEmpty || expandedFamilies.contains(family) },
                                        set: { on in
                                            if on { expandedFamilies.insert(family) }
                                            else { expandedFamilies.remove(family) }
                                        }
                                    )
                                ) {
                                    VStack(spacing: 2) {
                                        ForEach(list, id: \.udid) { device in
                                            AvailableSidebarRow(device: device)
                                        }
                                    }
                                    .padding(.top, 2)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: deviceSymbol(family))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 16)
                                        Text(family)
                                            .font(.system(size: 12.5, weight: .medium))
                                        Spacer()
                                        Text("\(list.count)")
                                            .font(.system(size: 11).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 3)
                                }
                                .padding(.horizontal, 6)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }

            Divider()

            // 하단 도구 모음 (웹 공유 · 기기/런타임 추가 · 설정)
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    showWebPopover.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: model.webHubStatus.running ? "antenna.radiowaves.left.and.right" : "globe")
                            .font(.system(size: 12.5))
                            .foregroundStyle(model.webHubStatus.running ? Color.green : .secondary)
                            .frame(width: 16)
                        Text("웹 허브 공유")
                            .font(.system(size: 12.5))
                        Spacer()
                        if model.webHubStatus.running {
                            Text(":\(model.webHubStatus.port)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showWebPopover, arrowEdge: .trailing) {
                    WebHubPopoverView()
                        .environmentObject(model)
                }

                Button {
                    DeviceLibraryWindow.show()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.rectangle.on.folder")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text("기기 · 런타임 관리…")
                            .font(.system(size: 12.5))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Picker("사이드바 · 창 뒤 비침", selection: $themes.translucencyChoice) {
                        ForEach(ThemeStore.TranslucencyChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text("투명도 (\(themes.translucencyChoice.label))")
                            .font(.system(size: 12.5))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .buttonStyle(.plain)

                Button {
                    openSettings()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text("설정…")
                            .font(.system(size: 12.5))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)

            Divider()

            // simbox 스타일 실시간 실행·메모리 상태 표시줄
            HStack(spacing: 7) {
                Circle()
                    .fill(model.fleetSummary.runningCount > 0 ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
                Text("\(model.fleetSummary.runningCount)대 실행 중 · \(model.fleetSummary.totalMemoryLabel)")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if model.fleetSummary.frozenCount > 0 {
                    Text("❄️ \(model.fleetSummary.frozenCount)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.cyan)
                        .help("CPU 0% 일시정지된 시뮬레이터 수")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 236)
        .background {
            SidebarVibrancyBackground(
                themeSurface: theme.surface,
                translucency: reduceTransparency ? 0 : themes.sidebarTranslucency
            )
            .ignoresSafeArea()
        }
    }
}

/// 좌측 사이드바 배경: `투명도`가 켜져 있으면 macOS 네이티브 `.sidebar`(`behindWindow`) 블러 재질 위에 테마 표면색을 얹어
/// 우측 `.inspector` 컬럼 및 중앙 캔버스와 자연스럽게 어우러지게 하고, `끔` 또는 `투명도 줄이기`일 때는 불투명 `theme.surface`로 그린다.
private struct SidebarVibrancyBackground: View {
    let themeSurface: Color
    let translucency: Double

    var body: some View {
        ZStack {
            if translucency > 0.001 {
                SidebarVisualEffectRepresentable()
                themeSurface.opacity(max(0.18, 0.78 - 0.55 * translucency))
            } else {
                themeSurface
            }
        }
    }
}

private struct SidebarVisualEffectRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .sidebar
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

private struct BootedSidebarRow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    let device: GHSimDeviceInfo
    @State private var hovering = false

    private var isSelected: Bool { model.selectedUDID == device.udid }
    private var isFrozen: Bool { model.frozenUDIDs.contains(device.udid.uppercased()) }
    private var metrics: SimulatorDeviceMetrics? { model.fleetSummary.byUDID[device.udid] }

    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: deviceSymbol(device.productFamily))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? theme.accent : .primary)
                    .frame(width: 18, height: 18)
                Circle()
                    .fill(isFrozen ? Color.cyan : Color.green)
                    .frame(width: 6.5, height: 6.5)
                    .offset(x: 2, y: 2)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(device.runtimeName)
                    if let m = metrics, m.memoryMB > 0 {
                        Text("· \(m.memoryLabel)")
                    }
                    if isFrozen {
                        Text("· 0% CPU")
                            .foregroundStyle(.cyan)
                    }
                }
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 2)

            if hovering || isFrozen {
                HStack(spacing: 3) {
                    Button {
                        model.toggleFreeze(udid: device.udid)
                    } label: {
                        Image(systemName: isFrozen ? "play.fill" : "snowflake")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(isFrozen ? .cyan : .secondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help(isFrozen ? "즉시 깨우기 (<10ms)" : "일시정지 (CPU 0%)")

                    if hovering {
                        Button {
                            model.shutdown(device)
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.plain)
                        .help("시뮬레이터 종료")
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? theme.accent.opacity(0.15) : (hovering ? Color.primary.opacity(0.06) : .clear))
        }
        .contentShape(Rectangle())
        .onTapGesture { model.open(device) }
        .onHover { hovering = $0 }
    }
}

private struct AvailableSidebarRow: View {
    @EnvironmentObject var model: AppModel
    let device: GHSimDeviceInfo
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 5.5, height: 5.5)
            VStack(alignment: .leading, spacing: 0) {
                Text(device.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Text(device.runtimeName)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            if hovering {
                Button("켜기") {
                    model.boot(device)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.05) : .clear)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.boot(device) }
        .onHover { hovering = $0 }
    }
}

struct WebHubPopoverView: View {
    @EnvironmentObject var model: AppModel
    @State private var exposeLAN = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("라이브 웹 허브", systemImage: "globe")
                    .font(.headline)
                Spacer()
                if model.webHubStatus.running {
                    Text("실행 중")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            Text("Mac뿐 아니라 Linux·Windows·태블릿 브라우저에서도 VM 없이 실시간 화면을 보고 멀티터치·힌지·키보드를 조작합니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("같은 네트워크(Linux / Windows / LAN) 허용", isOn: $exposeLAN)
                .font(.callout)
                .disabled(model.webHubStatus.running)

            if model.webHubStatus.running {
                let activeURL = model.webHubStatus.lanURL ?? model.webHubStatus.localURL
                VStack(alignment: .leading, spacing: 6) {
                    Text(activeURL)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))

                    HStack {
                        Button("주소 복사") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(activeURL, forType: .string)
                            model.showToast(String(localized: "웹 허브 주소를 복사했습니다"))
                        }
                        Button("브라우저에서 열기") {
                            if let url = URL(string: model.webHubStatus.localURL) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Spacer()
                        Button("중지", role: .destructive) {
                            model.toggleWebHub(lan: exposeLAN)
                        }
                    }
                    .controlSize(.small)

                    HStack(spacing: 6) {
                        Button("30분 읽기 링크") {
                            model.copyExpiringWebShareLink(allowControl: false)
                        }
                        Button("30분 제어 링크") {
                            model.copyExpiringWebShareLink(allowControl: true)
                        }
                    }
                    .controlSize(.mini)
                }
            } else {
                Button {
                    model.toggleWebHub(lan: exposeLAN)
                } label: {
                    Label("웹 허브 시작 (:8080)", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}
