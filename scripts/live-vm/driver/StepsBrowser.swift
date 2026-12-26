import AppKit

// Steps 7, 11 and 12. They need Google Chrome in the guest, and the extension engine needs the loaded extension.

private let chrome = "/Applications/Google Chrome.app"

private extension World {
    func needChrome() throws {
        try need(FileManager.default.fileExists(atPath: chrome), "Google Chrome is not installed in the guest")
    }

    /// Chrome as the person runs it, with the default profile.
    func openChrome() {
        run("/usr/bin/open", ["-a", chrome])
        waitUntil(10) { processes().contains { $0.command.hasPrefix(chrome + "/Contents/MacOS/Google Chrome") } }
        pause(2)
    }

    /// Opens the local page in the tab that the engine works on and waits until it loaded.
    func page(_ client: Client, _ engine: String, _ nonce: String, _ query: String = "") throws {
        guard let web else { throw Failure("no web server") }
        if engine == "extension" {
            // The extension retries its link once a minute. Another client asks until the link is up.
            let probe = try self.client("wait-" + nonce)
            waitUntil(75) { (try? probe.call("browser", ["engine": engine, "action": "tabs"]).isError) == false }
        }
        let url = web.url + "?n=" + nonce + query
        let reply = try client.call("browser", ["engine": engine, "action": "open", "url": url], timeout: 60)
        guard waitUntil(10, { web.loaded(nonce) }) else { throw Failure("the page did not load: \(short(reply.text))") }
    }
}

private struct Page {
    let client: Client, engine: String

    func number(_ label: String) throws -> Int {
        let reply = try client.ok("browser", ["engine": engine, "action": "page", "tree": "full"], timeout: 60)
        for line in reply.text.split(separator: "\n") where line.contains("\"\(label)\"") {
            if let first = line.split(separator: " ").first, let number = Int(first) { return number }
        }
        throw Failure("no element \"\(label)\" in: \(short(reply.text))")
    }

    func fill(_ number: Int, _ text: String) throws -> Client.Reply {
        try client.call("browser", ["engine": engine, "action": "fill", "element": number, "text": text, "read": true], timeout: 60)
    }
}

private func engines(_ w: World, _ list: [String], _ body: (String) throws -> Void) {
    for engine in list {
        w.part("\(engine)") { try body(engine) }
    }
}

func browserRoutes(_ w: World) throws {
    w.reset(allow: [])
    try w.needChrome()
    try w.needAccessibility()
    let web = try w.startWeb()
    w.openChrome()

    engines(w, ["apple_events", "extension", "devtools"]) { engine in
        // The allow list of the engine before this one holds the identifier of this one.
        w.allow([])
        let denied = try w.client("deny-" + engine)
        let pending = denied.send("browser", ["engine": engine, "action": "tabs"])
        var asked = false
        if let panel = w.waitPanel(8) {
            asked = true
            try w.click(panel.deny)
        }
        let refusal = try pending.wait(40)
        w.check("\(engine): the first call asks and Don't Allow stops it", asked && refusal.isError,
                "panel \(asked); \(refusal.text.prefix(200))")

        w.allow(World.everyTarget)
        let client = try w.client("allow-" + engine)
        let nonce = "m1-" + engine
        try w.page(client, engine, nonce)
        try w.openEditor()
        let pointer = NSEvent.mouseLocation
        let page = Page(client: client, engine: engine)
        let button = try page.number("Press button")
        let click = try client.call("browser", ["engine": engine, "action": "click", "element": button], timeout: 60)
        let field = try page.number("First name field")
        let fill = try page.fill(field, "typed by " + engine)
        pause(1)
        let value = web.values(nonce)["first"] ?? ""
        w.check("\(engine): click and fill change the page", web.count(nonce, "click", "press") == 1 && value == "typed by " + engine,
                "clicks \(web.count(nonce, "click", "press")), first \(value); \(click.text.prefix(100)) / \(fill.text.prefix(100))")
        let moved = hypot(NSEvent.mouseLocation.x - pointer.x, NSEvent.mouseLocation.y - pointer.y)
        w.check("\(engine): the front app and the pointer stay", w.front() == "TextEdit" && moved < 2, "front \(w.front()), pointer moved \(moved)")

        if engine == "devtools" {
            let own = processes().contains { $0.command.contains("--user-data-dir=" + w.config.support + "/browser-profile") }
            w.check("devtools uses its own profile", own, "profile folder \(own)")
            _ = try client.call("browser", ["engine": engine, "action": "quit"])
        }
        if engine == "extension" {
            let hosts = w.toolProcesses("chrome-extension://")
            w.check("extension uses the link of the tested product", !hosts.isEmpty, "native hosts \(hosts.map(\.command))")
        }
        w.allow([])
    }

    w.part("no engine means Apple Events and the person's browser") {
        w.allow(World.everyTarget)
        let client = try w.client("default")
        let implicit = try client.call("browser", ["action": "tabs"], timeout: 60)
        let explicit = try client.call("browser", ["engine": "apple_events", "action": "tabs"], timeout: 60)
        w.check("no engine means Apple Events and the person's browser",
                !implicit.isError && implicit.text == explicit.text && implicit.text.contains("m1-apple_events"), implicit.text)
    }
}

