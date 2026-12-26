import AppKit
import SwiftUI

extension View {
    /// 테마를 화면 트리에 건다: 색 토큰(\.theme), 강조색(tint), 창 뒤 비침.
    /// `window`를 주면 창 바탕을 반투명 재질로 바꿔 데스크톱이 비쳐 보이게 한다.
    package func themed(_ theme: AppTheme, translucency: Double, window: ThemedWindow? = nil) -> some View {
        modifier(ThemedModifier(theme: theme, translucency: translucency, window: window))
    }
}

/// 테마를 거는 창의 종류.
package enum ThemedWindow {
    /// 내용이 자기 바탕을 직접 칠한다. 시뮬레이터 창의 캔버스가 그렇다. 기본 테마에서도 사이드바 뒤로 데스크톱이 비친다.
    case paintsItself
    /// 바탕을 칠하지 않는 내용. 테마가 비침을 정하지 않으면 창이 불투명해야 글자를 읽을 수 있다.
    case plain

    /// 재질 없이도 창 자체를 투명하게 두는지 여부.
    func isClear(translucency: Double, sidebar: Double) -> Bool {
        translucency > 0 || (self == .paintsItself && sidebar > 0)
    }
}

private struct ThemedModifier: ViewModifier {
    let theme: AppTheme
    let translucency: Double
    let window: ThemedWindow?
    @ObservedObject private var themes = ThemeStore.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        // 손쉬운 사용의 "투명도 줄이기"가 켜져 있으면 늘 불투명하게 그린다.
        let amount = reduceTransparency ? 0 : translucency
        let sidebarVibrancy = reduceTransparency ? 0 : themes.sidebarTranslucency
        let themed = content
            .environment(\.theme, theme)
            .environment(\.themeTranslucency, amount)
            // 날짜·숫자 표기("12시간 전")를 화면 언어에 맞춘다.
            .environment(\.locale, AppLocale.current)
            .tint(theme.tint)
        if let window {
            let isClear = window.isClear(translucency: amount, sidebar: sidebarVibrancy)
            themed.containerBackground(for: .window) {
                WindowBackdrop(window: window, isVibrant: amount > 0, isClear: isClear)
            }
        } else {
            themed
        }
    }
}

/// 창의 바탕 한 장. SwiftUI는 `containerBackground`가 있는 창의 `backgroundColor`를 투명하게 두므로,
/// 재질을 숨길 때 내용이 바탕을 칠하지 않는 창은 여기서 불투명하게 칠해야 한다.
struct WindowBackdrop: View {
    let window: ThemedWindow
    let isVibrant: Bool
    let isClear: Bool

    var body: some View {
        ZStack {
            if window == .plain, !isClear { Color(nsColor: .windowBackgroundColor) }
            WindowVibrancy(enabled: isVibrant, allowSidebarBehindWindow: isClear)
        }
    }
}

/// 창 바탕 재질. 켜면 창 뒤 데스크톱이 흐리게 비친다.
/// 캔버스가 불투명한 기본 테마(amount == 0)에서도 좌측 사이드바의 `.sidebar` `behindWindow` 블러가 동작하도록
/// `allowSidebarBehindWindow`가 켜져 있으면 창의 `isOpaque`를 풀고 캔버스는 자체 매트 배경으로 불투명하게 덮는다.
private struct WindowVibrancy: NSViewRepresentable {
    let enabled: Bool
    var allowSidebarBehindWindow: Bool = false

    func makeNSView(context: Context) -> VibrancyView {
        let view = VibrancyView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        view.state = .active
        return view
    }

    func updateNSView(_ view: VibrancyView, context: Context) {
        view.configure(enabled: enabled, allowSidebarBehindWindow: allowSidebarBehindWindow)
    }

    final class VibrancyView: NSVisualEffectView {
        private var enabled = false
        private var allowSidebarBehindWindow = false

        func configure(enabled: Bool, allowSidebarBehindWindow: Bool) {
            guard self.enabled != enabled || self.allowSidebarBehindWindow != allowSidebarBehindWindow else { return }
            self.enabled = enabled
            self.allowSidebarBehindWindow = allowSidebarBehindWindow
            apply()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        /// 끄면 재질을 숨기고 창을 다시 불투명하게 둔다.
        private func apply() {
            // 화면 확인용: GESTUREHUB_VIBRANCY_PREVIEW=clear면 재질 없이 창만 투명하게 둔다(창 캡처를 배경 위에 합성해 대비를 본다).
            let clearPreview = ProcessInfo.processInfo.environment["GESTUREHUB_VIBRANCY_PREVIEW"] == "clear"
            isHidden = !enabled || clearPreview
            guard let window else { return }
            let windowClear = enabled || allowSidebarBehindWindow
            window.isOpaque = !windowClear
            window.backgroundColor = windowClear ? .clear : .windowBackgroundColor
        }
    }
}
