import Foundation
@testable import SimulatorPanel
import Testing

struct ThemeSummaryTests {
    private func entry(_ more: String) throws -> ThemeCatalogEntry {
        let color = ##""#101010""##
        let preview = ["accent", "canvas", "canvasGlow", "surface", "elevated"].map { "\"\($0)\": \(color)" }
        let text = """
            {"id": "nord", "name": "Nord", "version": "1.0.0", "appearance": "dark", "path": "themes/nord.json",
             "preview": {\(preview.joined(separator: ", "))}\(more)}
            """
        return try JSONDecoder().decode(ThemeCatalogEntry.self, from: Data(text.utf8))
    }

    /// The catalog on the web has Korean texts without a language. Another window shows none of them.
    @Test func aDescriptionInAnotherLanguageIsNotShown() throws {
        let published = try entry(#", "summary": "북극의 차가운 청회색""#)
        #expect(published.summary(in: "ko") == "북극의 차가운 청회색")
        for language in ["en", "ja", "zh-Hans"] { #expect(published.summary(in: language) == nil) }
        #expect(try entry(#", "summary": "Cold arctic blue""#).summary(in: "ko") == nil)
        #expect(try entry("").summary(in: "ko") == nil)
    }

    @Test func theCatalogCanCarryLanguages() throws {
        let next = try entry(#", "summary": "북극의 차가운 청회색", "summaries": {"en": "Cold arctic blue"}"#)
        #expect(next.summary(in: "en") == "Cold arctic blue")
        #expect(next.summary(in: "ko") == "북극의 차가운 청회색")
        #expect(next.summary(in: "de") == nil)
    }

    /// The texts of the app's own themes come from its string tables.
    @Test func anInstalledThemeFollowsTheSameRule() {
        let own = AppTheme.system
        #expect(own.summary != nil && own.summary(in: "en") == own.summary)
        var installed = own
        installed.id = "nord"
        installed.summary = "북극의 차가운 청회색"
        #expect(installed.summary(in: "ko-KR") != nil && installed.summary(in: "en") == nil)
        // The author of a file wrote it for the person who has it.
        installed.summary = "Cold arctic blue"
        #expect(installed.summary(in: "en") == "Cold arctic blue")
    }

    /// One bad description must not hide the themes of everybody.
    @Test func aBadDescriptionIsSkipped() throws {
        for bad in ["null", "[]", "7", #"{"en": null}"#, #"{"en": 3}"#, #"{"en": " "}"#] {
            let published = try entry(#", "summary": "북극의 청회색", "summaries": "# + bad)
            #expect(published.summary(in: "en") == nil && published.summary(in: "ko") == "북극의 청회색", "\(bad)")
        }
        let partly = try entry(#", "summaries": {"en": "Cold arctic blue", "de": null, "ko": ""}"#)
        #expect(partly.summary(in: "en") == "Cold arctic blue" && partly.summary(in: "de") == nil)
        #expect(partly.summary(in: "ko") == nil)
    }

    @Test func aRegionFindsItsLanguage() throws {
        let texts = #"{"ko": "한국어", "pt-BR": "Brasil", "zh-Hans": "简体", "zh-Hant": "繁體", "en": "English"}"#
        let published = try entry(#", "summaries": "# + texts)
        let found = ["ko-KR": "한국어", "pt": "Brasil", "pt-PT": "Brasil", "pt-BR": "Brasil", "en-GB": "English",
                     "zh-Hans-CN": "简体", "zh-Hant-TW": "繁體", "zh-TW": "繁體", "zh-Hans": "简体"]
        for (language, text) in found { #expect(published.summary(in: language) == text, "\(language)") }
        #expect(published.summary(in: "ja") == nil)
        #expect(try entry(#", "summaries": {"zh-Hant": "繁體"}"#).summary(in: "zh-Hans") == nil)
    }

    /// A file keeps its descriptions when it is read, exported and read again.
    @Test func aFileCanCarryLanguages() throws {
        var theme = AppTheme.system
        theme.id = "nord"
        theme.summary = "북극의 차가운 청회색"
        var file = try #require(JSONSerialization.jsonObject(with: ThemeFile.encode(theme)) as? [String: Any])
        file["summaries"] = ["en": "Cold arctic blue", "de": 3]
        let read = try ThemeFile.decode(JSONSerialization.data(withJSONObject: file))
        let again = try ThemeFile.decode(ThemeFile.encode(read))
        #expect(again.summary(in: "en-GB") == "Cold arctic blue" && again.summary(in: "de") == nil)
        file["summaries"] = "Cold arctic blue"
        #expect(try ThemeFile.decode(JSONSerialization.data(withJSONObject: file)).summary(in: "en") == nil)
    }
}
