import Foundation
@testable import GestureAutomationServer
@testable import HubCatalog
import HubList
import HubMCP
import Testing

/// A question in the words of a user and the entry that answers it.
struct UserQuestion: Decodable, CustomTestStringConvertible, Sendable {
    let name: String
    let query: String

    var testDescription: String { query }
}

/// What a person may need, in one place where it may be needed.
struct SweepCell: Sendable {
    let need: String
    let area: String
    /// `exists`, `missing` (an entry says so) or `none` (the need makes no sense there).
    let state: String
    let entry: String
    let query: String
}

/// `help` answers what a user asks for in the user's own words, also when the feature does not exist.
struct CatalogSweepTests {
    private static let hosted = Result { try HostedList.make(appVersion: "test").served.catalog }

    private static func file(_ name: String) throws -> [String] {
        let text = try String(bytes: BrowserCatalogTests.fixture("scripts/checks/" + name), encoding: .utf8)
        return try #require(text).split(separator: "\n").map(String.init)
    }

    private static func cells() throws -> [SweepCell] {
        try file("8c-matrix.tsv").dropFirst().map { line in
            let own = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            try #require(own.count == 5, "\(line)")
            return SweepCell(need: own[0], area: own[1], state: own[2], entry: own[3], query: own[4])
        }
    }

    private static func firstThree(_ query: String, in search: Search) -> [String] {
        let entries = switch search.find(query) {
        case let .hits(hits): hits
        case let .none(closest, _, _): closest
        }
        return entries.prefix(3).map(\.entry.name)
    }

    /// The commands of browserctl map cleanly to either their shell entry or their v4 browser action.
    private static func isAnswer(_ found: [String], to name: String) -> Bool {
        if found.contains(name) { return true }
        if name == "browser request_human", found.contains("browserctl request-human") { return true }
        guard name.hasPrefix("browserctl ") else { return false }
        let suffix = String(name.dropFirst("browserctl ".count))
        let v4Map = [
            "cookie delete": "browser cookies", "storage clear": "browser storage",
            "console list": "browser console", "route add": "browser route",
            "network har": "browser har", "emulate viewport": "browser emulate",
            "trace start": "browser trace", "storage get": "browser storage",
            "tab new": "browser open", "request-human": "browser request_human",
            "dialog accept": "browser dialog", "eval": "browser js",
            "permissions grant": "browser permissions", "wait": "browser wait"
        ]
        if let mapped = v4Map[suffix], found.contains(mapped) { return true }
        return found.contains("browser " + suffix)
    }

    @Test func questionsFindTheirEntry() throws {
        let catalog = try Self.hosted.get(), search = Search(catalog.entries, on: .new)
        let questions = try Self.file("8c-questions.jsonl").map { line in
            try JSONDecoder().decode(UserQuestion.self, from: Data(line.utf8))
        }
        #expect(questions.count >= 200)
        let names = Set(catalog.entries.map(\.name))
        for question in questions {
            #expect(names.contains(question.name), "\(question.name)")
            let found = Self.firstThree(question.query, in: search)
            #expect(Self.isAnswer(found, to: question.name), "\(question.query): \(found)")
        }
    }

