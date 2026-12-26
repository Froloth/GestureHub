/// Names that a live state shows. An app or a session can have a name of any length, and a page of `help` has a limit.
package enum Names {
    private static let shown = 10
    private static let bytesOfOne = 80
    private static let bytesOfAll = 400

    /// The first names, and how many more there are. At least one is shown.
    package static func some(_ names: [String]) -> String {
        var text = "", count = 0
        for name in names.prefix(shown) {
            let next = (count == 0 ? "" : ", ") + clipped(name, to: bytesOfOne)
            guard text.utf8.count + next.utf8.count <= bytesOfAll else { break }
            text += next
            count += 1
        }
        return names.count > count ? text + " and \(names.count - count) more" : text
    }

    /// The text, or its beginning and … within this number of bytes.
    static func clipped(_ text: String, to bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        let mark = "…"
        var room = bytes - mark.utf8.count
        guard room >= 0 else { return "" }
        let start = text.prefix { character in
            room -= character.utf8.count
            return room >= 0
        }
        return start + mark
    }
}
