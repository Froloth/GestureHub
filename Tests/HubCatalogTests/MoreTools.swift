import Foundation
import HubCatalog

/// Forms that the other areas need: a pool, engines, documents, limits and rules.
enum MoreTools {
    private static let poolShape = Shape(by: .selector("op", default: "status"), [
        Variant("status"),
        Variant("up", "Starts them", [
            Parameter("pool_size", .integer(1...8)).with { field in
                field.fallback = 1
                field.fallbacks = [.simulator: 2]
                field.old = ["count"]
            }
        ]),
        Variant("down", "Stops them", [Parameter("delete", .boolean).with { $0.fallback = false }])
    ])

    /// Each name that an old list or a command has for one operation.
    static let pool = Entry("device", "pool", "Simulators that are ready before you need them",
                            poolShape).with { entry in
        entry.lists = [.new, .simulator]
        entry.old = [
            OldName("device", "pool", on: [.simulator], preset: ["op": "status"], takes: []),
            OldName("device", "pool_up", on: [.simulator], preset: ["op": "up"]),
            OldName("device", "pool_down", on: [.simulator], preset: ["op": "down"])
        ]
        entry.examples = [
            #"{"action":"pool"}"#, #"{"action":"pool","op":"up","pool_size":2}"#, #"{"action":"pool","op":"down"}"#
        ]
    }

    /// `F1` exists for one engine only, and only that one needs a permission.
    static let key = Entry("browser", "key", "Press a key", Shape(by: .selector("engine"), [
        Variant("apple_events", "", [Parameter("key", .choice(["F1", "Enter"]), required: true)])
            .with { $0.needs = [.permission("Automation")] },
        Variant("chromium", "", [Parameter("key", .choice(["Enter"]), required: true)])
    ])).with { entry in
        entry.examples = [
            #"{"action":"key","engine":"apple_events","key":"F1"}"#,
            #"{"action":"key","engine":"chromium","key":"Enter"}"#
        ]
    }

    private static let session = Parameter("session", .string, required: true)

    /// Both operations have `options`, with other keys.
    static let command = Entry("browser", "command", "Drive a page", Shape(by: .selector("command"), [
        Variant("select", "", [Parameter("options", .object([
            session, Parameter("values", .list(of: .text), required: true)
        ]), required: true)]),
        Variant("wait", "", [Parameter("options", .object([
            session, Parameter("state", .choice(["visible", "hidden"]))
        ]), required: true)])
    ])).with { entry in
        entry.examples = [
            #"{"action":"command","command":"select","options":{"session":"s","values":["a"]}}"#,
            #"{"action":"command","command":"wait","options":{"session":"s","state":"hidden"}}"#
        ]
    }

    /// The rule of a tutor that no type can say.
    static let guide = Entry("tutor", "start", "Guide a person", [
        Parameter("label", .limited(bytes: 8)),
        Parameter("steps", .list(of: .object([
            Parameter("id", .string), Parameter("title", .limited(characters: 5), required: true)
        ]), count: 1...20), required: true)
    ]).with { entry in
        entry.examples = [#"{"action":"start","steps":[{"id":"a","title":"One"}]}"#]
        entry.validation = Validation("every id is different, and no title is blank") { arguments, _ in
            let steps: [Arguments] = try arguments.require("steps")
            let ids = try steps.compactMap { try $0.value("id", as: String.self) }
            guard Set(ids).count == ids.count else { throw Mistake(errorDescription: "two steps have one id") }
            let titles = try steps.map { try $0.require("title", as: String.self) }
            guard !titles.contains(where: { $0.allSatisfy(\.isWhitespace) }) else {
                throw Mistake(errorDescription: "a title is blank")
            }
        }
    }

    struct Mistake: LocalizedError { let errorDescription: String? }

    /// The body belongs to the app under test, so nobody checks its keys.
    static let mock = Entry("app", "mock", "Answer a request", [
        Parameter("body", .union([.text, .anyObject])),
        Parameter("status", .integer(100...599)).with { $0.fallback = 200 }
    ]).with { $0.examples = [#"{"action":"mock","status":503,"body":{"error":"down"}}"#] }

    static let entries = [pool, key, command, guide, mock]
    static let catalog = Catalog(entries, appVersion: "9.9")

    /// An area that has the rights for everything except Automation.
    static let limited = catalog.with { needs in
        needs.contains(.permission("Automation"))
            ? .unavailable(reason: "Automation is off", cure: "Turn it on in System Settings") : .available
    }
}