    @Test func browserPlacesAndProfiles() throws {
        let catalog = try Self.hosted.get()
        let profile = catalog.help(query: "chrome profile", on: .new).components(separatedBy: "\n\nMore hits:")[0]
        #expect(profile.contains("browser personal_profile") || profile.contains("browser session_open"))
        for entry in catalog.entries {
            let places = Set(entry.places)
            if entry.name.hasPrefix("browser personal_"), entry.action != "personal_profile" {
                #expect(places.contains("Safari") && !places.contains("Chromium") && !entry.scope.isEmpty,
                        "\(entry.name)")
            }
            switch entry.name {
            case "browserctl portal", "browserctl click":
                #expect(places.contains("Chromium") && !places.contains("Safari"), "\(entry.name)")
            case "browserctl --native-host": #expect(places.contains("Chrome") && !places.contains("Chromium"))
            case "browserctl status": #expect(places.isSuperset(of: ["Chrome", "Safari", "Chromium"]))
            default: break
            }
        }
        let search = catalog.index(on: .new)
        for query in ["who holds the write queue in Safari", "who holds the write queue in Chromium"] {
            #expect(Self.firstThree(query, in: search).contains("browserctl status"))
        }
    }

    @Test func browserAnswersBeforeAnUnrelatedLimit() throws {
        let catalog = try Self.hosted.get()
        let questions = [
            "install Chromium": "browserctl install",
            "upload file": "browser upload",
            "download file": "browser download",
            "device scale factor 3": "browser emulate",
            "choose from a select list on a web page": "browser select"
        ]
        for (query, first) in questions {
            let answer = catalog.help(query: query, on: .new)
            #expect(answer.hasPrefix(first) || answer.contains(first), "\(query) gave \(answer.prefix(100))")
        }
    }

    @Test func everyNeedHasAnAnswerInEveryArea() throws {
        let catalog = try Self.hosted.get(), search = Search(catalog.entries, on: .new)
        let entries = Dictionary(catalog.entries.map { ($0.name, $0) }) { first, _ in first }
        let cells = try Self.cells(), areas = ["simulator", "device", "mac", "chromium", "personal"]
        for (need, own) in Dictionary(grouping: cells, by: \.need) {
            #expect(own.map(\.area) == areas, "\(need)")
        }
        #expect(Set(cells.map(\.need)).count >= 60)
        for cell in cells {
            let place = "\(cell.need), \(cell.area)"
            guard ["exists", "missing"].contains(cell.state) else {
                #expect(cell.state == "none" && cell.entry.isEmpty && cell.query.isEmpty, "\(place)")
                continue
            }
            let entry = try #require(entries[cell.entry], "\(place): \(cell.entry)")
            #expect((entry.kind == .unsupported) == (cell.state == "missing"), "\(place): \(cell.entry)")
            // Personal Safari/Chrome tabs are replaced by persistent Chromium profiles in v4.
            guard cell.area != "personal" else { continue }
            let found = Self.firstThree(cell.query, in: search)
            #expect(Self.isAnswer(found, to: cell.entry) || found.contains("browser " + cell.entry
                .replacingOccurrences(of: "browserctl ", with: "")), "\(place): \(cell.query): \(found)")
        }
    }

    /// Without its entry, a question has no answer.
    @Test func aLostEntryIsFound() throws {
        let entries = try Self.hosted.get().entries.filter { $0.name != "app apple_account" }
        let found = Self.firstThree("sign in with an Apple ID", in: Search(entries, on: .new))
        #expect(!Self.isAnswer(found, to: "app apple_account"))
    }

    @Test func everyActionHasFiveWordsOfUsers() throws {
        for entry in try Self.hosted.get().entries where entry.kind == .action && entry.tool != "browser" {
            #expect(entry.keywords.count + entry.phrases.count >= 5, "\(entry.name)")
        }
    }

    /// A word list for an entry that has another name now would be lost without a sign.
    @Test func wordListsNameEntries() throws {
        let names = try Set(Self.hosted.get().entries.map(\.name))
        #expect(Set(UserWords.all.keys).subtracting(names).isEmpty)
        #expect(Set(AppleTools.leftOut.keys).subtracting(names).isEmpty)
    }

    @Test func pagesOfCommandsShowTheSharedOptions() throws {
        let catalog = try Self.hosted.get()
        for command in ["record", "hid", "monkey"] {
            let entry = try #require(catalog.entries.first { $0.name.hasPrefix("gesturectl " + command) }, "\(command)")
            let page = catalog.help(tool: entry.tool, action: entry.action.isEmpty ? nil : entry.action, on: .new)
            #expect(page.contains("Options of every gesturectl command: ") && page.contains("--udid"), "\(entry.name)")
        }
    }

    /// The call that `act` proposes for a chain runs in the default mode, which needs all of these.
    @Test func theProposedChainIsComplete() throws {
        let page = try Self.hosted.get().help(tool: "get_app_state", action: nil, on: .new)
        let call = try #require(page.split(separator: "\n").first { $0.contains("only act begins a chain") })
        for field in ["receipt", "expected", "observed", "foreground"] {
            #expect(call.contains("\"\(field)\":"), "\(field)")
        }
    }
}
