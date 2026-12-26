import Foundation
import HubCatalog
import Synchronization
import Testing

@Suite struct Parsing {
    /// Only keys that the caller sent count for needs and excludes.
    @Test func defaultsAreNotSent() throws {
        let tap = RealTools.tap
        let byTarget = try Arguments(["target": ["label": "OK"]], for: tap)
        #expect(try byTarget.require("fingers") == 1)
        #expect(try !byTarget.isSent("fingers"))
        #expect(refusal(tap, ["target": ["label": "OK"], "fingers": 1]).hasPrefix("fingers: cannot be used with t"))
        let move = Sample.move.entry
        #expect(refusal(move, ["direction": "up", "grid_step": 0.1]).hasPrefix("grid_step: needs grid = true"))
        #expect(refusal(move, ["direction": "up", "grid": false, "grid_step": 0.1]).contains("needs grid = true"))
        #expect(refusal(move, ["direction": "up", "grid": true, "grid_step": 0.1]) == "accepted")
    }

    @Test func groups() {
        let tap = RealTools.tap
        #expect(refusal(tap, [:]).hasPrefix("x, y, target: give x and y, or target"))
        #expect(refusal(tap, ["x": 0.5]).hasPrefix("x: needs y"))
        #expect(refusal(tap, ["x": 0.5, "y": 0.5, "target": ["label": "OK"]]).hasPrefix("x, target: give only one"))
        #expect(refusal(tap, ["target": ["index": 2]]).hasPrefix("target.label, target.identifier: give at least one"))
        let pair = Shape([Parameter("a", .integer), Parameter("b", .integer)], groups: [.together(["a", "b"])])
        let both = Entry("t", "", "", pair)
        #expect(refusal(both, [:]) == "accepted")
        #expect(refusal(both, ["b": 1]).hasPrefix("b: needs a"))
    }

    @Test func aWrongValueNamesTheNearestValue() {
        let move = Sample.move.entry
        let wrong = refusal(move, ["direction": "dwon"])
        #expect(wrong == "direction: unknown value dwon. Nearest: down. Valid: up, down. \(move.helpCall)")
        #expect(refusal(move, ["direction": 5]).contains("expected one of up, down, got 5. Valid: up, down"))
        #expect(refusal(move, ["direction": "below"]).contains("below is now down. Nearest: down"))
        #expect(refusal(move, ["direction": "up", "step": 1]).contains("Nearest: steps. Valid: action, direction, "))
        #expect(refusal(move, ["direction": "up", "steps": 11]).contains("11 is out of range, expected 1 to 10"))
        #expect(refusal(move, ["direction": "up", "steps": true]).contains("got true"))
        #expect(refusal(move, ["direction": "up", "steps": 1.5]).contains("got 1.5"))
        #expect(refusal(move, [:]).hasPrefix("direction: is missing"))
        #expect(refusal(RealTools.tap, ["x": 400, "y": 1]).contains("0 to 1 (fraction of the screen, not pixels)"))
        #expect(refusal(RealTools.control, ["control": "crown", "steps": 0]).contains("expected -100 to 100, not 0"))
        #expect(refusal(move, ["direction": "up", "_meta": 1]) == "accepted")
        #expect(refusal(RealTools.tap, ["target": ["label": "a", "_meta": 1]]).hasPrefix("target._meta: unknown key"))
    }

    /// A handler reads a parameter on every list, also where the caller cannot give it.
    @Test func defaultWithoutTheKey() throws {
        let entry = Entry("a", "b", "", [
            Parameter("describe", .boolean).with { field in
                field.lists = [.new]
                field.fallback = false
            }
        ]).with { $0.lists = [.new, .simulator] }
        #expect(try Arguments([:], for: entry, on: .simulator).require("describe") == false)
        #expect(refusal(entry, ["describe": true], on: .simulator).contains("unknown key"))
    }

