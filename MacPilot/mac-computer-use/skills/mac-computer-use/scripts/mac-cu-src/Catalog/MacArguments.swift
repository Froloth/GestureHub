import Foundation
#if canImport(HubCatalog)
import HubCatalog
#endif

/// The way from a call to the arguments that the code of the tools reads. It has no state and touches nothing, so the
/// routing and the replay of the recorded calls use the same one.
///
/// `MacCatalog.routed` is the whole way: `prepared`, which the catalog runs before its parser, and `arguments`.
enum MacArguments {
    /// `notes`: what the answer must tell a caller of an old list.
    typealias Routed = (arguments: [String: Any], notes: [String])

    // MARK: Before the check

    private static let cuts = [
        "title": MacLimits.stepTitle, "detail": MacLimits.stepDetail, "target_label": MacLimits.stepLabel
    ]

    /// mac-R25: an empty text of these is the same as none. A rule of the entry would count it as sent.
    private static let texts: [String: [String]] = [
        "get_app_state": ["query"], "act": ["goal", "receipt", "expected", "observed"], "\(MacBrowserAction.tool) network": ["filter"],
        "tutor start": ["title", "window"], "tutor update": ["title"]
    ]
    private static let targetTexts = ["identifier", "title", "role"]

    /// Only for `start`: in a change of a walkthrough an empty one removes the text of the step.
    private static let stepTexts = ["detail", "target_label"]

    /// It stands in each entry, so the check of a call, the audit and `help` use it on every list and in every process.
    static func preparation(of entry: Entry) -> Preparation {
        let tool = entry.tool
        return Preparation { input, list in try prepared(input, for: tool, on: list) }
    }

    /// Every call goes through this before the parser. It drops the empty texts on both lists.
    ///
    /// mac-R6: an old list cuts the texts of a step as the code does, TutorModel.swift, and says so. The entry
    /// has the limits, and they are an error on the new list.
    private static func prepared(_ input: [String: Any], for tool: String, on list: ToolList) throws
    -> (input: [String: Any], notes: [String]) {
        let name = [tool, input["action"] as? String].compactMap(\.self).joined(separator: " ")
        var input = dropped(texts[name] ?? [], of: list.isOld ? withoutNull(input) : input), notes: [String] = []
        guard tool == "tutor" else { return (input, []) }
        if let steps = input["steps"] as? [Any] {
            input["steps"] = try steps.enumerated().map { index, step -> Any in
                guard let step = step as? [String: Any] else { return step }
                let place = "steps[\(index)]"
                let full = targets(of: dropped(stepTexts, of: list.isOld ? try declared(step, at: place) : step))
                return list.isOld ? cut(full, at: place, &notes) : full
            }
        }
        if let patch = input["step_patch"] as? [String: Any] {
            let full = targets(of: list.isOld ? try declared(patch, at: "step_patch") : patch)
            input["step_patch"] = list.isOld ? cut(full, at: "step_patch", &notes) : full
        }
        return (input, notes)
    }

    /// The code of the old list reads `null` as a key that is not there. In a step it has a meaning of its own.
    private static func withoutNull(_ input: [String: Any]) -> [String: Any] {
        var result = input.filter { !($0.value is NSNull) }
        if let actions = result["actions"] as? [Any] {
            result["actions"] = actions.map { action -> Any in
                (action as? [String: Any])?.filter { !($0.value is NSNull) } ?? action
            }
        }
        return result
    }

    // MARK: The spelling of an old list

    /// mac-R9: the old code reads the keys of a step and of its targets, and the kind of `expect`, in any case and with
    /// any `_`. Before the empty texts go: one of two keys that mean the same may be empty.
    private static func declared(_ step: [String: Any], at place: String) throws -> [String: Any] {
        var step = try declared(step, by: TutorStepShape.step, at: place)
        if let target = step["target"] as? [String: Any] {
            step["target"] = try declared(target, by: TutorStepShape.target, at: "\(place).target")
        }
        guard var expect = step["expect"] as? [String: Any] else { return step }
        if let target = expect["target"] as? [String: Any] {
            expect["target"] = try declared(target, by: TutorStepShape.target, at: "\(place).expect.target")
        }
        if let kind = expect["kind"] as? String {
            let kinds = TutorStepShape.expect.variants.map(\.value.name)
            expect["kind"] = kinds.first { plain($0) == plain(kind) } ?? kind
        }
        step["expect"] = expect
        return step
    }

