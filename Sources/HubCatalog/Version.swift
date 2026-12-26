public import Foundation

extension Catalog {
    /// The number of the format, and the digest of everything that the full catalog of this version declares and
    /// serves. A client and the app compare it when they connect, so two builds with different facts do not answer for
    /// each other. A test compares each part with the content, and says the new value when they differ.
    public static let version = "1-\(serverDigest)-\(macDigest)-\(joinedDigest)"

    /// The lists of `gesturectl`.
    static let serverDigest = "c247db10"
    /// The list and the instructions of `mac-cu`, and the entries of the Mac tools.
    static let macDigest = "662f078b"

    /// The list assembled by the app, including the served browser actions and searchable command pages.
    static let joinedDigest = "66c8c4bb"

    /// FNV-1a of the declarations and of all texts and tool lists that come from them. `more` is what a server adds.
    /// It is the same on every run and every Mac.
    public func digest(with more: [Data] = []) throws -> String {
        var facts = [Dump.text(of: entries), Dump.text(of: common), Dump.text(of: settings), Dump.text(of: summaries)]
        for list in ToolList.all + [.web] {
            facts += served(on: list).map { Page($0.0, in: self, on: list, as: $0.1).text }
            facts.append(commandHelp(for: list))
        }
        facts.append(reference)
        let lists = try ToolList.all.map { list in
            try JSONSerialization.data(withJSONObject: tools(on: list), options: .sortedKeys)
        }
        let data = [Data(facts.joined(separator: "\n").utf8)] + more + lists
        let hash = data.joined().reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        let digits = String(hash, radix: 16)
        return String(repeating: "0", count: 8 - digits.count) + digits
    }
}

/// Every stored value of a declaration as text, without a list of its properties: a new one counts by itself.
/// A function has no content that can be read. That is why a validation has a revision.
enum Dump {
    static func text(of value: Any) -> String {
        let mirror = Mirror(reflecting: value)
        let children = mirror.children.map { child in (child.label.map { "\($0)=" } ?? "") + text(of: child.value) }
        switch mirror.displayStyle {
        case .set, .dictionary: return "{\(children.sorted().joined(separator: ","))}"
        case nil: return isPlain(value) ? String(reflecting: value) : "function"
        default:
            let isEmptyCase = mirror.displayStyle == .enum && children.isEmpty
            return isEmptyCase ? "\(value)" : "\(mirror.subjectType)(\(children.joined(separator: ",")))"
        }
    }

    private static func isPlain(_ value: Any) -> Bool {
        value is String || value is Character || value is any Numeric || value is Bool
    }
}
