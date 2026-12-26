import SwiftUI

// 앱 테마의 공통 계약. 화면 코드는 색을 직접 정하지 말고 여기 토큰을 쓴다.
// - 강조색은 루트에서 `.tint(theme.tint)`로 걸리므로 SwiftUI 컨트롤(버튼, 토글, 선택 표시)은 그대로 따라간다.
//   직접 칠하는 강조색은 `Color.accentColor` 대신 `theme.accent`(또는 `.tint` 스타일)를 쓴다.
//   `Color.accentColor`는 macOS 강조색을 가리킬 수 있어 테마를 따라가지 않을 수 있다.
// - 그 밖의 색(캔버스 배경, 카드, 터치 표시 등)은 `@Environment(\.theme)`로 읽는다.
//   `theme.surface`처럼 바로 쓰거나 `theme.colors.surface.color`로 읽는다.
// - 라이트/다크는 `appearance`로 정하고, 각 토큰은 라이트·다크 값을 따로 가질 수 있다(`ThemeColor`).
// 테마 파일 형식(JSON)과 검사는 ThemeFile, 설치·선택·내려받기는 ThemeStore가 맡는다.

/// 라이트·다크마다 다른 값을 가질 수 있는 색. JSON에서는 "#RRGGBB", "#RRGGBBAA" 또는 {"light": "...", "dark": "..."}.
struct ThemeColor: Codable, Hashable, Sendable {
    var light: String
    var dark: String

    init(_ both: String) { light = both; dark = both }
    init(light: String, dark: String) { self.light = light; self.dark = dark }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer().decode(String.self) {
            self.init(single)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(light: try c.decode(String.self, forKey: .light), dark: try c.decode(String.self, forKey: .dark))
    }

    func encode(to encoder: Encoder) throws {
        if light == dark {
            var c = encoder.singleValueContainer()
            try c.encode(light)
        } else {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(light, forKey: .light)
            try c.encode(dark, forKey: .dark)
        }
    }

    private enum CodingKeys: String, CodingKey { case light, dark }

    /// 지금 모양(라이트·다크)에 맞춰 바뀌는 SwiftUI 색.
    var color: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: dark ? self.dark : self.light) ?? .systemBlue
        })
    }

    var nsColor: NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: dark ? self.dark : self.light) ?? .systemBlue
        }
    }
}

