import AppKit

// Steps 4 to 6 and 10, and the cases about held input and shutdown.

private let longText = String(repeating: "abcdefghij", count: 60)

private func act(_ app: String, _ actions: [JSON], _ extra: JSON = [:]) -> JSON {
    var arguments: JSON = ["app": app, "actions": actions]
    arguments.merge(extra) { $1 }
    return arguments
}
private func typing(_ text: String) -> JSON { ["type": "type_text", "text": text] }

/// Reads the app, puts the keyboard in its text field and opens a foreground chain.
private func beginChain(_ w: World, _ client: Client, _ app: String, _ text: String) throws -> String {
    w.setMode("foreground")
    try client.ok("get_app_state", ["app": app])
    let reply = try client.ok("act", act(app, [typing(text)], ["chain": "begin", "foreground": true]))
    guard let chain = reply.structured["chain"] as? String else { throw Failure("no chain in: \(short(reply.text))") }
    return chain
}

/// A quit in the middle of typing can fall between a key down and its key up. One quit misses that about
/// every other time, so this quits several times and stops at the first key that stays held.
private func quitWhileTyping(_ w: World, _ quit: () throws -> Bool) throws -> (ended: Bool, held: String) {
    var ended = true
    for trial in 1...5 {
        let client = try w.client("Q\(trial)")
        try client.ok("get_app_state", ["app": "KitX"])
        try w.command("KitX", "focus field")
        let mark = w.mark("KitX")
        let pending = client.send("act", act("KitX", [typing(longText)]))
        guard waitUntil(8, { w.count("KitX", "keyDown", since: mark) > 5 }) else { throw Failure("typing did not start") }
        ended = try quit() && ended
        ended = try pending.wait(20).isError && ended
        pause(0.5)
        let log = w.held("KitX", since: mark), system = w.systemHeld()
        if !log.isEmpty || !system.isEmpty {
            w.releaseLeftovers()
            return (ended, "quit \(trial): held in KitX log \(log), in the system \(system)")
        }
    }
    return (ended, "")
}

func overlappingClients(_ w: World) throws {
    w.reset()
    try w.start("KitX")
    try w.start("KitY")
    let a = try w.client("A"), b = try w.client("B"), c = try w.client("C")
    let saved = w.mode()
    w.check("the mode is recorded", saved.contains("input=auto"), saved)

    w.part("A and B select different controls by number") {
        let countNumber = try a.ok("get_app_state", ["app": "KitX"]).element("id=\"count\"")
        let behindNumber = try b.ok("get_app_state", ["app": "KitX"]).element("id=\"behind\"")
        try c.ok("get_app_state", ["app": "KitY"])
        let mark = w.mark("KitX")
        try a.ok("act", act("KitX", [["type": "click", "element": countNumber]]))
        try b.ok("act", act("KitX", [["type": "click", "element": behindNumber]]))
        pause(0.5)
        let actions = w.events("KitX", since: mark).filter { $0["event"] as? String == "action" }.compactMap { $0["id"] as? String }
        w.check("A and B select different controls by number", actions == ["count", "behind"], "actions \(actions)")
        let counted = w.events("KitX", since: mark).compactMap { $0["count"] as? Int }
        w.check("one click counts once", counted == [1], "count values \(counted)")
    }

    w.part("two writers reach only their own apps") {
        try w.command("KitX", "focus field")
        try w.command("KitY", "focus field")
        let markX = w.mark("KitX"), markY = w.mark("KitY")
        let chain = try beginChain(w, a, "KitX", "XXXX")
        w.setMode("background")
        let waiting = c.send("act", act("KitY", [typing("YYYY")], ["wait": 30]))
        pause(1.5)
        let held = waiting.reply == nil
        let read = try b.call("get_app_state", ["app": "KitX"], timeout: 10)
        w.check("a read is served while a writer waits", held && !read.isError, "writer waiting \(held); \(read.text.prefix(80))")
        w.part("simulator sessions answer while a writer waits") {
            let s = try w.simulatorClient("S")
            let sessions = try s.call("device", ["action": "sessions"])
            w.check("simulator sessions answer while a writer waits", !sessions.isError, sessions.text)
        }
        let status = w.tool(["--status", "--json"]).text
        let end = try a.call("act", ["app": "KitX", "chain": chain, "end": true])
        let wrote = try waiting.wait(30)
        pause(0.5)
        let x = w.typed("KitX", since: markX), y = w.typed("KitY", since: markY)
        w.check("two writers reach only their own apps", x == "XXXX" && y == "YYYY" && !end.isError && !wrote.isError,
                "X \(x), Y \(y), end: \(end.text), C: \(wrote.text.prefix(120)), status: \(status)")
        w.check("a later call reads the current mode", w.mode().contains("input=background"), w.mode())
        w.checkReleased("no input stays held", "KitX", since: markX)
        try w.activate("KitX")
        try w.command("KitX", "focus field")
        let markKey = w.mark("KitX")
        try w.key("a")
        pause(0.5)
        w.check("the person's next key is not shifted", w.typed("KitX", since: markKey) == "a", "typed \(w.typed("KitX", since: markKey))")
    }
}

