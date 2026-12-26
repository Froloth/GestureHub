/// Levenshtein edit distance for ArgumentParser-compatible "Did you mean" option hints.
enum EditDistance {
    private static let maxSuggestionDistance = 3

    static func levenshtein(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        if left.isEmpty { return right.count }
        if right.isEmpty { return left.count }
        var previous = Array(0...right.count)
        for row in 1...left.count {
            var current = Array(repeating: 0, count: right.count + 1)
            current[0] = row
            for col in 1...right.count {
                let cost = left[row - 1] == right[col - 1] ? 0 : 1
                current[col] = min(
                    previous[col] + 1,
                    current[col - 1] + 1,
                    previous[col - 1] + cost
                )
            }
            previous = current
        }
        return previous[right.count]
    }

    /// Returns the first declared `--option` within edit distance 3, matching ArgumentParser's tie-breaking.
    static func nearestOption(to unknown: String, candidates: [String]) -> String? {
        guard unknown.count > 2, !candidates.isEmpty else { return nil }
        var bestCandidate: String?
        var bestDistance = Self.maxSuggestionDistance + 1
        for candidate in candidates {
            let full = "--\(candidate)"
            let distance = levenshtein(unknown, full)
            if distance < bestDistance {
                bestDistance = distance
                bestCandidate = full
            }
        }
        return bestDistance <= Self.maxSuggestionDistance ? bestCandidate : nil
    }
}