/// 앱 모양. system은 macOS 설정을 따른다.
enum ThemeAppearance: String, Codable, CaseIterable, Sendable {
    case system, light, dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 테마 하나. 내장 테마와 내려받은 테마가 같은 형식이다.
package struct AppTheme: Codable, Hashable, Sendable, Identifiable {
    /// 소문자·숫자·점·하이픈·밑줄로 된 식별자(예: midnight, bbdyno.sakura). 내장 테마는 "builtin."으로 시작한다.
    package var id: String
    package var name: String
    var author: String?
    var version: String?
    var summary: String?
    var appearance: ThemeAppearance
    var colors: Colors
    /// 창 뒤 비침 정도(0 = 불투명, 1 = 가장 투명). 없으면 0. 사용자가 설정에서 덮어쓸 수 있다.
    var translucency: Double? = nil
    /// 언어별 설명. 없으면 `summary`만 있다.
    var summaries: ThemeSummaries? = nil

    struct Colors: Codable, Hashable, Sendable {
        /// 강조색(선택, 주요 버튼, 슬라이더 등).
        var accent: ThemeColor
        /// 기기 뒤 캔버스 배경.
        var canvas: ThemeColor
        /// 캔버스 가운데에 은은하게 까는 빛(투명도 포함 권장).
        var canvasGlow: ThemeColor
        /// 인스펙터·카드 배경.
        var surface: ThemeColor
        /// 카드 안의 한 단계 더 올라온 면(선택하지 않은 타일 등).
        var elevated: ThemeColor
        /// 구분선.
        var separator: ThemeColor
        /// 화면 위 터치 표시.
        var touch: ThemeColor
        /// 진행 중·성공 표시.
        var success: ThemeColor
        /// 경고·실패 표시.
        var danger: ThemeColor
    }

    static let system = AppTheme(
        id: "builtin.system", name: String(localized: "시스템"), author: "GestureHub", version: "1",
        summary: String(localized: "macOS 설정을 따릅니다"), appearance: .system,
        colors: .init(accent: ThemeColor(light: "#0A84FF", dark: "#0A84FF"),
                      canvas: ThemeColor(light: "#ECECEE", dark: "#1C1C1E"),
                      canvasGlow: ThemeColor(light: "#0A84FF14", dark: "#0A84FF24"),
                      surface: ThemeColor(light: "#F5F5F7", dark: "#232325"),
                      elevated: ThemeColor(light: "#FFFFFF", dark: "#2C2C2E"),
                      separator: ThemeColor(light: "#00000014", dark: "#FFFFFF1A"),
                      touch: ThemeColor(light: "#0A84FF", dark: "#409CFF"),
                      success: ThemeColor(light: "#34C759", dark: "#30D158"),
                      danger: ThemeColor(light: "#FF3B30", dark: "#FF453A")))

    static let light: AppTheme = {
        var t = AppTheme.system
        t.id = "builtin.light"; t.name = String(localized: "라이트"); t.summary = String(localized: "늘 밝은 모양"); t.appearance = .light
        return t
    }()

    static let dark: AppTheme = {
        var t = AppTheme.system
        t.id = "builtin.dark"; t.name = String(localized: "다크"); t.summary = String(localized: "늘 어두운 모양"); t.appearance = .dark
        return t
    }()

    static let builtIn: [AppTheme] = [.system, .light, .dark]

    /// 앱에 들어 있는 테마인지. 지우거나 덮어쓸 수 없다.
    var isBuiltIn: Bool { id.hasPrefix("builtin.") }

    /// 내장 테마는 macOS 강조색을 그대로 따른다.
    var followsSystemAccent: Bool { isBuiltIn }

    /// 루트에 거는 `.tint` 값. nil이면 macOS 강조색.
    var tint: Color? { followsSystemAccent ? nil : colors.accent.color }

    // 자주 쓰는 토큰을 SwiftUI 색으로 바로 꺼내 쓴다.
    var accent: Color { followsSystemAccent ? Color(nsColor: .controlAccentColor) : colors.accent.color }
    var canvas: Color { colors.canvas.color }
    var canvasGlow: Color { colors.canvasGlow.color }
    var surface: Color { colors.surface.color }
    var elevated: Color { colors.elevated.color }
    var separator: Color { colors.separator.color }
    var touch: Color { colors.touch.color }
    package var success: Color { colors.success.color }
    package var danger: Color { colors.danger.color }

    /// AppKit 그리기(오버레이 등)에서 쓰는 강조색.
    var accentNSColor: NSColor { followsSystemAccent ? .controlAccentColor : colors.accent.nsColor }
    /// 화면 위 손가락 표시 색. nil이면 Simulator처럼 흰 반투명 원으로 그린다(내장 테마).
    var touchMarkColor: NSColor? { followsSystemAccent ? nil : colors.touch.nsColor }

    /// 보기 이름(라이트·다크·시스템).
    var appearanceLabel: String { appearance.label }
}

extension ThemeAppearance {
    var label: String {
        switch self {
        case .system: return String(localized: "자동")
        case .light: return String(localized: "라이트")
        case .dark: return String(localized: "다크")
        }
    }
}

extension ThemeColor {
    /// 모양을 정해 놓고 읽는 색. 미리보기처럼 지금 모양과 다르게 그려야 할 때 쓴다.
    func resolved(dark: Bool) -> Color {
        Color(nsColor: NSColor(hex: dark ? self.dark : light) ?? .systemBlue)
    }

    /// 두 값이 모두 올바른 색인지.
    var isValid: Bool { NSColor(hex: light) != nil && NSColor(hex: dark) != nil }
}

/// 지금 실제로 쓰는 창 뒤 비침 정도(0...1). 테마 값, 사용자 설정, "투명도 줄이기"를 모두 반영한 값이다.
/// 캔버스나 인스펙터 바탕을 칠할 때 `theme.surface.opacity(1 - 0.5 * translucency)`처럼 쓴다.
private struct ThemeTranslucencyKey: EnvironmentKey {
    static let defaultValue: Double = 0
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = AppTheme.system
}

extension EnvironmentValues {
    var themeTranslucency: Double {
        get { self[ThemeTranslucencyKey.self] }
        set { self[ThemeTranslucencyKey.self] = newValue }
    }

    var theme: AppTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension NSColor {
    /// "#RGB", "#RRGGBB", "#RRGGBBAA".
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let r, g, b, a: CGFloat
        if s.count == 8 {
            r = CGFloat((v >> 24) & 0xFF) / 255; g = CGFloat((v >> 16) & 0xFF) / 255
            b = CGFloat((v >> 8) & 0xFF) / 255; a = CGFloat(v & 0xFF) / 255
        } else {
            r = CGFloat((v >> 16) & 0xFF) / 255; g = CGFloat((v >> 8) & 0xFF) / 255
            b = CGFloat(v & 0xFF) / 255; a = 1
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }
}
