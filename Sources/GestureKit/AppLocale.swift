import Foundation

/// 앱 화면 언어(번역 파일 기준)의 Locale.
/// 시스템 언어를 앱이 지원하지 않으면 영어 화면이 나오므로, 날짜·언어 이름도 그 언어로 맞춘다.
public enum AppLocale {
    public static let current = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
}
