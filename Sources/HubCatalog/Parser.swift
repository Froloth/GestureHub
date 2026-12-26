import Foundation

/// Turns the arguments of a call into checked values.
struct Parser {
    let entry: Entry
    let name: OldName
    let list: ToolList
    let others: [Entry]
    let files: Files
    let reads: Reads
    /// The call or the command that explains the entry to this caller.
    let help: String

    init(entry: Entry, name: OldName, list: ToolList, others: [Entry], files: Files = .disk,
         help: String) {
        self.entry = entry
        self.name = name
        self.list = list
        self.others = others
        self.files = files
        self.help = help
        reads = Reads(source: Reads.source(entry, list))
    }

    func parse(_ given: [String: Any]) throws -> Arguments {
        do {
            return try fields(given)
        } catch let failure as InputError {
            guard entry.hasVariantIndex(on: list), let key = entry.shape.selector?.label(on: list),
                  let selected = given[key] as? String else { throw failure }
            let names = entry.shape.variants(on: list).map(\.value.name)
            guard let value = names.contains(selected) ? selected : failure.nearest,
                  names.contains(value) else { throw failure }
            throw InputError(failure.key, failure.reason, nearest: failure.nearest, valid: failure.valid,
                             help: entry.variantHelp(value))
        }
    }

    private func fields(_ given: [String: Any]) throws -> Arguments {
        let ready = try entry.preparation?.run(given, list) ?? (input: given, notes: [])
        var input = ready.input
        if let action = input["action"], !name.action.isEmpty {
            guard action as? String == name.action else {
                throw InputError("action", "got \(action)", nearest: name.action, help: help)
            }
            input["action"] = nil
        }
        for (key, value) in name.preset {
            guard input[key] == nil else {
                throw InputError(key, "\(name.name) already stands for \(value.text)", help: help)
            }
            input[key] = value.json
        }
        var arguments = try checked(input, at: Place())
        arguments.notes = ready.notes
        return arguments
    }

    /// The types first, then the rule of the entry that a type cannot say.
    func checked(_ input: [String: Any], at place: Place) throws -> Arguments {
        let arguments = try object(input, entry.shape, at: place)
        guard let rule = entry.validation else { return arguments }
        do {
            try rule.check(arguments.apart, arguments.json)
        } catch let error as InputError {
            throw error
        } catch {
            throw InputError(place.shown.isEmpty ? name.name : place.shown, error.localizedDescription, help: help)
        }
        return arguments
    }

    /// Where a value stands: as an error shows it, and as the reads are counted.
    struct Place {
        var shown = ""
        var tracked = ""

        var isTop: Bool { shown.isEmpty && tracked.isEmpty }

        func field(_ path: String, label: String) -> Self {
            Self(shown: shown.isEmpty ? label : "\(shown).\(label)", tracked: tracked + path)
        }

        func element(_ index: Int) -> Self { Self(shown: "\(shown)[\(index)]", tracked: tracked) }

        var inside: Self { Self(shown: shown, tracked: tracked.isEmpty ? "" : tracked + ".") }
    }

    func object(_ raw: [String: Any], _ shape: Shape, at place: Place) throws -> Arguments {
        // Clients add keys such as `_meta` to a call. Inside a value every key counts.
        var input = place.isTop ? raw.filter { !$0.key.hasPrefix("_") } : raw
        var call = Object(shape: shape, isTop: place.isTop, name: name, list: list)
        var documents: [String: Payload] = [:], holders: [(Parameter, Place)] = []
        try selectVariant(&call, input, at: place)
        input = input.filter { key, value in !(call.field(for: key).map { isAbsent(value, $0.type) } ?? false) }

        for (key, given) in input.sorted(by: { $0.key < $1.key }) {
            guard let (field, spelling) = call.match(key) else { throw unknown(key, call, at: place) }
            if let other = spelling.old?.companion, input[other] == nil {
                throw InputError(key, "requires \(other)", help: help)
            }
            guard call.values[field.name] == nil else {
                let shown = place.field(key, label: key).shown
                throw InputError(shown, "\(field.label(on: list)) is given twice", help: help)
            }
            // Options of a command that fill an object stand for themselves.
            let shown = field.command == [.inside] ? "" : field.label(on: list)
            let own = place.field(call.path(of: field), label: list.isCommand ? shown : key)
            call.values[field.name] = try value(given, field, spelling, at: own)
            if field.document != nil { holders.append((field, own)) }
        }
        // Also for a parameter that this caller cannot give: the handler reads it on every list.
        for field in call.declared where call.values[field.name] == nil {
            guard let fallback = field.default(on: list) else { continue }
            let own = place.field(call.path(of: field), label: field.label(on: list))
            let reader = Reader(parser: self, field: field, lenient: false)
            call.defaults[field.name] = try reader.read(fallback.json, field.type, at: own)
        }
        try Conditions(call: call, place: place, help: help).check()
        // Last: a pipe gives its content only once, so a call that is wrong elsewhere must not read it.
        for (field, own) in holders {
            documents[field.name] = try document(call.values[field.name], of: field, at: own)
        }
        let paths = call.declared.map { ($0.name, place.tracked + call.path(of: $0)) }
        return Arguments(on: list, values: call.values.merging(call.defaults) { sent, _ in sent }, documents: documents,
                         sent: Set(call.values.keys), paths: Dictionary(paths) { first, _ in first },
                         shown: place.shown, help: help, reads: reads)
    }

