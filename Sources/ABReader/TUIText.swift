/// Cleaning of text that comes from a page or from the daemon before it reaches a terminal cell or JSON payload.
public enum TUIText {
    /// Replaces control characters with spaces, so page content cannot drive the terminal or break a line.
    public static func sanitized(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            result.append(scalar.properties.generalCategory == .control ? " " : scalar)
        }
        return String(result)
    }

    /// `text` cut to `limit` characters, the last one an ellipsis.
    public static func clipped(_ text: String, to limit: Int) -> String {
        guard limit > 0, text.count > limit else { return text }
        return String(text.prefix(max(1, limit - 1))) + "…"
    }

    /// `HH:MM:SS` of a time in milliseconds since 1970, `offset` seconds east of UTC.
    public static func clock(_ timestampMs: Int64, utcOffsetSeconds offset: Int) -> String {
        let day: Int64 = 86_400
        let seconds = Int(((timestampMs / 1000 + Int64(offset)) % day + day) % day)
        let parts = [seconds / 3600, seconds / 60 % 60, seconds % 60]
        return parts.map { $0 < 10 ? "0\($0)" : "\($0)" }.joined(separator: ":")
    }
}