func interruption(_ w: World) throws {
    w.reset()
    try w.start("KitX")
    try w.start("KitY")
    try w.openEditor()

    w.part("the simulator wait outlives the end of a Mac chain") {
        try w.need(w.config.gesturectl != nil, "needs gesturectl (--gesturectl)")
        try w.need(false, "needs a simulator list; the guest has no Xcode")
    }

    w.part("an untagged key by the person stops the chain") {
        let a = try w.client("A")
        try w.command("KitX", "focus field")
        let chain = try beginChain(w, a, "KitX", "s")
        let mark = w.mark("KitX")
        let pending = a.send("act", act("KitX", [typing(longText)], ["chain": chain]))
        waitUntil(8) { w.count("KitX", "keyDown", since: mark) > 5 }
        try w.key("Escape")
        let reply = try pending.wait(30)
        let count = w.typed("KitX", since: mark).filter { $0.isLetter }.count
        w.check("an untagged key by the person stops the chain",
                reply.isError && reply.text.contains("user") && count < longText.count, "\(count) of \(longText.count) typed; \(reply.text.prefix(160))")
        w.checkReleased("nothing stays held after the person's key", "KitX", since: mark)
    }

    w.part("a killed client stops typing") {
        let a = try w.client("B")
        try w.activate("KitX")
        try w.command("KitX", "focus field")
        let chain = try beginChain(w, a, "KitX", "s")
        let mark = w.mark("KitX")
        _ = a.send("act", act("KitX", [typing(longText)], ["chain": chain]))
        guard waitUntil(8, { w.count("KitX", "keyDown", since: mark) > 5 }) else { throw Failure("typing did not start") }
        a.killNow()
        pause(2)
        let first = w.count("KitX", "keyDown", since: mark)
        pause(1.5)
        let second = w.count("KitX", "keyDown", since: mark)
        w.check("a killed client stops typing", first == second && second < longText.count, "key downs \(first) then \(second)")
        w.checkReleased("nothing stays held after the client died", "KitX", since: mark)
        let next = try w.client("C")
        try next.ok("get_app_state", ["app": "KitX"])
        let later = try next.call("act", act("KitX", [typing("ok")]))
        w.check("the next client can act", !later.isError, later.text)
    }

    func chainFromEditor(_ name: String) throws -> (Client, String) {
        run("/usr/bin/open", ["-a", "TextEdit"])
        guard waitUntil(5, { w.front() == "TextEdit" }) else { throw Failure("TextEdit is not in front, \(w.front()) is") }
        try w.command("KitX", "focus field")
        let client = try w.client(name)
        return (client, try beginChain(w, client, "KitX", "q"))
    }

    w.part("ending a chain returns to the window before it") {
        let (client, chain) = try chainFromEditor("D")
        let during = w.front()
        let end = try client.call("act", ["app": "KitX", "chain": chain, "end": true])
        let back = waitUntil(3) { w.front() == "TextEdit" }
        w.check("ending a chain returns to the window before it", during == "KitX" && back, "during \(during), after \(w.front()); \(end.text)")
    }

    w.part("a closed target window stops the chain") {
        let (client, chain) = try chainFromEditor("E")
        try w.command("KitX", "close")
        defer { try? w.command("KitX", "show") }
        let mark = w.mark("KitX")
        let reply = try client.call("act", act("KitX", [typing("zz")], ["chain": chain]))
        w.check("a closed target window stops the chain", reply.isError && !w.typed("KitX", since: mark).contains("z"), reply.text)
    }

    w.part("a deliberate switch is not undone") {
        let (client, chain) = try chainFromEditor("F")
        try w.command("KitY", "show")
        guard let window = windowFrame(w, "KitY") else { throw Failure("no frame for KitY") }
        try w.click(CGPoint(x: window.maxX - 40, y: window.minY + 12))
        guard waitUntil(5, { w.front() == "KitY" }) else { throw Failure("the click did not bring KitY to the front") }
        let end = try client.call("act", ["app": "KitX", "chain": chain, "end": true])
        pause(1)
        w.check("a deliberate switch is not undone", w.front() == "KitY", "front \(w.front()); \(end.text)")
    }
}

