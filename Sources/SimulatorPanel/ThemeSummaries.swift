import Foundation

/// 언어별 설명(`{"en": "…", "pt-BR": "…"}`). 읽을 수 없는 값과 빈 글은 버린다. 이 칸 때문에 테마나 목록 전체가 막히면 안 된다.
struct ThemeSummaries: Codable, Hashable, Sendable {
    private(set) var texts: [String: String] = [:]

    init(_ value: Any?) {
        for case let (language, text as String) in value as? [String: Any] ?? [:] { add(text, language) }
    }

    init(from decoder: Decoder) {
        guard let values = try? decoder.container(keyedBy: Language.self) else { return }
        for key in values.allKeys {
            if let text = try? values.decode(String.self, forKey: key) { add(text, key.stringValue) }
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(texts)
    }

    private mutating func add(_ text: String, _ language: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { texts[language] = text }
    }

    /// 창의 언어로 쓴 글. 같은 언어의 다른 지역 글도 맞지만, 중국어 간체와 번체는 서로 대신하지 않는다.
    func text(in language: String) -> String? {
        if let exact = texts[language] { return exact }
        let wanted = Locale.Language(identifier: language)
        let near = texts.keys.map { (key: $0, language: Locale.Language(identifier: $0)) }
            .filter { $0.language.languageCode == wanted.languageCode && $0.language.script == wanted.script }
            .sorted { $0.key < $1.key }
        let best = near.first { $0.language.region == wanted.region } ?? near.first { !$0.key.contains("-") } ?? near.first
        return best.flatMap { texts[$0.key] }
    }

    private struct Language: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
