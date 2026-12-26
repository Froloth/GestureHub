import Foundation
import Testing

/// Korean is the source language of the string catalog. A Korean text that does not pass the catalog
/// stays Korean in every language: an error of the engine did so in the English window.
@Suite struct KoreanTextTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The code of each file below the folder, a line at a time, without the comment lines.
    private static func lines(_ folder: String, _ type: String) throws -> [(place: String, text: String)] {
        let folder = root.appendingPathComponent(folder)
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }.filter { $0.pathExtension == type && !$0.lastPathComponent.hasSuffix("SelfTest.swift") }.flatMap { file in
            try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated().compactMap { number, line in
                let code = line.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : line.replacing(#/\s\/\/.*$/#, with: "")
                return code.contains(#/[가-힣]/#) ? ("\(file.lastPathComponent):\(number + 1)", code) : nil
            }
        }
    }

    /// `NSError` texts of the bridge and replies of the helper in the simulator: no catalog reaches them.
    @Test(arguments: ["Sources/SimBridge", "Sources/SimulatorEngine/Resources/SimHelper"])
    func theBridgeSaysNothingInKorean(folder: String) throws {
        let found = try Self.lines(folder, "m").filter { $0.text.contains(#/"[^"]*[가-힣]/#) }
        #expect(found.map { "\($0.place) \($0.text)" } == [])
    }

    @Test(arguments: ["GestureCore", "SimulatorEngine", "SimulatorTurbo", "SimulatorCoordination", "PhysicalDeviceKit", "WebInspectorKit",
                      "SimulatorStageUI", "SimulatorPanel", "GestureHub"])
    func anErrorPassesTheCatalog(module: String) throws {
        let found = try Self.lines("Sources/" + module, "swift").filter { $0.text.contains(#/Error\("[^"]*[가-힣]/#) }
        #expect(found.map { "\($0.place) \($0.text)" } == [])
    }

    /// This window is AppKit, where a plain literal is no key of the catalog.
    @Test func theViewInspectorSpeaksEnglish() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Resources/Localizable.xcstrings"))
        let catalog = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: [String: Any]])
        let english = Set(strings.filter { ($0.value["localizations"] as? [String: Any])?["en"] != nil }
            .map { $0.key.replacing(#/%(?:\d+\$)?(?:lld|@)/#, with: "%") })
        let code = try Self.lines("Sources/ViewInspector", "swift")
        #expect(code.count > 80)
        for (place, text) in code {
            let texts = text.matches(of: #/(localized: )?"((?:\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)|\\[^(]|[^"\\])*)"/#)
            for match in texts where match.2.contains(#/[가-힣]/#) {
                #expect(match.1 != nil, "\(place) shows Korean in every language: \(match.2)")
                let key = match.2.replacing(#/\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)/#, with: "%")
                #expect(english.contains(String(key)), "\(place) has no English text: \(key)")
            }
        }
    }
}
