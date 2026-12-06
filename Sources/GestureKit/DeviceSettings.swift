import Foundation

/// 글자 크기(Dynamic Type) 단계. simctl ui content_size 값과 같다.
public enum ContentSize: String, Codable, CaseIterable, Sendable, Identifiable {
    case extraSmall = "extra-small"
    case small
    case medium
    case large
    case extraLarge = "extra-large"
    case extraExtraLarge = "extra-extra-large"
    case extraExtraExtraLarge = "extra-extra-extra-large"
    case accessibilityMedium = "accessibility-medium"
    case accessibilityLarge = "accessibility-large"
    case accessibilityExtraLarge = "accessibility-extra-large"
    case accessibilityExtraExtraLarge = "accessibility-extra-extra-large"
    case accessibilityExtraExtraExtraLarge = "accessibility-extra-extra-extra-large"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .extraSmall: return String(localized: "아주 작게 (XS)")
        case .small: return String(localized: "작게 (S)")
        case .medium: return String(localized: "조금 작게 (M)")
        case .large: return String(localized: "기본 (L)")
        case .extraLarge: return String(localized: "크게 (XL)")
        case .extraExtraLarge: return String(localized: "더 크게 (XXL)")
        case .extraExtraExtraLarge: return String(localized: "가장 크게 (XXXL)")
        case .accessibilityMedium: return String(localized: "손쉬운 사용 1 (AX1)")
        case .accessibilityLarge: return String(localized: "손쉬운 사용 2 (AX2)")
        case .accessibilityExtraLarge: return String(localized: "손쉬운 사용 3 (AX3)")
        case .accessibilityExtraExtraLarge: return String(localized: "손쉬운 사용 4 (AX4)")
        case .accessibilityExtraExtraExtraLarge: return String(localized: "손쉬운 사용 5 (AX5)")
        }
    }

    public var shortLabel: String {
        switch self {
        case .extraSmall: return "XS"
        case .small: return "S"
        case .medium: return "M"
        case .large: return "L"
        case .extraLarge: return "XL"
        case .extraExtraLarge: return "XXL"
        case .extraExtraExtraLarge: return "XXXL"
        case .accessibilityMedium: return "AX1"
        case .accessibilityLarge: return "AX2"
        case .accessibilityExtraLarge: return "AX3"
        case .accessibilityExtraExtraLarge: return "AX4"
        case .accessibilityExtraExtraExtraLarge: return "AX5"
        }
    }
}

/// 기기의 화면 표시 설정. 지원하지 않는 기기(예: 일부 watchOS·tvOS 런타임)는 nil.
public struct DeviceUISettings: Equatable, Sendable {
    public var dark: Bool?
    public var contentSize: ContentSize?
    public var increaseContrast: Bool?

    public init(dark: Bool? = nil, contentSize: ContentSize? = nil, increaseContrast: Bool? = nil) {
        self.dark = dark
        self.contentSize = contentSize
        self.increaseContrast = increaseContrast
    }
}

extension DeviceController {
    private func ui(_ args: [String]) throws -> String {
        try Shell.run("/usr/bin/xcrun", ["simctl", "ui", udid] + args).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 지금 기기의 화면 모드·글자 크기·대비 설정을 읽는다.
    public func uiSettings() -> DeviceUISettings {
        var settings = DeviceUISettings()
        switch (try? ui(["appearance"])) {
        case "dark": settings.dark = true
        case "light": settings.dark = false
        default: break
        }
        settings.contentSize = (try? ui(["content_size"])).flatMap(ContentSize.init(rawValue:))
        switch (try? ui(["increase_contrast"])) {
        case "enabled": settings.increaseContrast = true
        case "disabled": settings.increaseContrast = false
        default: break
        }
        return settings
    }

    public func setContentSize(_ size: ContentSize) throws {
        _ = try ui(["content_size", size.rawValue])
    }

    public func setIncreaseContrast(_ on: Bool) throws {
        _ = try ui(["increase_contrast", on ? "enabled" : "disabled"])
    }
}