func lifecycle(_ w: World) throws {
    w.reset()
    try w.start("KitX")

    w.part("quit-daemon drains a long script") {
        let result = try quitWhileTyping(w) {
            w.tool(["--quit-daemon"])
            // In a candidate only the Mac sessions drain: the app must stay.
            if w.config.app != nil {
                pause(2)
                return w.servicePID() != nil
            }
            let gone = waitUntil(6) { w.daemonPID() == nil }
            return gone && w.tool(["--status", "--json"]).text.contains("\"running\":false")
        }
        w.check("quit-daemon drains a long script", result.ended, "each quit ends the call; the daemon stops, or the app stays")
        w.check("nothing stays held after quit-daemon", result.held.isEmpty, result.held.isEmpty ? "5 quits" : result.held)
        let b = try w.client("B")
        let next = try b.call("get_app_state", ["app": "KitX"])
        w.check("a new call works after the quit", !next.isError, next.text)
    }

    w.part("only Mac sessions drain") {
        _ = try w.needApp()
        let s = try w.simulatorClient("S")
        try s.ok("device", ["action": "sessions"])
        w.tool(["--quit-daemon"])
        pause(2)
        let after = try s.call("device", ["action": "sessions"])
        w.check("only Mac sessions drain", !after.isError, after.text)
    }

    for (label, number) in [("SIGHUP", SIGHUP), ("SIGTERM", SIGTERM), ("SIGINT", SIGINT)] {
        w.part("\(label) ends the process once within 6 s") {
            let client = try w.client(label)
            try client.ok("get_app_state", ["app": "KitX"])
            guard let pid = w.servicePID() else { throw Failure("no service process") }
            kill(pid, number)
            let gone = waitUntil(6) { !alive(pid) }
            pause(2)
            let again = w.servicePID()
            w.check("\(label) ends the process once within 6 s", gone && again == nil, "pid \(pid) gone \(gone), restarted as \(again ?? 0)")
        }
    }

    w.notRun("logout ends the product and releases input",
             "a logout ends the driver too; with the app, log out by hand and read the fixture log (see README)")
    w.part("an update restart leaves one replacement") {
        _ = try w.needApp()
        try w.need(false, "needs a second build with a newer version")
    }
}

