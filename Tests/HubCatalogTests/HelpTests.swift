import HubCatalog
import Testing

@Suite struct Help {
    private let catalog = RealTools.catalog

    private func first(_ query: String, on list: ToolList = .new) -> String {
        String(catalog.help(query: query, on: list).prefix { $0 != ":" && $0 != "(" })
    }

    /// Function words, word forms, an apostrophe and two words for one name.
    @Test(arguments: [
        ("how can I capture the screen", "inspect screenshot"), ("is there a screenshot", "inspect screenshot"),
        ("screenshot in portrait", "inspect screenshot"), ("take screenshots", "inspect screenshot"),
        ("capturing images of my screen", "inspect screenshot"), ("screen shot", "inspect screenshot"),
        ("wait until it\u{2019}s gone", "inspect wait_gone"), ("wait until gone", "inspect wait_gone"),
        ("wait for an element to appear", "inspect wait"), ("press \u{2013} button", "No entry covers"),
        ("save_state", "device saved"), ("click", "gesture tap"), ("turning a crown", "input control"),
        ("doubletap", "input control")
    ])
    func search(_ query: String, _ expected: String) {
        let answer = first(query)
        #expect(answer.hasPrefix(expected) && !answer.dropFirst(expected.count).hasPrefix("_"))
    }

