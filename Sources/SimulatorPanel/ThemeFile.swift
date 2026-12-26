import Foundation
import AppKit

// 테마 파일(.ghtheme 또는 .json)을 읽고 검사한다. 화면과 상관없는 순수한 코드만 둔다.
//
// 형식(formatVersion 1):
// {
//   "formatVersion": 1,
//   "id": "midnight",
//   "name": "한밤",
//   "author": "bbdyno",
//   "version": "1.0.0",
//   "summary": "깊은 남색 캔버스와 푸른 보랏빛 강조색",
//   "summaries": { "en": "Deep navy canvas" },   // 선택: 언어별 설명
//   "appearance": "dark",            // system | light | dark
//   "translucency": 0.3,             // 선택: 창 뒤 비침 0(불투명)~1. 없으면 0
//   "colors": {
//     "accent": "#7C8CFF",           // 한 값이면 라이트·다크 공통
//     "canvas": { "light": "#E9ECF5", "dark": "#0B1020" },
//     ... canvasGlow, surface, elevated, separator, touch, success, danger
//   }
// }

/// 테마 파일을 검사하다 찾은 문제들.
struct ThemeValidationError: LocalizedError, Equatable {
    var problems: [String]

    var errorDescription: String? {
        if problems.count == 1 { return problems[0] }
        return problems.map { "• \($0)" }.joined(separator: "\n")
    }
}