/// SIGTERM, SIGINT and SIGHUP arrive while the product holds a button, then while it types.
func signalsWithHeldInput(_ w: World) throws {
    w.reset()
    try w.start("KitX")
    for (label, number) in [("SIGTERM", SIGTERM), ("SIGINT", SIGINT), ("SIGHUP", SIGHUP)] {
        w.part("\(label) during a drag releases the button") {
            let client = try w.client(label)
            try w.activate("KitX")
            try w.command("KitX", "focus field")  // The fixture logs its frames with a command.
            let state = try client.ok("get_app_state", ["app": "KitX", "screenshot": true])
            guard let scale = imageScale(w, "KitX", state), let window = windowFrame(w, "KitX"),
                  let row = (w.events("KitX").last { $0["frames"] != nil }?["frames"] as? [String: [Int]])?["count"] else {
                throw Failure("no screenshot or no frames: \(short(state.text))")
            }
            // The drag starts on the counter label: mac-cu 3.3.0 refuses a point on the bare window.
            let y = Int((CGFloat(row[1] + row[3] / 2) - window.minY) * scale)
            let drag: JSON = ["type": "drag", "x": Int(200 * scale), "y": y, "to_x": Int(440 * scale), "to_y": y]
            guard let pid = w.servicePID() else { throw Failure("no service process") }
            let mark = w.mark("KitX")
            w.setMode("foreground")
            let pending = client.send("act", act("KitX", Array(repeating: drag, count: 30), ["chain": "begin", "foreground": true]))
            var held = false
            let end = Date().addingTimeInterval(10)
            while !held, Date() < end {
                held = w.count("KitX", "mouseDown", since: mark) > w.count("KitX", "mouseUp", since: mark)
                    && w.count("KitX", "mouseDown", since: mark) > 2
                usleep(2_000)
            }
            kill(pid, number)
            guard held else { throw Failure("the button was never seen down; \(pending.reply?.text ?? "no reply")") }
            let gone = waitUntil(6) { !alive(pid) }
            w.check("\(label) ends the process during a drag", gone, "pid \(pid)")
            w.checkReleased("\(label) during a drag releases the button", "KitX", since: mark)
        }
        w.part("\(label) during typing releases every key") {
            let client = try w.client(label + "-keys")
            try w.activate("KitX")
            try w.command("KitX", "focus field")
            let chain = try beginChain(w, client, "KitX", "s")
            guard let pid = w.servicePID() else { throw Failure("no service process") }
            let mark = w.mark("KitX")
            _ = client.send("act", act("KitX", [typing(longText)], ["chain": chain]))
            guard waitUntil(8, { w.count("KitX", "keyDown", since: mark) > 8 }) else { throw Failure("typing did not start") }
            kill(pid, number)
            let gone = waitUntil(6) { !alive(pid) }
            w.check("\(label) ends the process during typing", gone, "pid \(pid)")
            w.checkReleased("\(label) during typing releases every key", "KitX", since: mark)
        }
    }
}

func secondQuit(_ w: World) throws {
    w.reset()
    try w.start("KitX")
    let reports = NSHomeDirectory() + "/Library/Logs/DiagnosticReports"
    func crashes() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: reports)) ?? [])
            .filter { $0.hasPrefix("mac-cu") || $0.hasPrefix("GestureHub") }
    }
    let before = crashes()
    let result = try quitWhileTyping(w) {
        let quits = (0..<2).map { _ -> Process in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: w.config.tool)
            process.arguments = ["--quit-daemon"]
            try? process.run()
            return process
        }
        let both = waitUntil(10) { quits.allSatisfy { !$0.isRunning } }
        return both && waitUntil(6) { w.daemonPID() == nil }
    }
    pause(3)
    let appStays = w.config.app == nil || w.servicePID() != nil
    w.check("a second quit while sessions end does no harm",
            result.ended && crashes() == before && w.daemonPID() == nil && appStays,
            "new crash reports \(Set(crashes()).subtracting(before))")
    w.check("nothing stays held after two quits", result.held.isEmpty, result.held.isEmpty ? "5 pairs of quits" : result.held)
    let b = try w.client("B")
    let next = try b.call("get_app_state", ["app": "KitX"])
    w.check("a new call works afterwards", !next.isError, next.text)
}

func delayedPress(_ w: World) throws {
    w.reset()
    try w.start("KitX")
    try w.command("KitX", "delay on")
    let a = try w.client("A")
    let number = try a.ok("get_app_state", ["app": "KitX"]).element("id=\"count\"")
    let mark = w.mark("KitX")
    let reply = try a.call("act", act("KitX", [["type": "click", "element": number]]), timeout: 45)
    pause(8)
    let increments = w.events("KitX", since: mark).filter { $0["event"] as? String == "action" }.compactMap { $0["count"] as? Int }
    let attempts = w.count("KitX", "ax", since: mark), mouse = w.count("KitX", "mouseDown", since: mark)
    w.check("a delayed AXPress counts once", increments == [1], "count values \(increments)")
    w.check("there is one AX attempt", attempts == 1, "attempts \(attempts)")
    w.check("there is no mouse fallback", mouse == 0, "mouse downs \(mouse)")
    w.check("the reply says sent or uncertain", ["sent", "uncertain", "unverifiable"].contains(reply.effect),
            "effect \(reply.effect); \(reply.text.prefix(160))")
}
