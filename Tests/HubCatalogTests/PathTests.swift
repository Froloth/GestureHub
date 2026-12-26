import HubCatalog
import Testing

/// A hit is one path that a call can really take.
@Suite struct Paths {
    private let catalog = MoreTools.limited

    /// B3: the words of two engines or two operations together are no hit.
    @Test(arguments: ["chromium F1", "select hidden"])
    func neverCombined(_ query: String) {
        let answer = catalog.help(query: query)
        #expect(answer.hasPrefix("No entry covers: all of these words together\nClosest entries:\nbrowser "))
        #expect(!answer.contains("Now:"))
    }

    /// B3: the needs, the example and the live state are those of the engine that was found.
    @Test func oneEngine() {
        let events = catalog.help(query: "apple events F1")
        #expect(events.hasPrefix("browser key (engine apple_events): Press a key\n"))
        #expect(events.contains("\n    Needs permission: Automation\n"))
        #expect(events.contains(#"Example: browser {"action":"key","engine":"apple_events","key":"F1"}"#))
        #expect(!events.contains("chromium"))
        #expect(events.hasSuffix("Now: not now: Automation is off. Turn it on in System Settings"))
        let chromium = catalog.help(query: "chromium enter")
        #expect(chromium.hasPrefix("browser key (engine chromium): "))
        #expect(!chromium.contains("F1") && !chromium.contains("Automation"))
        #expect(chromium.hasSuffix("Now: available"))
        let both = catalog.help(tool: "browser", action: "key")
        #expect(both.contains("\nNow, engine apple_events: not now: Automation is off."))
        #expect(both.hasSuffix("\nNow, engine chromium: available"))
    }

    @Test func oneOperation() {
        #expect(catalog.help(query: "hidden").hasPrefix("browser command (command wait): Drive a page\n"))
        #expect(catalog.help(query: "browser command").hasPrefix("browser command: Drive a page\n"))
    }

    /// S12: a word for a direction separates two operations.
    @Test func directions() {
        #expect(catalog.help(query: "pool up").hasPrefix("device pool (op up): "))
        #expect(catalog.help(query: "pool down").hasPrefix("device pool (op down): "))
        #expect(catalog.help(query: "pool").hasPrefix("device pool: "))
        #expect(catalog.help(query: "pool up", on: .simulator).hasPrefix("device pool_up: "))
        #expect(catalog.help(query: "wake up the pool").contains("device pool"))
    }

    /// C14: with only two ways, the one that was ruled out must not come back as "the whole entry".
    @Test func onlyTwoWays() {
        let pool = Entry("device", "pool", "Ready simulators", Shape(by: .selector("op"), [
            Variant("up", "Starts them"), Variant("down", "Stops them")
        ])).with { $0.examples = [#"{"action":"pool","op":"up"}"#, #"{"action":"pool","op":"down"}"#] }
        let two = Catalog([pool], appVersion: "1")
        #expect(two.problems.isEmpty)
        #expect(two.help(query: "pool up").hasPrefix("device pool (op up): "))
        #expect(two.help(query: "pool down").hasPrefix("device pool (op down): "))
        #expect(two.help(query: "pool").hasPrefix("device pool: "))
        // The third way says nothing about the direction, and the opposite stays out.
        let three = pool.with { $0.shape.variants[0] = Variant("status") }
        #expect(Catalog([three], appVersion: "1").help(query: "pool up").hasPrefix("device pool (op status): "))
    }

    /// S12: a hit that has no room for its page still says where it is.
    @Test func shortHits() {
        let lists: [(String, ToolList)] = [("a", .new), ("b", .new), ("c", .new), ("d", .macCU)]
        let entries = lists.map { name, list in
            Entry("tool_\(name)", "spin", "Spin").with { entry in
                entry.lists = [list]
                entry.examples = [#"{"action":"spin"}"#]
            }
        }
        #expect(Catalog(entries, appVersion: "1").help(query: "spin")
            .hasSuffix("\n\nMore hits:\ntool_d spin (mac-cu): Spin " + entries[3].helpCall))
    }

    /// S6: a nearest way that another program serves has the name of that program.
    @Test func nearestElsewhere() {
        let gap = Entry.unsupported("inspect", "hover", "Rest a pointer", because: "a finger cannot hover",
                                    nearest: .command(["pool"]))
        let pool = MoreTools.pool.with { $0.commands = [CommandUse("pool", preset: ["op": "status"])] }
        let both = Catalog([gap, pool], appVersion: "1")
        #expect(both.problems.isEmpty)
        #expect(both.help(tool: "inspect", action: "hover").hasSuffix("\nNearest: gesturectl pool"))
    }
}

extension Paths {
    @Test func allNamesOfAHitStayTogether() {
        let first = Entry("device", "spin", "Turn the device").with { entry in
            entry.lists = [.simulator]
            entry.notes[.simulator] = String(repeating: "界", count: 3_600)
        }
        let pool = MoreTools.pool.with { entry in
            entry.keywords.append("spin")
            entry.notes[.simulator] = String(repeating: "x", count: 2_100)
        }
        let list = Catalog([first, pool], appVersion: "1")
        let text = list.help(query: "spin", on: .simulator)
        let title = list.help(tool: "device", action: "spin", on: .simulator)
        #expect(text.utf8.count <= 16_000)
        #expect(text.hasPrefix(title + "\n\nMore hits:\n"))
        for action in ["pool", "pool_up", "pool_down"] {
            #expect(text.contains(#"help {"tool":"device","action":"\#(action)"}"#))
            #expect(list.help(tool: "device", action: action, on: .simulator).hasPrefix("device " + action + ":"))
        }
    }
}