package enum ThemeFile {
    /// 이 앱이 읽을 수 있는 가장 새 형식.
    static let supportedFormat = 1
    /// 가져올 수 있는 파일 확장자.
    package static let fileExtensions = ["ghtheme", "json"]

    static let colorKeys = ["accent", "canvas", "canvasGlow", "surface", "elevated", "separator", "touch", "success", "danger"]

    /// 파일 내용을 검사해 테마로 바꾼다. 문제가 있으면 모두 모아 ThemeValidationError로 던진다.
    static func decode(_ data: Data) throws -> AppTheme {
        guard !data.isEmpty else { throw ThemeValidationError(problems: [String(localized: "파일이 비어 있습니다.")]) }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ThemeValidationError(problems: [String(localized: "JSON 형식이 아닙니다. 쉼표나 따옴표가 빠지지 않았는지 확인하세요.")])
        }
        guard let root = object as? [String: Any] else {
            throw ThemeValidationError(problems: [String(localized: "맨 바깥은 { }로 감싼 객체여야 합니다.")])
        }

        var problems: [String] = []

        // 형식 버전을 먼저 본다. 더 새 형식이면 나머지를 검사해도 의미가 없다.
        switch root["formatVersion"] {
        case nil:
            problems.append(String(localized: "formatVersion이 없습니다. \"formatVersion\": \(supportedFormat)을 넣으세요."))
        case let n as NSNumber where CFGetTypeID(n) != CFBooleanGetTypeID() && n.doubleValue == n.doubleValue.rounded():
            if n.intValue > supportedFormat {
                throw ThemeValidationError(problems: [String(localized: "이 테마는 더 새로운 GestureHub용입니다(형식 \(n.intValue)). 앱을 업데이트한 뒤 다시 가져오세요.")])
            }
            if n.intValue < 1 { problems.append(String(localized: "formatVersion은 1 이상이어야 합니다.")) }
        default:
            problems.append(String(localized: "formatVersion은 숫자여야 합니다(예: 1)."))
        }

        let id = root["id"] as? String ?? ""
        if root["id"] == nil {
            problems.append(String(localized: "id가 없습니다. 영문 소문자로 된 식별자를 넣으세요(예: \"my-theme\")."))
        } else if !isValidID(id) {
            problems.append(String(localized: "id \"\(id)\"를 쓸 수 없습니다. 영문 소문자·숫자·점(.)·하이픈(-)·밑줄(_)로 2~64자, 소문자나 숫자로 시작해야 합니다."))
        } else if id.hasPrefix("builtin.") {
            problems.append(String(localized: "id가 \"builtin.\"으로 시작하면 안 됩니다. 앱 내장 테마용으로 남겨 둔 이름입니다."))
        }

        let name = (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty {
            problems.append(String(localized: "name(테마 이름)이 없습니다."))
        } else if name.count > 40 {
            problems.append(String(localized: "name은 40자 이하로 써 주세요."))
        }

        let author = optionalString(root, "author", limit: 60, problems: &problems)
        let summary = optionalString(root, "summary", limit: 120, problems: &problems)
        let version = optionalString(root, "version", limit: 20, problems: &problems)
        if let version, parseVersion(version) == nil {
            problems.append(String(localized: "version \"\(version)\"을 읽을 수 없습니다. 1.0.0처럼 점으로 나눈 숫자로 써 주세요."))
        }

        var appearance = ThemeAppearance.system
        if let raw = root["appearance"] {
            if let s = raw as? String, let a = ThemeAppearance(rawValue: s) {
                appearance = a
            } else {
                problems.append(String(localized: "appearance는 \"system\", \"light\", \"dark\" 중 하나여야 합니다."))
            }
        } else {
            problems.append(String(localized: "appearance가 없습니다. \"system\", \"light\", \"dark\" 중 하나를 넣으세요."))
        }

        var translucency: Double?
        if let raw = root["translucency"] {
            if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), (0...1).contains(n.doubleValue) {
                translucency = n.doubleValue
            } else {
                problems.append(String(localized: "translucency는 0(불투명)에서 1(가장 투명) 사이의 숫자여야 합니다."))
            }
        }

        var colors: [String: ThemeColor] = [:]
        if let rawColors = root["colors"] as? [String: Any] {
            for key in colorKeys {
                guard let value = rawColors[key] else {
                    problems.append(String(localized: "colors.\(key) 색이 없습니다."))
                    continue
                }
                switch value {
                case let s as String:
                    if isValidHex(s) { colors[key] = ThemeColor(s) } else { problems.append(badHex("colors.\(key)", s)) }
                case let pair as [String: Any]:
                    let light = pair["light"] as? String
                    let dark = pair["dark"] as? String
                    if light == nil || dark == nil {
                        problems.append(String(localized: "colors.\(key)에는 light와 dark 값이 모두 있어야 합니다."))
                    } else if !isValidHex(light!) {
                        problems.append(badHex("colors.\(key).light", light!))
                    } else if !isValidHex(dark!) {
                        problems.append(badHex("colors.\(key).dark", dark!))
                    } else {
                        colors[key] = ThemeColor(light: light!, dark: dark!)
                    }
                default:
                    problems.append(String(localized: "colors.\(key)는 \"#RRGGBB\" 문자열이나 {\"light\": …, \"dark\": …} 객체여야 합니다."))
                }
            }
        } else {
            problems.append(String(localized: "colors가 없습니다. \(colorKeys.joined(separator: ", ")) 색을 모두 넣으세요."))
        }

        guard problems.isEmpty, colors.count == colorKeys.count else {
            throw ThemeValidationError(problems: problems)
        }
        return AppTheme(
            id: id, name: name, author: author, version: version, summary: summary, appearance: appearance,
            colors: .init(accent: colors["accent"]!, canvas: colors["canvas"]!, canvasGlow: colors["canvasGlow"]!,
                          surface: colors["surface"]!, elevated: colors["elevated"]!, separator: colors["separator"]!,
                          touch: colors["touch"]!, success: colors["success"]!, danger: colors["danger"]!),
            translucency: translucency, summaries: root["summaries"].map(ThemeSummaries.init))
    }

    /// 테마를 파일로 쓴다(내보내기, 새 테마의 출발점).
    static func encode(_ theme: AppTheme) throws -> Data {
        struct FileForm: Encodable {
            let formatVersion: Int
            let id: String
            let name: String
            let author: String?
            let version: String?
            let summary: String?
            let summaries: ThemeSummaries?
            let appearance: ThemeAppearance
            let translucency: Double?
            let colors: AppTheme.Colors
        }
        var id = theme.id
        if theme.isBuiltIn { id = "my-" + id.replacingOccurrences(of: "builtin.", with: "") }
        let form = FileForm(formatVersion: supportedFormat, id: id, name: theme.name, author: theme.author,
                            version: theme.version ?? "1.0.0", summary: theme.summary, summaries: theme.summaries,
                            appearance: theme.appearance,
                            translucency: (theme.translucency ?? 0) > 0 ? theme.translucency : nil, colors: theme.colors)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(form)
    }

    /// 폴더 안의 테마 파일을 모두 검사해 결과를 표준 출력에 쓴다. 모두 올바르면 true.
    package static func validateFolder(_ folder: URL) -> Bool {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { fileExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var ok = !files.isEmpty
        for file in files {
            do {
                let theme = try decode(Data(contentsOf: file))
                print("✓ \(file.lastPathComponent)  \(theme.name) \(theme.version ?? "-") \(theme.appearance.rawValue) 투명도 \(theme.translucency ?? 0)")
            } catch {
                ok = false
                print("✗ \(file.lastPathComponent)\n  \(error.localizedDescription.replacingOccurrences(of: "\n", with: "\n  "))")
            }
        }
        return ok
    }

    static func isValidID(_ id: String) -> Bool {
        id.range(of: "^[a-z0-9][a-z0-9._-]{1,63}$", options: .regularExpression) != nil
    }

    static func isValidHex(_ s: String) -> Bool {
        s.range(of: "^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$", options: .regularExpression) != nil
    }

    /// "1.2.0" → [1, 2, 0]. 숫자가 아니면 nil.
    static func parseVersion(_ s: String) -> [Int]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4 else { return nil }
        var out: [Int] = []
        for p in parts {
            guard let n = Int(p), n >= 0 else { return nil }
            out.append(n)
        }
        return out
    }

    /// a가 b보다 새 버전인지. 읽을 수 없는 버전은 0으로 본다.
    static func isNewer(_ a: String?, than b: String?) -> Bool {
        let x = a.flatMap(parseVersion) ?? [0]
        let y = b.flatMap(parseVersion) ?? [0]
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0
            let r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func badHex(_ field: String, _ value: String) -> String {
        String(localized: "\(field)의 색 \"\(value)\"을 읽을 수 없습니다. #RRGGBB 또는 투명도를 더한 #RRGGBBAA로 써 주세요.")
    }

    private static func optionalString(_ root: [String: Any], _ key: String, limit: Int, problems: inout [String]) -> String? {
        guard let raw = root[key] else { return nil }
        guard let s = raw as? String else {
            problems.append(String(localized: "\(key)는 문자열이어야 합니다."))
            return nil
        }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > limit { problems.append(String(localized: "\(key)는 \(limit)자 이하로 써 주세요.")) }
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - 카탈로그(테마 저장소의 index.json)

struct ThemeCatalog: Decodable {
    var formatVersion: Int
    var themes: [ThemeCatalogEntry]
}

/// 카탈로그의 테마 한 줄. 미리보기 색만 들고 있고, 실제 파일은 path에서 받는다.
struct ThemeCatalogEntry: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var author: String?
    var version: String
    /// 언어를 밝히지 않은 설명. 저장소는 한국어로 쓴다.
    var summary: String?
    /// 언어별 설명. 이 칸을 모르는 2.x는 건너뛰고 `summary`를 보인다.
    var summaries: ThemeSummaries?
    var appearance: ThemeAppearance
    var translucency: Double?
    var path: String
    var preview: ThemePreviewColors

    /// 창의 언어로 쓴 설명. 없으면 다른 언어의 글을 대신 보이지 않는다.
    func summary(in language: String) -> String? {
        summaries?.text(in: language) ?? (AppTheme.isKorean(language) && AppTheme.hasKorean(summary) ? summary : nil)
    }
}

/// 카드 미리보기에 필요한 색만 모은 것.
struct ThemePreviewColors: Codable, Hashable {
    var accent: ThemeColor
    var canvas: ThemeColor
    var canvasGlow: ThemeColor
    var surface: ThemeColor
    var elevated: ThemeColor
    var separator: ThemeColor?
}

extension AppTheme {
    /// 창에 보일 설명. 내장 테마의 설명은 앱의 문자열이고, 받은 테마의 설명은 파일의 글이다. `summary`에는 언어가 적혀
    /// 있지 않다. 한글이 있는 글은 한국어 창에서만, 다른 글은 만든 사람이 쓴 그대로 보인다.
    func summary(in language: String) -> String? {
        if isBuiltIn { return summary }
        return summaries?.text(in: language) ?? (Self.isKorean(language) || !Self.hasKorean(summary) ? summary : nil)
    }

    fileprivate static func isKorean(_ language: String) -> Bool {
        Locale.Language(identifier: language).languageCode == .korean
    }

    fileprivate static func hasKorean(_ text: String?) -> Bool {
        text?.range(of: "[가-힣]", options: .regularExpression) != nil
    }

    var previewColors: ThemePreviewColors {
        ThemePreviewColors(accent: colors.accent, canvas: colors.canvas, canvasGlow: colors.canvasGlow,
                           surface: colors.surface, elevated: colors.elevated, separator: colors.separator)
    }
}