    @Test func argumentsOfTheTool() throws {
        #expect(try catalog.help(["tool": "gesture", "action": "tap"], on: .new)
            == catalog.help(tool: "gesture", action: "tap"))
        #expect(try catalog.help([:], on: .new) == catalog.help())
        let wrong: [([String: Any], String)] = [
            (["name": "tap"], "name: unknown parameter"), (["query": 1], "query: expected text")
        ]
        for (input, start) in wrong {
            let error = #expect(throws: InputError.self) { try catalog.help(input, on: .new) }
            #expect(error?.message.hasPrefix(start) == true)
        }
    }

    private static let end = "help {} lists every action on this server."

    /// It never says that a feature does not exist: it names the words that no entry has, and what comes closest.
    @Test func noHit() {
        #expect(catalog.help(query: "wait for a unicorn") == """
            No entry covers: unicorn
            Closest entries:
            inspect wait: Wait until an element appears
            inspect wait_gone (does not exist): Wait until an element is gone or disappears
            act: Do things in a Mac app
            browser wait (browserctl mcp): Wait until a selector appears or is gone
            All actions of these tools:
            act
            inspect: wait, screenshot
            \(Self.end)
            """)
        #expect(catalog.help(query: "take a screenshot without a lease").hasPrefix("No entry covers: without, lease\n"))
        #expect(catalog.help(query: "fly") == "No entry covers: fly\nsearch uses English words\n\(Self.end)")
        #expect(catalog.help(query: "crown screenshot").hasPrefix("No entry covers: all of these words together\n"))
    }

    /// No word is known to any entry: then the language is the likely reason, in every script.
    @Test(arguments: ["이동", "Bildschirmfoto aufnehmen", "画面を回転"])
    func otherLanguages(_ query: String) {
        let answer = catalog.help(query: query)
        #expect(answer.hasPrefix("No entry covers: "))
        #expect(answer.hasSuffix("\nsearch uses English words\n\(Self.end)"))
    }

    @Test func overview() {
        #expect(catalog.help() == """
            GestureHub 9.9, catalog \(Catalog.version)
            device: saved
            gesture: tap
            input: control
            act
            tutor: update
            app: scenario
            inspect: wait, screenshot
            Exists, not in this list:
            browser: wait
            Documents:
            scenario_file
            Does not exist; help gives the nearest way:
            inspect: wait_gone
            """)
        #expect(catalog.help(on: .legacy).contains("\nsaved_states\nsave_state\ntap\nExists, not in this list:\n"))
    }

    /// Everything that the entry knows, with nested fields, old names and the live state.
    @Test func full() {
        #expect(catalog.help(tool: "device", action: "saved") == """
            device saved: Snapshots of a simulator: list, save, restore, delete
            Needs lease: the token of device acquire; engine: simulator; device family: iPhone, iPad
            Changes: a folder with the data of the device
            Destroys: with overwrite, the old one
            Limits: snapshots: 20
              op: one of list, save, restore, delete; default list
              With op list
              With op save: Shuts down, copies, boots again
                token: text; from device acquire; required
                snapshot: text; required; old spelling name
                overwrite: true or false; Replaces a snapshot of the same name; default false; \
            true deletes or overwrites; old spelling create
              With op restore
                snapshot: text; required; old spelling name
                to_udid: text; old spelling udid, to
                overwrite: true or false; default false; needs to_udid
              With op delete
                snapshot: text; required; old spelling name
            Error exists: a snapshot has this name. Give overwrite true or another name
            Example: device {"action":"saved","op":"save","token":"T","snapshot":"clean"}
            Example: device {"action":"saved"}
            Example: device {"action":"saved","op":"restore","snapshot":"clean"}
            Command: none, MCP only
            Old names: saved_states (gesturectl mcp --legacy-tools), save_state (gesturectl mcp --legacy-tools)
            Now: available
            """)
        let tap = catalog.help(tool: "gesture", action: "tap")
        #expect(tap.contains("\n  target: object\n    label: text\n    identifier: text\n    index: whole number 0 to"))
        #expect(tap.contains("\n    At least one of: label, identifier\n"))
        #expect(tap.contains("\n  Exactly one of: x and y, or target\n"))
        #expect(catalog.help(tool: "app", action: "scenario").contains(#"see help {"tool":"scenario_file"}"#))
    }

    /// S6: the page of an old name is about the operation that the name stands for, with an example that works.
    @Test func oldNames() throws {
        for page in [catalog.help(tool: "save_state", on: .legacy), catalog.help(query: "save_state", on: .legacy)] {
            #expect(page.hasPrefix("""
                save_state: Snapshots of a simulator: list, save, restore, delete
                Shuts down, copies, boots again
                Needs lease: the token of acquire_device; engine: simulator; device family: iPhone, iPad
                """))
            #expect(page.contains("""

                  token: text; from acquire_device; required
                  name: text; required
                  create: true or false; Replaces a snapshot of the same name; default true

                """))
            #expect(page.contains("\nExample: save_state {\"token\":\"T\",\"name\":\"clean\"}\n"))
        }
        let call = try ServedList(catalog, on: .legacy).check("save_state", ["token": "T", "name": "clean"])
        #expect(try call.arguments.require("op") == "save")
        for page in [catalog.help(tool: "save_state"), catalog.help(query: "save_state")] {
            #expect(page.hasPrefix("device saved (op save): Snapshots"))
            #expect(page.contains("\n    snapshot: text; required"))
            #expect(!page.contains("With op restore"))
            #expect(page.contains(#"Example: device {"action":"saved","op":"save","token":"T","snapshot":"clean"}"#))
            #expect(!page.contains(#""op":"restore""#))
        }
        #expect(catalog.help(query: "saved_states", on: .legacy).hasPrefix("saved_states: "))
        #expect(catalog.help(tool: "get_app_stat").hasPrefix("No entry has this name: get_app_stat\n"))
    }

    /// E1, E3: a flag has no value, so its line has no type, no default and no text of the parameter behind it.
    @Test func flags() {
        let entry = Entry("app", "cache", "Install an app", [
            Parameter("force", .boolean, "Installs in any case").with { field in
                field.fallback = false
                field.fallbacks = [.command: true]
                field.command = [.flag("--if-changed", is: false, saying: "Leaves out an app that is there")]
                field.excludes = [Rule("text", when: true)]
            },
            Parameter("text", .string, "What is typed").with { $0.command = [.text("text")] }
        ], kind: .command).with { $0.commands = [CommandUse("cache", example: ["--if-changed", "a"])] }
        let page = Catalog([entry], appVersion: "1").commandHelp()
        #expect(page == """
            gesturectl cache [--if-changed] [<text...>]
            Install an app
              --if-changed: flag, no value; Leaves out an app that is there
              <text...>: text; What is typed; every word that is no option, also one after a flag
            Example: gesturectl cache --if-changed a
            """)
    }

    /// The program page has the variables that the program reads; the help of one command does not repeat them.
    @Test func settings() {
        let own = Catalog([RealTools.tap], appVersion: "1", settings: [.command: [
            Setting("HUB_STATE", "Another folder for the state"), Setting("HUB_DEBUG"), Setting("HUB_DELAY")
        ]])
        #expect(own.commandHelp().hasSuffix("""

            Environment of gesturectl
              HUB_STATE: Another folder for the state
              To look for a fault only: HUB_DEBUG, HUB_DELAY
            """))
        #expect(!own.commandHelp(startingWith: "tap").contains("HUB_"))
    }

    /// Two entries that a reader takes for each other, in the words of the caller, and before the fields.
    @Test func distinctions() {
        let tap = RealTools.tap.with { entry in
            entry.distinctions = [Distinction("inspect screenshot", "sends nothing")]
            entry.notes = [.legacy: "It has no target there"]
        }
        let own = Catalog([tap, RealTools.screenshot], appVersion: "1")
        let line = "Not to be confused with inspect screenshot, which sends nothing\n"
        #expect(own.help(tool: "gesture", action: "tap").hasPrefix("gesture tap: Touch a point or an element\n" + line))
        #expect(own.commandHelp(startingWith: "tap")
            .contains("\nNot to be confused with MCP inspect screenshot, which sends nothing\n"))
        #expect(own.help(tool: "tap", on: .legacy).contains("\nIt has no target there\n  x: "))
        #expect(!own.help(tool: "gesture", action: "tap").contains("It has no target"))
    }

    /// S5: help on an old list has the names, values, units and limits of that list.
    @Test func wordsOfAnOldList() {
        let page = catalog.help(tool: "input", action: "control", on: .simulator)
        #expect(page.contains("\n  control: one of crown, hinge, doubletap; required\n"))
        #expect(page.contains("\n    value: number 0 to 1; 0 is closed, 1 is open; required\n"))
        #expect(page.contains("\n  With control doubletap\n"))
        #expect(page.contains(#"Example: input {"action":"control","control":"hinge","value":0.5}"#))
        #expect(!page.contains("angle_degrees") && !page.contains("degrees, 0 is closed"))
        let new = catalog.help(tool: "input", action: "control")
        #expect(new.contains("angle_degrees: number 0 to 180; degrees, 0 is closed; required; old spelling value"))
        let entry = Entry("app", "net", "", [
            Parameter("relaunch", .boolean).with { $0.old = ["grant"] },
            Parameter("mode", .choice([Choice("full", old: ["all"])])).with { $0.fallback = "full" },
            Parameter("enabled", .boolean).with { $0.needs = [Rule("relaunch", is: true), Rule("mode", is: "full")] }
        ]).with { $0.lists = [.new, .simulator] }
        let old = Catalog([entry], appVersion: "1").help(tool: "app", action: "net", on: .simulator)
        #expect(old.contains("\n  mode: one of all; default all\n"))
        #expect(old.contains("\n  enabled: true or false; needs grant = true; needs mode = all\n"))
    }

    /// A missing feature has a reason and a nearest call and no live state; so has one of another list.
    @Test func neverClaimed() {
        let gone = catalog.help(tool: "inspect", action: "wait_gone")
        #expect(gone == """
            inspect wait_gone (does not exist): Wait until an element is gone or disappears
            Reason: the simulator tools only wait for an element to appear
            Nearest: inspect {"action":"wait","target":{"label":"Next"}}
            """)
        let foreign = catalog.help(tool: "browser", action: "wait")
        #expect(foreign.contains("Not in this list. Served by browserctl mcp: browser wait"))
        #expect(!foreign.contains("Now:"))
        // The nearest way has the words of the caller, or names its server.
        #expect(catalog.help(tool: "inspect", action: "wait_gone", on: .legacy)
            .hasSuffix(#"{"action":"wait","target":{"label":"Next"}}, served by gesturectl mcp"#))
        let tool = catalog.help(tool: "inspect")
        #expect(tool.contains("inspect wait_gone: Wait until an element is gone or disappears (does not exist)"))
        #expect(!catalog.help(tool: "scenario_file").contains("Now:"))
    }

    @Test func liveState() {
        let state = LiveState.unavailable(reason: "no lease", cure: "Call device acquire")
        let closed = Catalog([RealTools.screenshot], appVersion: "1") { _ in state }
        #expect(closed.help(tool: "inspect", action: "screenshot")
            .hasSuffix("Now: not now: no lease. Call device acquire"))
        let unknown = Catalog([RealTools.screenshot], appVersion: "1")
        #expect(unknown.help(tool: "inspect", action: "screenshot").hasSuffix("Now: unknown until first use"))
    }
}