func nestedEditor(_ w: World) throws {
    w.reset()
    try w.needChrome()
    let web = try w.startWeb()
    w.openChrome()

    engines(w, ["devtools", "extension"]) { engine in
        let client = try w.client(engine)
        let page = Page(client: client, engine: engine)
        try w.page(client, engine, "n1-" + engine)
        try w.openEditor()

        w.part("\(engine): only the unfocused nested editor changes") {
            let before = web.values("n1-" + engine)
            let reply = try page.fill(try page.number("Nested editor"), "first")
            pause(1)
            let after = web.values("n1-" + engine)
            let others = ["first", "second", "custom"].allSatisfy { after[$0] == before[$0] }
            w.check("\(engine): only the unfocused nested editor changes",
                    after["nested"] == "first" && after["outer"]?.hasPrefix("outer text") == true && others,
                    "nested \(after["nested"] ?? "?"), outer \(after["outer"] ?? "?"); \(reply.text.prefix(120))")
        }
        w.part("\(engine): the same custom control takes a second fill") {
            let number = try page.number("Custom control")
            _ = try page.fill(number, "one")
            _ = try page.fill(number, "two")
            pause(1)
            let value = web.values("n1-" + engine)["custom"] ?? ""
            w.check("\(engine): the second fill replaces the first", value == "two", "custom \(value)")
        }
        w.part("\(engine): disabled and read-only keep their values") {
            let first = try page.fill(try page.number("Disabled field"), "changed")
            let second = try page.fill(try page.number("Read only field"), "changed")
            pause(1)
            let values = web.values("n1-" + engine)
            w.check("\(engine): a disabled control keeps its value", values["disabled"] == "locked",
                    "\(values["disabled"] ?? "?"); \(first.text.prefix(120))")
            w.check("\(engine): a read-only control keeps its value", values["readonly"] == "fixed",
                    "\(values["readonly"] ?? "?"); \(second.text.prefix(120))")
        }
        w.part("\(engine): an overlay stops the fill with advice") {
            try w.page(client, engine, "n2-" + engine, "&cover=first")
            let reply = try page.fill(try page.number("First name field"), "under cover")
            pause(1)
            let value = web.values("n2-" + engine)["first"] ?? ""
            w.check("\(engine): a covered field is not edited", value == "one" && reply.text.lowercased().contains("cover"),
                    "first \(value); \(reply.text.prefix(160))")
            let other = try page.fill(try page.number("Second name field"), "beside")
            pause(1)
            w.check("\(engine): the other similar field can be filled", web.values("n2-" + engine)["second"] == "beside", other.text)
        }
        if engine == "devtools" { _ = try client.call("browser", ["engine": engine, "action": "quit"]) }
    }
    w.part("apple_events: a covered field is not edited") {
        let client = try w.client("covered")
        let page = Page(client: client, engine: "apple_events")
        try w.page(client, "apple_events", "n3", "&cover=first")
        let reply = try page.fill(try page.number("First name field"), "under cover")
        pause(1)
        let value = web.values("n3")["first"] ?? ""
        let inputs = web.count("n3", "input", "first")
        w.check("apple_events: a covered field is not edited",
                reply.isError && value == "one" && inputs == 0 && reply.text.lowercased().contains("cover"),
                "first \(value), input events \(inputs); \(reply.text.prefix(160))")
    }
}

func typedInputs(_ w: World) throws {
    w.reset()
    try w.needChrome()
    let web = try w.startWeb()
    w.openChrome()

    engines(w, ["apple_events", "extension", "devtools"]) { engine in
        let client = try w.client(engine)
        let page = Page(client: client, engine: engine)
        let nonce = "t-" + engine
        try w.page(client, engine, nonce)
        func events(_ target: String) -> [String] {
            web.events(nonce).filter { $0["target"] as? String == target }.compactMap { $0["type"] as? String }
        }

        let date = try page.number("Date field")
        let wrong = try page.fill(date, "01/03/2026")
        pause(1)
        w.check("\(engine): a wrong date format gets advice and changes nothing",
                web.values(nonce)["date"] == "2026-01-01" && wrong.text.contains("YYYY-MM-DD") && events("date").isEmpty,
                "date \(web.values(nonce)["date"] ?? "?"), events \(events("date")); \(wrong.text.prefix(160))")
        // Setting the value in the page fires no beforeinput; inserted text does.
        let good = try page.fill(date, "2026-01-03")
        pause(1)
        let kinds = events("date")
        w.check("\(engine): a good date is set with input and change events",
                web.values(nonce)["date"] == "2026-01-03" && kinds.contains("input") && kinds.contains("change"),
                "date \(web.values(nonce)["date"] ?? "?"), events \(kinds); \(good.text.prefix(160))")
        w.check("\(engine): the date is not inserted as text", !kinds.contains("beforeinput"), "events \(kinds)")

        let range = try page.fill(try page.number("Range field"), "99")
        pause(1)
        let value = web.values(nonce)["range"] ?? ""
        w.check("\(engine): an above-maximum range is reported, not claimed",
                (value == "5" && range.isError) || (value == "10" && range.text.contains("10")), "range \(value); \(range.text.prefix(160))")
        let color = try page.fill(try page.number("Color field"), "#AABBCC")
        pause(1)
        w.check("\(engine): an uppercase color is read back", web.values(nonce)["color"] == "#aabbcc",
                "color \(web.values(nonce)["color"] ?? "?"); \(color.text.prefix(160))")
        if engine == "devtools" { _ = try client.call("browser", ["engine": engine, "action": "quit"]) }
    }
}