    /// `device saved`: every operation has its own keys, and the old spelling leads to the new one.
    @Test func variants() throws {
        let saved = RealTools.saved
        #expect(try Arguments([:], for: saved).require("op") == "list")
        #expect(refusal(saved, ["op": "save", "token": "T"]).hasPrefix("snapshot: is missing"))
        #expect(refusal(saved, ["op": "save", "token": "T", "name": "a"]).contains("name: this list calls it snapshot"))
        #expect(refusal(saved, ["op": "delete", "snapshot": "a", "token": "T"])
            .contains("token: not used by op delete, only by save"))
        #expect(refusal(saved, ["op": "restore", "snapshot": "a", "overwrite": true]).contains("needs to_udid"))
        #expect(refusal(saved, ["op": "sav"]).contains("Nearest: save. Valid: list, save, restore, delete"))
        #expect(refusal(saved, ["op": "delete", "snapshot": "a", "direction": "up"]).contains("direction: unknown key"))
        #expect(refusal(saved, ["op": "delete", "snapshot": "a", "x": 1]).contains("x: unknown key"))
        #expect(refusal(RealTools.wait, ["target": ["label": "a"], "x": 1]).contains("x: unknown key"))
    }

    @Test func aKeyOfAnotherActionNamesIt() {
        let other = Entry("inspect", "ocr", "Read text", [Parameter("languages", .list(of: .string))])
        let entry = RealTools.screenshot
        #expect(throws: InputError("languages", "not used by inspect screenshot, only by inspect ocr",
                                   valid: ["action"], help: entry.helpCall)) {
            try Arguments(["languages": ["ko"]], for: entry, others: [entry, other])
        }
    }

    /// `act.actions`: items by `type`, checked and counted like the top level.
    @Test func nestedItems() throws {
        let act = RealTools.act
        let input: [String: Any] = ["app": "Notes", "actions": [
            ["type": "click", "element": 4], ["type": "set_value", "element": 1, "text": ""],
            ["type": "menu", "path": ["File", "New"]], ["type": "wait", "seconds": 1]
        ]]
        let arguments = try Arguments(input, for: act)
        let actions: [Arguments] = try arguments.require("actions")
        #expect(try actions.map { try $0.require("type", as: String.self) } == ["click", "set_value", "menu", "wait"])
        #expect(try actions[2].require("path") == ["File", "New"])
        #expect(throws: InputError.self) { try actions[0].value("undeclared", as: Int.self) }
        // `path` belongs to another type of item.
        #expect(throws: InputError.self) { try actions[0].value("path", as: [String].self) }
        #expect(throws: InputError.self) { try actions[0].isSent("path") }
        var coverage = Coverage(act)
        try coverage.add(arguments)
        #expect(coverage.unread == ["actions.click.count", "actions.click.element", "actions.set_value.element",
                                    "actions.set_value.text", "actions.wait.seconds", "app"])
    }

    /// `element` of a click and of a text are two parameters: the reader of one says nothing about the other.
    @Test func readsOfEachVariant() throws {
        func run(_ item: Arguments, _ events: inout [String]) throws {
            switch try item.require("type", as: String.self) {
            case "click":
                events.append("click \(try item.require("element", as: Int.self)) \(try item.value("count") ?? 1)")
            case "set_value":
                let text = try item.require("text", as: String.self)
                events.append("set \(try item.require("element", as: Int.self)) \(text)")
            case "menu": events.append("menu \(try item.require("path", as: [String].self))")
            default: events.append("wait \(try item.value("seconds") ?? 0.5)")
            }
        }
        var events: [String] = [], coverage = Coverage(RealTools.act)
        let items: [[String: Any]] = [
            ["type": "click", "element": 4, "count": 2], ["type": "menu", "path": ["File"]],
            ["type": "wait", "seconds": 2], ["type": "set_value", "element": 7, "text": "a"]
        ]
        for item in items {
            let arguments = try Arguments(["app": "Notes", "actions": [item]], for: RealTools.act)
            _ = try arguments.require("app", as: String.self)
            for own in try arguments.require("actions", as: [Arguments].self) { try run(own, &events) }
            try coverage.add(arguments)
            if item["type"] as? String == "wait" {
                #expect(coverage.unread == ["actions.set_value.element", "actions.set_value.text"])
            }
        }
        #expect(events == ["click 4 2", "menu [\"File\"]", "wait 2.0", "set 7 a"])
        try coverage.check()
    }

    @Test func nestedErrors() {
        let act = RealTools.act
        func item(_ item: [String: Any]) -> String {
            refusal(act, ["app": "Notes", "actions": [["type": "wait"], item]])
        }
        #expect(item(["type": "click", "element": "4"]).hasPrefix("actions[1].element: expected whole number"))
        #expect(item(["type": "click", "element": 4, "text": "a"]).contains("by type click, only by set_value"))
        #expect(item(["type": "menu", "path": ["File", 2]]).hasPrefix("actions[1].path[1]: expected text, got 2"))
        #expect(item(["type": "menu", "path": [String]()]).contains("path: has 0 items, expected 1 to 8"))
        #expect(item(["element": 4]).hasPrefix("actions[1].type: is missing. Valid: click, set_value, menu, wait"))
        #expect(refusal(act, ["app": "Notes", "action": "x"]).hasPrefix("action: unknown key"))
    }

    /// `expect.value`: text or boolean by kind, and null.
    @Test func unions() throws {
        func patch(_ expect: Any) -> [String: Any] { ["step_patch": ["expect": expect]] }
        let update = RealTools.update
        #expect(refusal(update, patch(NSNull())) == "accepted")
        #expect(refusal(update, patch(["kind": "checked", "value": "yes"])).contains("expect.value: expected true"))
        #expect(refusal(update, patch(["kind": "value_equals", "value": 3])) == "accepted")
        #expect(refusal(update, patch(["kind": "value_equals"])).contains("step_patch.expect.value: is missing"))
        #expect(refusal(update, patch(["kind": "any_change", "value": "a"])).contains("only by checked, value_equals"))
        #expect(refusal(update, patch(3)).contains("expected object, or null, got 3"))
        let arguments = try Arguments(patch(["kind": "checked"]), for: update)
        let expect: Arguments = try arguments.require("step_patch", as: Arguments.self).require("expect")
        #expect(try expect.require("value") == true)
    }

    /// A step of a scenario has exactly one action.
    @Test func scenarioSteps() {
        func step(_ action: [String: Any]) -> [String: Any] { ["name": "a", "steps": [["action": action]]] }
        let file = RealTools.scenario
        #expect(refusal(file, step(["button": ["name": "home"]])) == "accepted")
        #expect(refusal(file, step([:])).contains("give wait, or button, or shake"))
        #expect(refusal(file, step(["shake": [:], "button": ["name": "home"]])).contains("give only one of"))
        #expect(refusal(file, step(["swim": 1])).contains("steps[0].action.swim: unknown key. Nearest: wait"))
    }
}