    private static func declared(_ object: [String: Any], by shape: Shape, at place: String) throws -> [String: Any] {
        let names = shape.fields.map(\.name)
        var result: [String: Any] = [:], spellings: [String: String] = [:]
        for (key, value) in object.sorted(by: { $0.key < $1.key }) {
            let name = names.first { plain($0) == plain(key) } ?? key
            if let other = spellings.updateValue(key, forKey: name) {
                throw InputError("\(place).\(name)", "is there twice, as \(other) and as \(key)",
                                 help: #"help {"tool":"tutor","action":"start"}"#)
            }
            result[name] = value
        }
        return result
    }

    private static func plain(_ key: String) -> String { key.replacingOccurrences(of: "_", with: "").lowercased() }

    // MARK: Empty and long texts

    private static func dropped(_ names: [String], of input: [String: Any]) -> [String: Any] {
        input.filter { !names.contains($0.key) || ($0.value as? String)?.isEmpty != true }
    }

    /// The step with the target of its own and that of `expect` without empty texts.
    private static func targets(of step: [String: Any]) -> [String: Any] {
        var step = step
        if let target = step["target"] as? [String: Any] { step["target"] = dropped(targetTexts, of: target) }
        if var expect = step["expect"] as? [String: Any], let target = expect["target"] as? [String: Any] {
            expect["target"] = dropped(targetTexts, of: target)
            step["expect"] = expect
        }
        return step
    }

    private static func cut(_ step: [String: Any], at place: String, _ notes: inout [String]) -> [String: Any] {
        var result = step
        for (key, value) in step.sorted(by: { $0.key < $1.key }) {
            guard let limit = cuts[key], let text = value as? String, text.count > limit else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            result[key] = String(trimmed.prefix(limit))
            if trimmed.count > limit {
                notes.append("\(place).\(key) was cut after \(limit) characters.")
            }
        }
        return result
    }

    // MARK: After the check

    /// The checked arguments with the names of the code. The defaults are there too, so the entry decides them.
    static func arguments(_ call: Arguments, of entry: Entry, on list: ToolList) throws -> Routed {
        var result = try object(call, entry.shape)
        if !entry.action.isEmpty { result["action"] = entry.action }
        // mac-s8: the answer explains `wait` when it is the only time of the call, so the code must see that.
        if entry.tool == MacBrowserAction.tool, entry.action == MacBrowserAction.wait.rawValue,
           try call.isSent("queue_seconds"), try !call.isSent("seconds") { result["seconds"] = nil }
        guard entry.tool == "tutor", entry.action == TutorAction.start.rawValue else { return (result, []) }
        return (result, list.isOld ? try unreachable(call).map { "\($0.place): \($0.reason)." } : [])
    }

    private static func object(_ call: Arguments, _ shape: Shape) throws -> [String: Any] {
        var fields = shape.fields
        if let selector = shape.selector {
            let chosen: String = try call.require(selector.name)
            fields += [selector] + (shape.variants.first { $0.value.name == chosen }?.fields ?? [])
        }
        return try fields.reduce(into: [:]) { result, field in
            guard let value = try call.value(field.name, as: Any.self) else { return }
            result[oldName(field)] = try json(value, field.type)
        }
    }

    /// `queue_seconds` is `wait` in the code, and `x_px` is `x`. A name that is only one more spelling does not count.
    private static func oldName(_ field: Parameter) -> String {
        field.old.first { !$0.keepsName }?.name ?? field.name
    }

    private static func json(_ value: Any, _ type: ValueType) throws -> Any {
        guard let shape = objectShape(type) else { return value }
        if let one = value as? Arguments { return try object(one, shape) }
        if let list = value as? [Arguments] { return try list.map { try object($0, shape) } }
        return value
    }

    private static func objectShape(_ type: ValueType) -> Shape? {
        switch type {
        case .object(let shape): shape
        case .array(let element, _): objectShape(element)
        case .union(let types): types.compactMap(objectShape).first
        default: nil
        }
    }

    /// mac-R23: the checks of `start` that can never be met. The validation of the entry makes them an error on the new
    /// list; an old one gets a note. A patch needs the step that it changes, which only the walkthrough has.
    static func unreachable(_ call: Arguments) throws -> [(place: String, reason: String)] {
        let steps = try call.value("steps", as: [Arguments].self) ?? []
        return try steps.enumerated().compactMap { index, step in
            try TutorStepShape.unreachable(step).map { ("steps[\(index)].expect", $0) }
        }
    }
}
