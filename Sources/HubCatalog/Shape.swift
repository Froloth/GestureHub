/// The fields of an object: common ones, conditions on several of them, and more fields by the value of one key.
public struct Shape: Sendable, ExpressibleByArrayLiteral {
    public var fields: [Parameter]
    public var groups: [Group]
    /// The key whose value selects a variant. Its value set comes from the variants.
    public var selector: Parameter?
    public var variants: [Variant]

    public init(_ fields: [Parameter] = [], groups: [Group] = [], by selector: Parameter? = nil,
                _ variants: [Variant] = []) {
        self.fields = fields
        self.groups = groups
        self.selector = selector
        self.variants = variants
    }

    public init(arrayLiteral elements: Parameter...) { self.init(elements) }

    func variants(on list: ToolList) -> [Variant] { variants.filter { $0.lists?.contains(list) ?? true } }

    /// The selecting key with the value set of this list.
    func selecting(on list: ToolList) -> Parameter? {
        selector?.with { $0.type = .choice(variants(on: list).map(\.value)) }
    }

    /// Every field of every variant.
    var everything: [Parameter] {
        let key = selector?.with { $0.type = .choice(variants.map(\.value)) }
        return [key].compactMap(\.self) + fields + variants.flatMap(\.fields)
    }

    /// Every field, and the fields of the objects inside.
    var nested: [Parameter] {
        everything.flatMap { [$0] + $0.type.shapes.flatMap(\.nested) }
    }

    /// What one old name takes: its operation without the key, and only its own parameters.
    func limited(to name: OldName) -> Self {
        var shape = self
        if let selector, let value = name.preset[selector.name],
           let variant = variants.first(where: { $0.value.name == value.text }) {
            shape = Self(fields + variant.fields, groups: groups + variant.groups)
        }
        shape.fields.removeAll { name.preset[$0.name] != nil || !(name.takes?.contains($0.name) ?? true) }
        return shape
    }

    /// The paths of all values that a caller of this list can send: `actions.click.element` for a field that one
    /// variant has, `actions.type` for one that all have. `name` limits them to what one name takes.
    func paths(on list: ToolList, as name: OldName? = nil, below prefix: String = "",
               inWord: Bool = false) -> Set<String> {
        let common = ([selecting(on: list)].compactMap(\.self) + fields).map { ($0.name, $0) }
        let own = variants(on: list).filter { name?.selects($0, of: self) ?? true }.flatMap { variant in
            variant.fields.map { (Self.path($0, in: variant), $0) }
        }
        let sent = (common + own).filter { _, field in
            if name?.preset[field.name] != nil { return true }
            // One word of a command holds all fields of an object, so they have no forms.
            guard inWord ? field.lists?.contains(list) ?? true : field.isTaken(on: list) else { return false }
            return name?.takes?.contains(field.name) ?? true
        }
        return sent.reduce(into: []) { paths, own in
            let path = prefix + own.0
            paths.insert(path)
            for shape in own.1.type.shapes {
                paths.formUnion(shape.paths(on: list, below: path + ".", inWord: own.1.command != [.inside]))
            }
        }
    }

    /// Where a read of a field is counted.
    static func path(_ field: Parameter, in variant: Variant) -> String { "\(variant.value.name).\(field.name)" }

    /// The fields of each object that a caller can send, one for each variant.
    func alternatives(on list: ToolList) -> [[Parameter]] {
        let common = [selecting(on: list)].compactMap(\.self) + fields
        let all = selector == nil ? [common] : variants(on: list).map { common + $0.fields }
        return all.map { $0.filter { $0.isTaken(on: list) } }
    }

    /// The same with only the variants that one name or one search hit stands for.
    func only(_ names: Set<String>) -> Self {
        var shape = self
        shape.variants.removeAll { !names.contains($0.value.name) }
        return shape
    }
}

/// One value of the selecting key, with what only this operation, kind or engine has.
public struct Variant: Sendable {
    public var value: Choice
    public var purpose: String
    public var fields: [Parameter]
    public var groups: [Group]
    public var lists: Set<ToolList>?
    /// In addition to those of the entry. A search hit and its live state are about one variant.
    public var needs: [Requirement] = []
    public var keywords: [String] = []
    /// What is true only for the callers of one list.
    public var notes: [ToolList: String] = [:]

    public init(_ value: Choice, _ purpose: String = "", _ fields: [Parameter] = [], groups: [Group] = [],
                lists: Set<ToolList>? = nil) {
        self.value = value
        self.purpose = purpose
        self.fields = fields
        self.groups = groups
        self.lists = lists
    }

    public func with(_ change: (inout Self) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }
}
