public import Foundation

/// Wrong input. It is found before anything happens.
public struct InputError: LocalizedError, Equatable {
    /// The key, the action or the word that is wrong.
    public let key: String
    public let reason: String
    public let nearest: String?
    /// The valid keys or values.
    public let valid: [String]
    /// The call that explains it.
    public let help: String

    public init(_ key: String, _ reason: String, nearest: String? = nil, valid: [String] = [], help: String) {
        self.key = key
        self.reason = reason
        self.nearest = nearest
        self.valid = valid
        self.help = help
    }

    public var message: String {
        let parts = [
            "\(key): \(reason)",
            nearest.map { "Nearest: \($0)" },
            valid.isEmpty ? nil : "Valid: \(valid.joined(separator: ", "))",
            help
        ]
        return parts.compactMap(\.self).joined(separator: ". ")
    }

    public var errorDescription: String? { message }
}

enum Spell {
    /// The candidate with the fewest changed characters.
    static func nearest(_ word: String, in candidates: [String]) -> String? {
        let small = word.lowercased()
        return candidates.min { distance(small, $0.lowercased()) < distance(small, $1.lowercased()) }
    }

    /// The same for commands of several words. `given` gives the words of the caller that a command stands beside.
    static func nearest(in paths: [[String]], given: ([String]) -> String) -> String? {
        let all = paths.map { path in
            let name = path.joined(separator: " ")
            return (name, distance(given(path).lowercased(), name.lowercased()))
        }
        return all.min { $0.1 < $1.1 }?.0
    }

    private static func distance(_ left: String, _ right: String) -> Int {
        var row = Array(0...right.count)
        for (index, character) in left.enumerated() {
            var next = [index + 1]
            for (offset, other) in right.enumerated() {
                next.append(min(next[offset] + 1, row[offset + 1] + 1, row[offset] + (character == other ? 0 : 1)))
            }
            row = next
        }
        return row[right.count]
    }
}
