/// A page may show several dialogs before the action returns. Drain only auto-answers on agent control.
struct WebKitDialogLog {
    private var notices: [String] = []
    private var omitted = 0

    mutating func record(_ kind: String, _ text: String, _ answer: String) {
        if notices.count == 16 {
            notices.removeFirst()
            omitted += 1
        }
        let shown = text.count > 1_024 ? String(text.prefix(1_024)) + "…" : text
        notices.append("WebKit \(kind): \(shown) (answered \(answer))")
    }

    mutating func drain() -> [String] {
        defer { self = Self() }
        return omitted == 0 ? notices : ["\(omitted) earlier dialogs omitted."] + notices
    }
}