    private func selectVariant(_ call: inout Object, _ input: [String: Any], at place: Place) throws {
        guard let selector = call.shape.selecting(on: list) else { return }
        let key = selector.spellings(on: list).map(\.name).first { key in
            input[key].map { !isAbsent($0, selector.type) } ?? false
        }
        let raw = key.flatMap { input[$0] } ?? selector.default(on: list)?.json
        let own = place.field(selector.name, label: key ?? selector.label(on: list))
        guard let raw else {
            let valid = call.shape.variants(on: list).map(\.value.name)
            throw InputError(own.shown, "is missing", valid: valid, help: help)
        }
        let value = try Reader(parser: self, field: selector, lenient: list.takesText).read(raw, selector.type, at: own)
        call.variant = call.shape.variants(on: list).first { $0.value.name == value as? String }
    }

    private func isAbsent(_ value: Any, _ type: ValueType) -> Bool {
        guard list.isLenient else { return false }
        let members = type.members
        if value is NSNull { return !members.contains { $0.jsonName == "null" } }
        guard (value as? String)?.isEmpty == true else { return false }
        // An empty word for true or false is a mistake. As absent it could become the opposite of what it was.
        return !members.contains { $0.mayBeEmpty || $0.jsonName == "boolean" }
    }

    private func value(_ raw: Any, _ field: Parameter, _ spelling: Spelling, at place: Place) throws -> Any {
        guard let old = spelling.old else {
            return try Reader(parser: self, field: field, lenient: list.takesText).read(raw, field.type, at: place)
        }
        let reader = Reader(parser: self, field: field.with { $0.unit = old.unit(of: field) }, lenient: list.takesText)
        let own = try reader.read(raw, old.type(of: field), at: place)
        guard old.type != nil || old.conversion != .same else { return own }
        let new = Reader(parser: self, field: field, lenient: false)
        return try new.read(old.conversion.apply(own), field.type, at: place)
    }

    // MARK: Unknown keys

    private func unknown(_ key: String, _ call: Object, at place: Place) -> InputError {
        let shown = place.field(key, label: key).shown
        let valid = call.keys
        if let right = call.corrected(key) {
            return InputError(shown, "unknown key", nearest: right, valid: valid, help: help)
        }
        if let renamed = call.renamed(key) {
            return InputError(shown, "this list calls it \(renamed)", nearest: renamed, valid: valid, help: help)
        }
        if let variant = call.variant {
            let variants = call.shape.variants(on: list)
            let owners = variants.filter { $0.fields.contains { $0.isSpelled(key, on: list) } }.map(\.value.name)
            if let selector = call.shape.selector?.label(on: list), !owners.isEmpty {
                let reason = "not used by \(selector) \(variant.value.name), only by \(owners.joined(separator: ", "))"
                return InputError(shown, reason, valid: valid, help: help)
            }
        }
        let users = place.isTop ? usersOf(key) : []
        if !users.isEmpty {
            let reason = "not used by \(name.name), only by \(users.joined(separator: ", "))"
            return InputError(shown, reason, valid: valid, help: help)
        }
        return InputError(shown, "unknown key", nearest: Spell.nearest(key, in: valid), valid: valid, help: help)
    }

    /// The other actions of the same tool that take this key.
    private func usersOf(_ key: String) -> [String] {
        others.filter { $0.name != entry.name && $0.runs }.flatMap { other -> [String] in
            let takes = other.shape.everything.contains { $0.isSpelled(key, on: list) }
            return takes ? other.names(on: list).filter { $0.tool == name.tool }.map(\.name) : []
        }
    }
}