@Suite struct OldLists {
    @Test func oldSpellings() throws {
        let saved = RealTools.saved
        let old = try Arguments(["op": "save", "name": "a", "create": "yes", "token": "T"], for: saved, on: .simulator)
        #expect(try old.require("snapshot") == "a")
        #expect(try old.require("overwrite") == true)
        let silent = try Arguments(["op": "save", "name": "a", "token": "T"], for: saved, on: .simulator)
        #expect(try silent.require("overwrite") == true)
        #expect(try Arguments(["op": "save", "snapshot": "a", "token": "T"], for: saved).require("overwrite") == false)
        #expect(refusal(saved, ["op": "save", "snapshot": "a", "token": "T"], on: .simulator)
            .contains("snapshot: this list calls it name"))
        #expect(refusal(saved, ["op": "restore", "name": "a", "udid": "1", "to": "2"], on: .simulator)
            .contains("udid: udid is given twice"))
        #expect(refusal(saved, ["op": "restore", "name": "a", "create": true], on: .simulator)
            .contains("create: not used by op restore, only by save"))
    }

    @Test func conversionsAndOldValues() throws {
        let hinge = try Arguments(["control": "Hinge", "value": "0.5"], for: RealTools.control, on: .simulator)
        #expect(try hinge.require("angle_degrees", as: Double.self) == 90)
        #expect(refusal(RealTools.control, ["control": "hinge", "value": 90], on: .simulator)
            .contains("90 is out of range, expected 0 to 1. "))
        let double = try Arguments(["control": "doubletap"], for: RealTools.control, on: .simulator)
        #expect(try double.require("control") == "double_tap")
        #expect(refusal(RealTools.control, ["control": "Hinge", "angle_degrees": 1]).contains("Nearest: hinge"))
    }

    /// Numbers and words as text, null and an empty text as absent: the old lists took them.
    @Test func lenientValues() throws {
        for word: Any in ["true", "Yes", "on", "1", 1, true] {
            let arguments = try Arguments(["x": "0.5", "y": 0.5, "describe": word], for: RealTools.tap, on: .simulator)
            #expect(try arguments.require("describe") == true)
            #expect(try arguments.require("x", as: Double.self) == 0.5)
        }
        for word: Any in ["false", "no", "off", "0", 0, NSNull()] {
            let arguments = try Arguments(["x": 0, "y": 1, "describe": word], for: RealTools.tap, on: .simulator)
            #expect(try arguments.require("describe") == false)
        }
        #expect(refusal(RealTools.tap, ["x": 0, "y": 1, "target": NSNull()], on: .simulator) == "accepted")
        #expect(refusal(RealTools.tap, ["x": 0, "y": 1, "describe": "maybe"], on: .simulator).contains("got \"maybe\""))
        for value: Any in ["yes", 1, NSNull(), ""] {
            #expect(refusal(RealTools.tap, ["x": 0, "y": 1, "describe": value]).hasPrefix("describe: expected true"))
        }
        #expect(refusal(RealTools.tap, ["x": "0", "y": 1]).hasPrefix("x: expected number"))
    }

    /// The web hub takes text for numbers and any case, but has no old names.
    @Test func webValues() throws {
        let hinge = try Arguments(["control": "HINGE", "angle_degrees": "90"], for: RealTools.control, on: .web)
        #expect(try hinge.require("control", as: String.self) == "hinge")
        #expect(try hinge.require("angle_degrees", as: Double.self) == 90)
        #expect(refusal(RealTools.control, ["control": "hinge", "value": 0.5], on: .web).hasPrefix("value: "))
        #expect(refusal(RealTools.control, ["control": "doubletap"], on: .web).contains("is now double_tap"))
    }

    /// One old tool name stands for one operation and takes its own parameters.
    @Test func presets() throws {
        let list = ServedList(RealTools.catalog, on: .legacy)
        #expect(try Saved.call("save_state", ["name": "a", "token": "T"], in: list, backend: ()) == "save")
        #expect(try Saved.call("saved_states", [:], in: list, backend: ()) == "list")
        #expect(throws: InputError.self) { try Saved.call("save_state", ["op": "list"], in: list, backend: ()) }
        #expect(throws: InputError.self) { try Saved.call("saved_states", ["name": "a"], in: list, backend: ()) }
    }

    enum Saved: CatalogAction {
        case saved

        var entry: Entry { RealTools.saved }

        func run(_ arguments: Arguments, on _: Void) throws -> String { try arguments.require("op") }
    }
}

