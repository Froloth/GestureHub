internal import Foundation

/// Parses WebVTT and YouTube timedtext JSON3/XML subtitles into normalized timed cues and chapters.
public enum WebVTTParser {
    public struct Cue: Sendable, Equatable {
        public var start: Double
        public var end: Double
        public var text: String

        public init(start: Double, end: Double, text: String) {
            self.start = start
            self.end = end
            self.text = text
        }
    }

    public static func parseVTT(_ content: String) -> [Cue] {
        var cues: [Cue] = []
        let normalized = content.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let arrowIndex = lines.firstIndex(where: { $0.contains("-->") }),
                  let range = parseTimeRange(lines[arrowIndex])
            else { continue }
            let textLines = lines[(arrowIndex + 1)...]
                .map { stripTags($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !textLines.isEmpty else { continue }
            cues.append(Cue(start: range.start, end: range.end, text: textLines.joined(separator: " ")))
        }
        return cues
    }

    public static func parseYouTubeJSON3(_ content: String) -> [Cue] {
        guard let data = content.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["events"] as? [[String: Any]]
        else { return [] }
        var cues: [Cue] = []
        for event in events {
            guard let startMs = event["tStartMs"] as? Double ?? (event["tStartMs"] as? Int).map(Double.init),
                  let segments = event["segs"] as? [[String: Any]]
            else { continue }
            let durationMs = event["dDurationMs"] as? Double
                ?? (event["dDurationMs"] as? Int).map(Double.init) ?? 2000
            let text = segments.compactMap { $0["utf8"] as? String }
                .joined()
                .replacing("\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            cues.append(Cue(start: startMs / 1000.0, end: (startMs + durationMs) / 1000.0, text: text))
        }
        return cues
    }

    private static func parseTimeRange(_ line: String) -> (start: Double, end: Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2 else { return nil }
        let rawStart = parts[0].trimmingCharacters(in: .whitespaces)
        let endTrimmed = parts[1].trimmingCharacters(in: .whitespaces)
        let rawEnd = endTrimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        guard let start = parseTimestamp(rawStart), let end = parseTimestamp(rawEnd) else { return nil }
        return (start, end)
    }

    private static func parseTimestamp(_ text: String) -> Double? {
        let segments = text.replacing(",", with: ".").split(separator: ":")
        if segments.count == 3,
           let hours = Double(segments[0]), let mins = Double(segments[1]), let secs = Double(segments[2]) {
            return hours * 3600 + mins * 60 + secs
        }
        if segments.count == 2, let mins = Double(segments[0]), let secs = Double(segments[1]) {
            return mins * 60 + secs
        }
        return nil
    }

    private static func stripTags(_ text: String) -> String {
        var result = ""
        var inTag = false
        for char in text {
            if char == "<" {
                inTag = true
            } else if char == ">" {
                inTag = false
            } else if !inTag {
                result.append(char)
            }
        }
        return result
    }
}
