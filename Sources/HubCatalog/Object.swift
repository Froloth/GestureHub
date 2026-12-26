/// One object while it is read.
struct Object {
    let shape: Shape
    let isTop: Bool
    let name: OldName
    let list: ToolList
    var variant: Variant?
    /// What the caller sent.
    var values: [String: Any] = [:]
    var defaults: [String: Any] = [:]

    var declared: [Parameter] {
        [shape.selecting(on: list)].compactMap(\.self) + shape.fields + (variant?.fields ?? [])
    }

    var fields: [Parameter] {
        declared.filter { field in
            // The words of a command stand for a preset, and one word can hold a whole object: both have no form.
            guard isTop else { return field.lists?.contains(list) ?? true }
            if name.preset[field.name] != nil { return true }
            return field.isTaken(on: list) && name.takes?.contains(field.name) ?? true
        }
    }

    /// Two variants can have a field of the same name. Their reads are counted apart.
    func path(of field: Parameter) -> String {
        guard let variant, variant.fields.contains(where: { $0.name == field.name }) else { return field.name }
        return Shape.path(field, in: variant)
    }

    var groups: [Group] { shape.groups + (variant?.groups ?? []) }

    /// The keys that a caller may send.
    var keys: [String] {
        let own = fields.filter { !isTop || name.preset[$0.name] == nil }.flatMap { $0.spellings(on: list).map(\.name) }
        return (isTop && !name.action.isEmpty ? ["action"] : []) + own
    }

    func match(_ key: String) -> (Parameter, Spelling)? {
        for field in fields {
            if isTop, name.preset[key] != nil, field.name == key { return (field, Spelling(name: key, old: nil)) }
            if let spelling = field.spellings(on: list).first(where: { $0.name == key }) { return (field, spelling) }
        }
        return nil
    }

    func field(for key: String) -> Parameter? { match(key)?.0 }

    /// The right name for one that the entry knows as a mistake.
    func corrected(_ key: String) -> String? {
        fields.first { $0.corrections.contains(key) }?.label(on: list)
    }

    /// The spelling of this list for a key that only another list has.
    func renamed(_ key: String) -> String? {
        fields.first { field in field.name == key || field.old.contains { $0.name == key } }?.label(on: list)
    }
}
