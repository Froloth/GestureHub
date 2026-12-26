import SwiftUI
import AppKit

// 설정 창의 "테마" 탭: 내 테마 고르기, 파일에서 가져오기, 테마 저장소 둘러보기.

package struct ThemeSettingsPane: View {
    @EnvironmentObject var themes: ThemeStore
    @State private var dropTargeted = false
    @State private var pendingRemoval: AppTheme?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let columns = [GridItem(.adaptive(minimum: 128, maximum: 168), spacing: 14, alignment: .top)]

    package init() {}

    package var body: some View {
        Form {
            Section {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(themes.all) { theme in
                        ThemeCard(theme: theme, selected: theme.id == themes.selectedID) {
                            themes.select(theme.id)
                        }
                        .contextMenu { cardMenu(theme) }
                    }
                }
                .padding(.vertical, 6)

                HStack(spacing: 8) {
                    Label("테마 파일을 이 창에 끌어다 놓아도 가져올 수 있습니다", systemImage: "arrow.down.doc")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Button("폴더 열기") { themes.revealThemesFolder() }
                        .help("설치한 테마 파일이 있는 폴더를 Finder에서 엽니다")
                    Button("가져오기…") { themes.openImportPanel() }
                        .help("테마 파일(.ghtheme, .json)을 골라 설치합니다")
                }
                .controlSize(.small)
            } header: {
                Text("테마")
            }

            Section {
                Picker("창 뒤 비침", selection: $themes.translucencyChoice) {
                    ForEach(ThemeStore.TranslucencyChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                if reduceTransparency {
                    Label("손쉬운 사용에서 ‘투명도 줄이기’가 켜져 있어 창을 불투명하게 그립니다.", systemImage: "accessibility")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("투명도")
            } footer: {
                Text(translucencyFooter)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                catalogContent
            } header: {
                HStack {
                    Text("테마 둘러보기")
                    Spacer()
                    Button {
                        Task { await themes.refreshCatalog() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .disabled(themes.catalog == .loading)
                    .help("목록 새로고침")
                }
            } footer: {
                HStack(spacing: 4) {
                    Text("GitHub의 gesturehub-themes 저장소에서 받습니다. 직접 만든 테마도 이 저장소에 보낼 수 있습니다.")
                        .foregroundStyle(.secondary)
                    Link("저장소 열기", destination: ThemeStore.repositoryWebURL)
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { ThemeFile.fileExtensions.contains($0.pathExtension.lowercased()) }
            guard !files.isEmpty else { return false }
            themes.importFiles(files)
            return true
        } isTargeted: { dropTargeted = $0 }
        .overlay { if dropTargeted { DropHighlight() } }
        .overlay(alignment: .bottom) {
            if let notice = themes.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: themes.notice)
        .animation(.snappy, value: dropTargeted)
        .confirmationDialog(removalTitle, isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                            presenting: pendingRemoval) { theme in
            Button("휴지통으로 옮기기", role: .destructive) { themes.remove(theme.id) }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("테마 파일을 휴지통으로 옮깁니다. 지금 쓰고 있는 테마라면 시스템 테마로 돌아갑니다.")
        }
        .task { themes.loadCatalogIfNeeded() }
    }

    private var translucencyFooter: String {
        let themeValue = ThemeStore.TranslucencyChoice.describe(themes.current.translucency ?? 0)
        if themes.translucencyChoice == .theme {
            return String(localized: "좌측 사이드바와 기기 뒤 캔버스에 데스크톱이 흐리게 비쳐 보입니다. 지금 테마 ‘\(themes.current.name)’의 기본값은 ‘\(themeValue)’입니다.")
        }
        return String(localized: "좌측 사이드바와 기기 뒤 캔버스에 데스크톱이 흐리게 비쳐 보입니다. 테마 기본값(‘\(themeValue)’) 대신 이 설정을 씁니다.")
    }

    private var removalTitle: String {
        String(localized: "‘\(pendingRemoval?.name ?? "")’ 테마를 지울까요?")
    }

    @ViewBuilder
    private func cardMenu(_ theme: AppTheme) -> some View {
        Button("적용") { themes.select(theme.id) }
            .disabled(theme.id == themes.selectedID)
        Divider()
        Button("파일로 내보내기…") { themes.export(theme) }
        if !theme.isBuiltIn {
            Button("Finder에서 보기") { themes.revealThemesFolder() }
            Divider()
            Button("삭제…", role: .destructive) { pendingRemoval = theme }
        }
    }

    // MARK: 카탈로그

    @ViewBuilder
    private var catalogContent: some View {
        switch themes.catalog {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("테마 목록을 불러오는 중…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
        case .failed(let title, let detail):
            CatalogUnavailableView(title: title, detail: detail) {
                Task { await themes.refreshCatalog() }
            }
        case .loaded(let entries):
            if entries.isEmpty {
                CatalogUnavailableView(title: String(localized: "아직 올라온 테마가 없습니다"), detail: String(localized: "곧 새 테마가 올라옵니다. 직접 만든 테마를 보내 주셔도 좋습니다."), retry: nil)
            } else {
                ForEach(entries) { entry in
                    CatalogRow(entry: entry)
                }
            }
        }
    }
}

/// 내 테마 한 칸: 미리보기와 이름. 고른 테마에는 강조색 테두리.
struct ThemeCard: View {
    let theme: AppTheme
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ThemePreviewTile(colors: theme.previewColors, appearance: theme.appearance, systemAccent: theme.followsSystemAccent)
                    .aspectRatio(1.6, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    }
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.14 : 0)),
                                          lineWidth: selected ? 3 : 2)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                VStack(spacing: 1) {
                    Text(theme.name)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(theme.summary(in: AppLocale.current.identifier(.bcp47)) ?? theme.name)
        .accessibilityLabel(Text("\(theme.name) 테마"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var subtitle: String {
        if theme.isBuiltIn { return theme.summary ?? theme.appearanceLabel }
        return [theme.author, theme.appearanceLabel].compactMap { $0 }.joined(separator: " · ")
    }
}

/// 카탈로그의 테마 한 줄: 작은 미리보기, 이름과 설명, 받기·적용·업데이트 단추.
struct CatalogRow: View {
    @EnvironmentObject var themes: ThemeStore
    let entry: ThemeCatalogEntry

    var body: some View {
        HStack(spacing: 12) {
            ThemePreviewTile(colors: entry.preview, appearance: entry.appearance)
                .frame(width: 76, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.name).font(.system(size: 13, weight: .semibold))
                    tag(entry.appearance.label)
                    if (entry.translucency ?? 0) > 0 {
                        tag(String(localized: "반투명"))
                    }
                }
                if let summary = entry.summary(in: AppLocale.current.identifier(.bcp47)) {
                    Text(summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text(meta)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            action
                .frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    private var meta: String {
        var parts: [String] = []
        if let author = entry.author { parts.append(author) }
        parts.append(String(localized: "버전 \(entry.version)"))
        if let local = themes.installedVersion(entry.id), ThemeFile.isNewer(entry.version, than: local) {
            parts.append(String(localized: "설치한 버전 \(local)"))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var action: some View {
        if themes.downloading.contains(entry.id) {
            ProgressView().controlSize(.small)
        } else if !themes.isInstalled(entry.id) {
            Button("받기") { Task { await themes.download(entry) } }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .help("받아서 바로 적용합니다")
        } else if ThemeFile.isNewer(entry.version, than: themes.installedVersion(entry.id)) {
            Button("업데이트") { Task { await themes.download(entry) } }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        } else if themes.selectedID == entry.id {
            Label("사용 중", systemImage: "checkmark")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        } else {
            Button("적용") { themes.select(entry.id) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
    }
}

/// 목록을 못 불러왔을 때의 조용한 안내.
struct CatalogUnavailableView: View {
    let title: String
    let detail: String
    let retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "paintpalette")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 2)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 460)
            if let retry {
                Button("다시 시도", action: retry)
                    .controlSize(.small)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }
}

/// 파일을 끌어 왔을 때 창 가장자리를 강조한다.
private struct DropHighlight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2.5, dash: [7, 5]))
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.tint.opacity(0.06)))
            .overlay {
                Label("놓으면 테마를 가져옵니다", systemImage: "square.and.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
            }
            .padding(8)
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

// MARK: - 미리보기

/// 테마를 작게 그린 앱 창: 캔버스와 빛, 기기, 도구 팔레트, 인스펙터.
/// 자동(system) 테마는 대각선으로 라이트와 다크를 나눠 보여 준다.
struct ThemePreviewTile: View {
    let colors: ThemePreviewColors
    let appearance: ThemeAppearance
    var systemAccent = false

    var body: some View {
        switch appearance {
        case .light:
            MiniAppWindow(colors: colors, dark: false, systemAccent: systemAccent)
        case .dark:
            MiniAppWindow(colors: colors, dark: true, systemAccent: systemAccent)
        case .system:
            ZStack {
                MiniAppWindow(colors: colors, dark: false, systemAccent: systemAccent)
                MiniAppWindow(colors: colors, dark: true, systemAccent: systemAccent)
                    .mask(DiagonalHalf())
            }
        }
    }
}

/// 오른쪽 아래 절반을 덮는 대각선 삼각형.
private struct DiagonalHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX * 0.62, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX * 0.38, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct MiniAppWindow: View {
    let colors: ThemePreviewColors
    let dark: Bool
    let systemAccent: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let accent = systemAccent ? Color(nsColor: .controlAccentColor) : colors.accent.resolved(dark: dark)
            let surface = colors.surface.resolved(dark: dark)
            let elevated = colors.elevated.resolved(dark: dark)
            let separator = (colors.separator ?? ThemeColor(light: "#00000014", dark: "#FFFFFF1A")).resolved(dark: dark)
            let glow = systemAccent ? Color(nsColor: .controlAccentColor).opacity(dark ? 0.22 : 0.14) : colors.canvasGlow.resolved(dark: dark)
            let inspectorWidth = w * 0.33
            let canvasMidX = (w - inspectorWidth) / 2

            ZStack(alignment: .topLeading) {
                colors.canvas.resolved(dark: dark)
                RadialGradient(colors: [glow, glow.opacity(0)], center: UnitPoint(x: canvasMidX / w, y: 0.5),
                               startRadius: 1, endRadius: w * 0.42)

                // 기기
                let phoneH = h * 0.7
                let phoneW = phoneH * 0.48
                RoundedRectangle(cornerRadius: phoneW * 0.22, style: .continuous)
                    .fill(Color(white: 0.08))
                    .overlay {
                        RoundedRectangle(cornerRadius: phoneW * 0.17, style: .continuous)
                            .fill(LinearGradient(colors: [accent.opacity(0.9), accent.opacity(0.4)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .padding(max(1.2, phoneW * 0.06))
                    }
                    .frame(width: phoneW, height: phoneH)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .position(x: canvasMidX, y: h / 2)

                // 도구 팔레트
                VStack(spacing: h * 0.03) {
                    RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(width: w * 0.035, height: w * 0.035)
                    RoundedRectangle(cornerRadius: 1.5).fill(separator).frame(width: w * 0.035, height: w * 0.035)
                    RoundedRectangle(cornerRadius: 1.5).fill(separator).frame(width: w * 0.035, height: w * 0.035)
                }
                .padding(w * 0.012)
                .background(Capsule().fill(surface.opacity(0.92)))
                .position(x: w * 0.06, y: h / 2)

                // 인스펙터
                VStack(alignment: .leading, spacing: h * 0.045) {
                    Capsule().fill(separator).frame(width: inspectorWidth * 0.45, height: max(2, h * 0.035))
                    HStack(spacing: w * 0.012) {
                        RoundedRectangle(cornerRadius: 2).fill(accent)
                        RoundedRectangle(cornerRadius: 2).fill(elevated)
                    }
                    .frame(height: h * 0.16)
                    RoundedRectangle(cornerRadius: 2).fill(elevated).frame(height: h * 0.11)
                    RoundedRectangle(cornerRadius: 2).fill(elevated).frame(height: h * 0.11)
                    Spacer(minLength: 0)
                    Capsule().fill(accent).frame(height: h * 0.1)
                }
                .padding(w * 0.03)
                .frame(width: inspectorWidth, height: h)
                .background(surface)
                .overlay(alignment: .leading) { Rectangle().fill(separator).frame(width: 0.5) }
                .position(x: w - inspectorWidth / 2, y: h / 2)
            }
        }
    }
}

/// 보기 메뉴의 "테마 설정…". 설정 창을 테마 탭으로 연다.
package struct ThemeSettingsMenuButton: View {
    @Environment(\.openSettings) private var openSettings
    private let select: (SettingsTab) -> Void

    package init(select: @escaping (SettingsTab) -> Void) { self.select = select }

    package var body: some View {
        Button("테마 설정…") {
            select(.theme)
            openSettings()
        }
    }
}

/// 설정 창 탭. 고른 탭은 앱의 조정자가 쥔다. 이미 만들어진 설정 창은 `storageKey`에 쓴 값을 따라오지 않는다.
package enum SettingsTab: String, CaseIterable {
    case general, permissions, theme, advanced
    package static let storageKey = "GestureHub.settingsTab"

    /// `--open-settings <탭>`. 탭 이름이 없거나 모르는 이름이면 테마다.
    package static func requested(arguments: [String]) -> SettingsTab? {
        guard let index = arguments.firstIndex(of: "--open-settings") else { return nil }
        return arguments.dropFirst(index + 1).first.flatMap(SettingsTab.init) ?? .theme
    }
}
