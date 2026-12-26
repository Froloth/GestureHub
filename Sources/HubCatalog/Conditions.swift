/// What must be there, and together with what. Only keys that the caller sent count; a default never does,
/// except when a rule asks for a value.
struct Conditions {
    let call: Object
    let place: Parser.Place
    let help: String

    func check() throws {
        for field in call.fields where call.values[field.name] == nil && field.isRequired(on: call.list) {
            let shown = Shown(field, on: call.list), unit = shown.unit.isEmpty ? "" : ", \(shown.unit)"
            let source = field.isLease ? ". Take it from \(call.list.acquire) first" : ""
            throw failure(field.name, "is missing, expected \(shown.expected)\(unit)\(source)")
        }
        for field in call.fields {
            guard let value = call.values[field.name] else { continue }
            for refusal in field.refusals where refusal.lists.contains(call.list) && refusal.value.equals(value) {
                let shown = place.field(field.name, label: label(field.name)).shown
                throw InputError(shown, refusal.reason, nearest: refusal.nearest.text(for: call.list), help: help)
            }
            for rule in field.needs where applies(rule, value) && !isMet(rule) {
                throw failure(field.name, "needs \(show(rule))")
            }
            for rule in field.excludes where applies(rule, value) && isMet(rule) {
                throw failure(field.name, "cannot be used with \(show(rule))")
            }
        }
        try call.groups.forEach(check)
    }

    private func field(_ key: String) -> Parameter? { call.fields.first { $0.name == key } }

    private func label(_ key: String) -> String { field(key)?.label(on: call.list) ?? key }

    private func show(_ rule: Rule) -> String {
        let target = field(rule.key).map { Shown($0, on: call.list).target(rule.value) } ?? rule.key
        return target + (rule.reason.isEmpty ? "" : ": \(rule.reason)")
    }

    private func applies(_ rule: Rule, _ value: Any) -> Bool {
        field(rule.key) != nil && (rule.when?.equals(value) ?? true) && (rule.lists?.contains(call.list) ?? true)
    }

    private func isMet(_ rule: Rule) -> Bool {
        let sent = call.values[rule.key]
        guard let wanted = rule.value else { return sent != nil }
        // The default as the parser reads it: the number 1 is also 1.0.
        return wanted.equals(sent ?? call.defaults[rule.key])
    }

    private func check(_ group: Group) throws {
        switch group {
        case .one(let sets): try one(of: sets)
        case .some(let all):
            let keys = all.filter { field($0) != nil }
            // `false` asks for nothing, so it is like a key that is not there.
            guard keys.isEmpty || keys.contains(where: { isSent($0) && call.values[$0] as? Bool != false }) else {
                throw failure(keys, "give at least one of them")
            }
        case .together(let keys):
            guard let sent = keys.first(where: isSent), let missing = keys.first(where: { !isSent($0) }) else { return }
            throw failure(sent, "needs \(label(missing))")
        }
    }

    private func isSent(_ key: String) -> Bool { call.values[key] != nil }

    private func hasValue(_ key: String) -> Bool { isSent(key) || call.defaults[key] != nil }

    private func one(of all: [[String]]) throws {
        let sets = all.filter { $0.allSatisfy { field($0) != nil } }
        guard !sets.isEmpty else { return }
        let choice = sets.map { $0.map(label).joined(separator: " and ") }.joined(separator: ", or ")
        let touched = sets.filter { $0.contains(where: isSent) }
        guard let first = touched.first else {
            guard !sets.contains(where: { $0.allSatisfy(hasValue) }) else { return }
            throw failure(sets.flatMap(\.self), "give \(choice)")
        }
        guard touched.count == 1 else {
            throw failure(touched.compactMap { $0.first(where: isSent) }, "give only one of: \(choice)")
        }
        if let missing = first.first(where: { !hasValue($0) }), let sent = first.first(where: isSent) {
            throw failure(sent, "needs \(label(missing))")
        }
    }

    private func failure(_ key: String, _ reason: String) -> InputError {
        InputError(place.field(key, label: label(key)).shown, reason, help: help)
    }

    private func failure(_ keys: [String], _ reason: String) -> InputError {
        InputError(keys.map { place.field($0, label: label($0)).shown }.joined(separator: ", "), reason, help: help)
    }
}