@Suite struct Dispatch {
    private func refused(_ tool: String, _ input: [String: Any], on list: ToolList = .new) -> String {
        do {
            _ = try OldLists.Saved.call(tool, input, in: ServedList(RealTools.catalog, on: list), backend: ())
            return "accepted"
        } catch {
            return error.localizedDescription
        }
    }

    /// S5: an error speaks in the words of the list, also where it sends the caller for more.
    @Test func helpOfTheCaller() {
        let point: [String: Any] = ["x": 0.5, "y": 0.5, "finger": 1]
        #expect(refused("gesture", point.merging(["action": "tap"]) { $1 })
            .hasSuffix(#"help {"tool":"gesture","action":"tap"}"#))
        #expect(refused("tap", point, on: .legacy).hasSuffix(#"help {"tool":"tap"}"#))
        #expect(refused("device", ["action": "saved", "op": "save", "snapshot": "a"])
            == "token: is missing, expected text. Take it from device acquire first. "
            + #"help {"tool":"device","action":"saved"}"#)
        #expect(refused("save_state", ["name": "a"], on: .legacy)
            == #"token: is missing, expected text. Take it from acquire_device first. help {"tool":"save_state"}"#)
        #expect(throws: InputError("y", "is missing, expected number 0 to 1, fraction of the screen, not pixels",
                                   help: "gesturectl tap --help")) { try RealTools.catalog.command(["tap", "0"]) }
    }

    /// A client that waits for its new app makes a catalog before the files of the app are complete.
    @Test func versionIsReadLate() {
        let reads = Mutex(0)
        let catalog = Catalog([RealTools.tap], appVersion: reads.withLock { count in
            count += 1
            return "7.7"
        })
        #expect(throws: Never.self) { try catalog.command(["tap", "0", "0"]) }
        #expect(reads.withLock { $0 } == 0)
        #expect(catalog.help().hasPrefix("GestureHub 7.7, catalog"))
    }

    @Test func oneErrorForEveryUnknownName() {
        #expect(refused("device", ["action": "saved"]) == "accepted")
        #expect(refused("inspect", ["action": "screenshoot"]) == "inspect screenshoot: unknown action. "
            + #"Nearest: screenshot. Valid: wait, screenshot. help {"tool":"inspect"}"#)
        #expect(refused("inspect", [:]).hasPrefix("action: is missing. Valid: wait, screenshot"))
        #expect(refused("inspct", [:]).contains("unknown tool. Nearest: inspect. Valid: device, gesture"))
        #expect(refused("inspect", ["action": "wait_gone"])
            .contains("does not exist: the simulator tools only wait for an element to appear. Nearest: inspect {"))
        #expect(refused("inspct", ["action": "wait"]).hasPrefix("inspct: unknown tool. Nearest: inspect"))
        #expect(refused("browser", [:]).contains("Served by browserctl mcp"))
        #expect(refused("browser", ["action": "wait"]).contains("exists, not in this list. Served by browserctl mcp"))
        #expect(refused("save_state", [:]).contains("this list calls it device saved"))
        #expect(refused("device", ["action": "saved"], on: .legacy).contains("this list calls it saved_states"))
        #expect(refused("gesture", ["action": "tap", "x": 0, "y": 0]).contains("belongs to another area"))
    }

    /// A rule or a refusal can hold on one list only.
    @Test func rulesOfOneList() {
        let entry = Entry("app", "net", "", [
            Parameter("enabled", .boolean).with { $0.needs = [Rule("relaunch", is: true, when: true, on: [.new])] },
            Parameter("relaunch", .boolean).with { $0.fallback = false },
            Parameter("reset", .boolean).with { field in
                field.old = ["enable"]
                field.refusals = [Refusal(true, on: [.simulator], "deletes passwords",
                                          nearest: .command(["env", "--keychain-reset"]))]
            }
        ]).with { $0.lists = [.new, .simulator] }
        #expect(refusal(entry, ["enabled": true]).hasPrefix("enabled: needs relaunch = true"))
        #expect(refusal(entry, ["enabled": false]) == "accepted")
        #expect(refusal(entry, ["enabled": true], on: .simulator) == "accepted")
        #expect(refusal(entry, ["enable": true], on: .simulator)
            .hasPrefix("enable: deletes passwords. Nearest: gesturectl env --keychain-reset"))
        #expect(refusal(entry, ["enable": false], on: .simulator) == "accepted")
        #expect(refusal(entry, ["reset": true]) == "accepted")
    }
}
