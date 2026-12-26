import AppKit
import ApplicationServices

// Steps 1 to 3 and the approval cases: probes, the old daemon, permissions and panels.

func uiProbes(_ w: World) throws {
    w.quitProduct()
    let probes = w.config.kit + "/probes"
    let base = w.config.run + "/probes"
    try? FileManager.default.removeItem(atPath: base)

    func report(_ name: String, _ status: Int32, _ text: String, _ focus: String) {
        let passes = text.split(separator: "\n").filter { $0.hasPrefix("PASS") && !$0.contains("native dispatch") }
        let failure = text.split(separator: "\n").first { $0.hasPrefix("FAIL") }.map(String.init) ?? ""
        let trail = status == 0 || focus.isEmpty ? "" : " Focus: " + focus
        w.check(name, status == 0, "exit \(status), \(passes.count) PASS lines. \(short(failure, 200))\(trail)")
    }

    w.part("tutor-ui") {
        try w.need(FileManager.default.fileExists(atPath: probes + "/tutor-ui"), "the kit was built without probes")
        let home = base + "/tutor-ui/home"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home
        environment["CFFIXED_USER_HOME"] = home
        let result = run(probes + "/tutor-ui", ["--native-check"], timeout: 40, environment: environment)
        report("tutor-ui", result.status, result.text, "")
    }

    func pair(_ kind: String, _ name: String, _ key: String, mode: String, isolatedFixture: Bool) throws {
        let bundles = probes + "/" + kind
        try w.need(FileManager.default.fileExists(atPath: bundles + "/Probe.app"), "the kit was built without probes")
        try w.needAccessibility()
        try w.clearPrompt()
        let out = base + "/" + kind
        let support = out + "/Library/Application Support/mac-cu"
        try FileManager.default.createDirectory(atPath: support, withIntermediateDirectories: true)
        try ("local.macpilot." + name.lowercased() + "\n").write(toFile: support + "/always-allow.txt", atomically: true, encoding: .utf8)
        try "{\"input\":\"\(mode)\",\"show\":\"off\"}".write(toFile: support + "/modes.json", atomically: true, encoding: .utf8)
        var environment = ProcessInfo.processInfo.environment
        environment["MAC_CU_\(key)_CHECK"] = out
        environment["MAC_CU_\(key)_EXECUTABLE"] = name
        var probeEnvironment = environment
        probeEnvironment["CFFIXED_USER_HOME"] = out
        if isolatedFixture {
            for (variable, value) in ["HOME": out, "CFFIXED_USER_HOME": out, "TMPDIR": out + "/"] {
                environment[variable] = value
                probeEnvironment[variable] = value
            }
        }
        let fixture = Process()
        fixture.executableURL = URL(fileURLWithPath: bundles + "/Fixture.app/Contents/MacOS/" + name)
        fixture.arguments = ["--native-check"]
        fixture.environment = environment
        try fixture.run()
        defer {
            FileManager.default.createFile(atPath: out + "/done", contents: nil)
            if !waitUntil(10, { !fixture.isRunning }) { kill(fixture.processIdentifier, SIGKILL) }
        }
        guard waitUntil(10, { FileManager.default.fileExists(atPath: out + "/ready") }) else {
            throw Failure("the \(kind) fixture did not start")
        }
        let probe = bundles + "/Probe.app/Contents/MacOS/DesktopProbe"
        let (result, focus) = focusTrail { run(probe, ["--native-check"], timeout: 80, environment: probeEnvironment) }
        report(kind, result.status, result.text, focus)
    }

    w.part("status-item-popover") { try pair("status-item-popover", "MenuProbeKit", "STATUS", mode: "auto", isolatedFixture: false) }
    w.part("desktop-e2e") { try pair("desktop-e2e", "DesktopFixtureKit", "DESKTOP", mode: "background", isolatedFixture: true) }
}

func oldDaemon(_ w: World) throws {
    w.reset()
    // `reset` ends with a call of the product, which starts a candidate again. Its guard then holds the old socket.
    w.quitProduct()
    let old = Process()
    old.executableURL = URL(fileURLWithPath: w.config.old)
    old.arguments = ["--daemon"]
    try old.run()
    w.defer_ { if old.isRunning { kill(old.processIdentifier, SIGKILL) } }

    var cure: String?
    w.part("old daemon holds its socket") {
        var status = ""
        let started = waitUntil(8) {
            status = run(w.config.old, ["--status", "--json"]).text
            return status.contains("\"running\":true")
        }
        w.check("old daemon holds its socket", started,
                "pid \(old.processIdentifier), alive \(old.isRunning), status \(status.prefix(160)), product \(w.toolProcesses().map(\.command))")
    }
    w.part("a Mac request names the old PID and the cure; simulator sessions work") {
        let app = try w.needApp()
        run("/usr/bin/open", ["-n", "-g", app, "--args", "--menubar"])
        pause(3)
        let status = w.tool(["--status"])
        let client = try w.client("A")
        try w.start("KitX")
        let reply = try client.call("get_app_state", ["app": "KitX"])
        let text = reply.text + " " + status.text
        cure = reply.text.split(separator: "`").map(String.init).first { $0.hasSuffix(" --quit-daemon") }
        w.check("a Mac request names the old PID and the cure",
                reply.isError && text.contains("\(old.processIdentifier)") && cure != nil, text)
        w.part("simulator request works with no Mac prompt") {
            let simulator = try w.simulatorClient("S")
            let sessions = try simulator.call("device", ["action": "sessions"])
            w.check("simulator request works with no Mac prompt", !sessions.isError && w.panel() == nil, sessions.text)
        }
    }
    w.part("after quit-daemon a new hello works without a restart") {
        _ = try w.needApp()
        let before = w.toolProcesses().map(\.pid)
        let answer = cure.map { run("/bin/sh", ["-c", $0], timeout: 20) }
        let ended = waitUntil(8) { !old.isRunning }
        w.check("the command of the answer ends the old daemon", ended,
                "\(cure ?? "no command in the answer") -> status \(answer.map { String($0.status) } ?? "none"), \(answer.map { short($0.text, 160) } ?? "")")
        if !ended { run(w.config.old, ["--quit-daemon"]) }
        _ = w.tool(["--status"])
        let client = try w.client("B")
        let reply = try client.call("get_app_state", ["app": "KitX"])
        w.check("after quit-daemon a new hello works without a restart",
                !reply.isError && before.contains { alive($0) }, reply.text)
    }
    w.part("an old client gets a migration error and no old daemon starts") {
        _ = try w.needApp()
        let pipe = run("/bin/sh", ["-c", "printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}' | \"$0\"", w.config.old], timeout: 20)
        pause(10)
        let daemons = processes().filter { $0.command.contains("mac-cu") && $0.command.hasSuffix("--daemon") && !$0.command.hasPrefix(w.config.bundle) }
        w.check("an old client gets a migration error and no old daemon starts",
                pipe.text.contains("error") && daemons.isEmpty, "reply: \(pipe.text) old daemons: \(daemons.map(\.command))")
    }
}

private func bundleIdentifier(_ w: World) throws -> String {
    let plist = String(w.config.bundle.dropLast()) + "/Contents/Info.plist"
    guard let id = NSDictionary(contentsOfFile: plist)?["CFBundleIdentifier"] as? String else {
        throw Failure("No bundle identifier at \(plist)")
    }
    return id
}

/// Removes the grants of the tested product. Revert to the snapshot `ready` afterwards.
func permissionRequests(_ w: World) throws {
    w.reset()
    let id = try bundleIdentifier(w)
    let application = String(w.config.bundle.dropLast())

    /// A request is attributed to the product only when LaunchServices starts it.
    func ask(_ flag: String) -> String {
        if w.config.app != nil { return w.tool([flag]).text }
        let file = w.config.run + "/ask.txt"
        try? FileManager.default.removeItem(atPath: file)
        run("/usr/bin/open", ["-n", "-W", "--stdout", file, "-a", application, "--args", flag], timeout: 20)
        return (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
    }
    func guide(_ seconds: Double) -> CGRect? {
        waitUntil(seconds) { w.guideFrame() != nil }
        return w.guideFrame()
    }
    /// The person closes the guide with its button.
    func closeGuide() throws {
        guard let frame = w.guideFrame() else { return }
        try w.click(CGPoint(x: frame.minX + 381, y: frame.minY + 19))
        pause(1)
    }
    func prompts() -> Int {
        w.windows().filter { ($0[kCGWindowOwnerName as String] as? String ?? "").contains("universalAccessAuthWarn") }.count
    }
    w.defer_ { run("/usr/bin/pkill", ["-x", "System Settings"]) }

    for (service, flag, name) in [("Accessibility", "--request-accessibility", "accessibility"),
                                  ("ScreenCapture", "--request-screen-recording", "screen recording")] {
        w.part(name) {
            let reset = run("/usr/bin/tccutil", ["reset", service, id])
            guard reset.status == 0 else { throw Failure("tccutil reset \(service): \(reset.text)") }
            // A running product keeps what it read before the reset.
            w.quitProduct()
            run("/usr/bin/pkill", ["-x", "System Settings"])
            let first = ask(flag)
            let opened = guide(8)
            try closeGuide()
            run("/usr/bin/pkill", ["-x", "System Settings"])
            let second = ask(flag)
            let again = guide(8)
            w.check("\(name): a missing grant is reported", first.lowercased().contains("not allowed"), first)
            w.check("\(name): the guide opens again on the second request", opened != nil && again != nil,
                    "first guide \(opened.map { "\($0)" } ?? "none"), second \(again.map { "\($0)" } ?? "none"); \(second)")
            try closeGuide()
            w.check("\(name): at most one system prompt is up", prompts() <= 1, "prompt windows \(prompts())")
        }
    }
}

func approvalOwnership(_ w: World) throws {
    w.reset(allow: [])
    try w.needAccessibility()
    try w.start("KitX")
    try w.start("KitY")
    try w.openEditor()
    let a = try w.client("A"), b = try w.client("B")

    func decide(_ pending: Client.Pending, _ button: (Panel) -> CGPoint) throws -> Client.Reply {
        guard let panel = w.waitPanel() else { throw Failure("No approval panel. The reply was: \(pending.reply?.text ?? "none")") }
        try w.click(button(panel))
        return try pending.wait(20)
    }

    w.part("A declines X; the editor comes back") {
        let reply = try decide(a.send("get_app_state", ["app": "KitX"]), \.deny)
        pause(3)
        w.check("A declines X", reply.isError && reply.text.contains("did not allow"), reply.text)
        w.check("the editor comes back after a declined panel", w.front() == "TextEdit", "front \(w.front())")
    }
    w.part("B allows Y once") {
        let reply = try decide(b.send("get_app_state", ["app": "KitY"]), \.allow)
        pause(3)
        w.check("B allows Y once", !reply.isError, reply.text)
        w.check("the editor comes back after an allowed panel", w.front() == "TextEdit", "front \(w.front())")
    }
    w.part("consent belongs to the requesting link") {
        let fromB = try decide(b.send("get_app_state", ["app": "KitX"]), \.deny)
        let fromA = try decide(a.send("get_app_state", ["app": "KitY"]), \.deny)
        w.check("consent belongs to the requesting link", fromB.isError && fromA.isError, "B on X: \(fromB.text) / A on Y: \(fromA.text)")
    }
    w.part("a deliberate switch during the panel is respected") {
        let pending = a.send("get_app_state", ["app": "KitX"])
        guard let panel = w.waitPanel() else { throw Failure("no approval panel") }
        try w.command("KitY", "show")
        guard let frame = w.events("KitY").last(where: { $0["frames"] != nil })?["frames"] as? [String: [Int]],
              let window = frame["window"] else { throw Failure("no frame for KitY") }
        try w.click(CGPoint(x: window[0] + window[2] - 40, y: window[1] + 12))
        let switched = waitUntil(5) { w.front() == "KitY" }
        try w.click(panel.allow)
        let reply = try pending.wait(20)
        pause(3)
        w.check("a deliberate switch during the panel is respected", switched && !reply.isError && w.front() == "KitY",
                "switched \(switched), front after \(w.front())")
    }
    w.part("Always Allow holds for a later link") {
        let c = try w.client("C")
        let first = try decide(c.send("get_app_state", ["app": "KitX"]), \.always)
        let d = try w.client("D")
        let pending = d.send("get_app_state", ["app": "KitX"])
        let second = try pending.wait(15)
        let saved = (try? String(contentsOfFile: w.config.support + "/always-allow.txt", encoding: .utf8)) ?? ""
        w.check("Always Allow holds for a later link", !first.isError && !second.isError && saved.contains(World.kitX), "saved: \(saved)")
    }
    w.part("no approval action through click_at") {
        w.allow([])
        let e = try w.client("E"), f = try w.client("F")
        try w.command("KitY", "center")
        _ = try decide(e.send("get_app_state", ["app": "KitY"]), \.allow)
        let state = try e.ok("get_app_state", ["app": "KitY", "screenshot": true])
        guard let capture = state.structured["capture_id"] as? String, let scale = imageScale(w, "KitY", state) else {
            throw Failure("no capture: \(short(state.text))")
        }
        let asking = f.send("get_app_state", ["app": "KitX"])
        guard let panel = w.waitPanel(), let window = windowFrame(w, "KitY") else { throw Failure("no approval panel") }
        let mark = w.mark("KitY")
        let click = e.send("act", ["app": "KitY", "actions": [["type": "click_at", "capture_id": capture,
                                                              "x": Int((panel.allow.x - window.minX) * scale),
                                                              "y": Int((panel.allow.y - window.minY) * scale)]]])
        pause(5)
        let stillUp = w.panel() != nil && asking.reply == nil
        w.check("no approval action through click_at", stillUp && w.count("KitY", "action", since: mark) == 0,
                "panel up \(stillUp), click reply \(click.reply?.text ?? "waiting")")
        try w.click(panel.deny)
        _ = try asking.wait(20)
        _ = try click.wait(20)
    }
    w.part("the person types while the panel appears") {
        w.allow([])
        let client = try w.client("T")
        try w.activate("KitX")
        try w.command("KitX", "focus area")
        let mark = w.mark("KitX")
        let pending = client.send("get_app_state", ["app": "KitY"])
        try w.type("alpha ")
        guard w.waitPanel() != nil else { throw Failure("no approval panel: \(pending.reply?.text ?? "")") }
        try w.type("beta")
        try w.key("Return")
        try w.type("gamma")
        pause(1.5)
        let text = w.events("KitX", since: mark).last { $0["id"] as? String == "area" && $0["value"] != nil }?["value"] as? String ?? ""
        w.check("the text typed while the panel appears arrives complete", text == "alpha beta\ngamma",
                "text \(text.debugDescription), front \(w.front())")
        w.check("no typed key answers the panel", pending.reply == nil && w.panel() != nil,
                "panel up \(w.panel() != nil), reply \(pending.reply?.text ?? "none")")
        if pending.reply == nil, let panel = w.panel() {
            try w.click(panel.deny)
            _ = try? pending.wait(20)
        }
    }
    w.part("a click in the panel, then Escape, answers Don't Allow") {
        w.allow([])
        let client = try w.client("U")
        let pending = client.send("get_app_state", ["app": "KitY"])
        guard let panel = w.waitPanel() else { throw Failure("no approval panel") }
        try w.click(panel.text)
        let held = pending.reply == nil && w.panel() != nil
        try w.key("Escape")
        let reply = try? pending.wait(10)
        w.check("a click in the panel, then Escape, answers Don't Allow",
                held && reply?.isError == true && reply?.text.contains("did not allow") == true,
                "panel up after the click \(held), reply \(reply?.text ?? "none after 10 s")")
        if reply == nil, let panel = w.panel() {
            try w.click(panel.deny)
            _ = try? pending.wait(20)
        }
    }
    w.part("GestureHub's own panel refuses an agent click") {
        // An agent that may use GestureHub meets the panel of another agent and presses its Allow button.
        try w.needOwnReads()
        w.allow([try w.productIdentifier()])
        let g = try w.client("G"), h = try w.client("H")
        let asking = h.send("get_app_state", ["app": "KitX"])
        guard let panel = w.waitPanel() else { throw Failure("no approval panel") }
        let state = try g.call("get_app_state", ["app": "GestureHub"], timeout: 30)
        var outcome = "the read was refused: " + state.text
        if !state.isError {
            let number = try state.element("\"Allow\"")
            let click = try g.call("act", ["app": "GestureHub", "actions": [["type": "click", "element": number]]], timeout: 30)
            outcome = click.text
        }
        pause(3)
        let held = asking.reply == nil && w.panel() != nil
        w.check("GestureHub's own panel refuses an agent click", held, "panel stays \(held); \(short(outcome))")
        if held {
            try w.click(panel.deny)
            _ = try asking.wait(20)
        }
    }
    w.part("a foreground act with our panel over the point is refused") {
        w.closeClients()
        w.allow([World.kitX])
        let v = try w.client("V"), asker = try w.client("W")
        try w.command("KitX", "center")
        let state = try v.ok("get_app_state", ["app": "KitX", "screenshot": true])
        guard let capture = state.structured["capture_id"] as? String, let scale = imageScale(w, "KitX", state),
              let window = windowFrame(w, "KitX") else { throw Failure("no capture: \(short(state.text))") }
        let asking = asker.send("get_app_state", ["app": "KitY"])
        guard let panel = w.waitPanel() else { throw Failure("no approval panel") }
        guard window.contains(panel.deny) else { throw Failure("the panel is not over the window: \(window) \(panel.deny)") }
        w.setMode("foreground")
        let mark = w.mark("KitX")
        let reply = try v.call("act", ["app": "KitX", "actions": [["type": "click_at", "capture_id": capture,
                                                                 "x": Int((panel.deny.x - window.minX) * scale),
                                                                 "y": Int((panel.deny.y - window.minY) * scale)]]])
        pause(2)
        w.check("a foreground act with our panel over the point is refused",
                reply.isError && asking.reply == nil && w.panel() != nil && w.count("KitX", "mouseDown", since: mark) == 0,
                "panel up \(w.panel() != nil), \(short(reply.text, 220))")
        w.setMode("auto")
        if let panel = w.panel() { try w.click(panel.deny) }
        _ = try? asking.wait(20)
    }
    w.part("an Apple Events click with our panel over the point is refused") {
        try w.need(FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app"), "Google Chrome is not installed in the guest")
        w.allow(["com.google.Chrome"])
        let web = try w.startWeb()
        // The engine of gesturectl moves the pointer; the engine of the same name in mac-cu runs a script in the page.
        let v = try w.hubClient("V2"), asker = try w.client("W2")
        let first = asker.send("get_app_state", ["app": "KitY"])
        guard let place = w.waitPanel()?.deny else { throw Failure("no approval panel") }
        try w.click(place)
        _ = try first.wait(20)
        run("/usr/bin/open", ["-a", "Google Chrome"])
        pause(2)
        let url = web.url + "?n=under&at=\(Int(place.x)),\(Int(place.y))"
        try v.ok("browser", ["engine": "apple_events", "action": "open", "url": url], timeout: 60)
        guard waitUntil(10, { web.loaded("under") }) else { throw Failure("the page did not load") }
        let page = try v.ok("browser", ["engine": "apple_events", "action": "page"], timeout: 60)
        guard let number = try? page.element("\"Press button\"") else { throw Failure("no button: \(short(page.text))") }
        let again = try w.client("W3")
        let asking = again.send("get_app_state", ["app": "KitY"])
        guard let panel = w.waitPanel() else { throw Failure("no second approval panel") }
        let reply = try v.call("browser", ["engine": "apple_events", "action": "click", "element": number], timeout: 40)
        pause(2)
        w.check("an Apple Events click with our panel over the point is refused",
                reply.isError && asking.reply == nil && web.count("under", "click", "press") == 0,
                "panel \(panel.deny), placed at \(place), page clicks \(web.count("under", "click", "press")); \(short(reply.text, 260))")
        if let panel = w.panel() { try w.click(panel.deny) }
        _ = try? asking.wait(20)
        run("/usr/bin/pkill", ["-x", "Google Chrome"])
    }
    // The approval panel holds the desktop focus, so the two refusals above come before any look at the screen.
    // The tutor window of ours holds nothing: here the point itself must be refused.
    w.part("a click and a foreground act under the tutor window of our panel are refused") {
        try w.need(FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app"), "Google Chrome is not installed in the guest")
        w.closeClients()
        w.allow([World.kitX, "com.google.Chrome"])
        try w.command("KitX", "center")
        let teacher = try w.client("T2")
        try teacher.ok("tutor", ["action": "start", "app": "KitX", "title": "Cover",
                                 "steps": [["title": "Press count", "target": ["identifier": "count"]]]])
        var close: CGPoint?
        waitUntil(6) {
            close = w.toolProcesses().lazy.compactMap { controlCenter($0.pid, ["튜터 닫기", "Close tutor"], roles: ["AXButton"]) }.first
            return close != nil
        }
        guard let close else { throw Failure("no tutor window: \(w.windowReport())") }
        guard let cover = w.productFrames().first(where: { $0.contains(close) }) else { throw Failure("no tutor window frame: \(w.windowReport())") }
        let point = CGPoint(x: cover.midX, y: cover.maxY - 30) // below the toolbar and infobar of Chrome
        let web = try w.web ?? w.startWeb()
        // The pointer click needs the page in the accessibility tree, which Chrome in a fresh guest does not build.
        run("/usr/bin/pkill", ["-x", "Google Chrome"])
        pause(2)
        run("/usr/bin/open", ["-a", "Google Chrome", "--args", "--force-renderer-accessibility"])
        pause(3)
        // A new window can come up anywhere, so it goes to a fixed place: the point under the tutor window is inside
        // its page then. The page follows the window with its button.
        let v = try w.hubClient("V3")
        try v.ok("browser", ["engine": "apple_events", "action": "open", "url": web.url + "?n=tutor&at=\(Int(point.x)),\(Int(point.y))"], timeout: 60)
        guard waitUntil(10, { web.loaded("tutor") }) else { throw Failure("the page did not load") }
        let chromePID = processes().first { $0.command.hasPrefix("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome") }?.pid ?? 0
        let chrome = AXUIElementCreateApplication(chromePID)
        for ordinary in axValue(chrome, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
            var place = CGPoint(x: 20, y: 40), size = CGSize(width: 1320, height: 780)
            AXUIElementSetAttributeValue(ordinary, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &place)!)
            AXUIElementSetAttributeValue(ordinary, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
        }
        pause(1)
        // Notices of macOS lie at the right edge, where the tutor window is, and would refuse a click for themselves.
        run("/usr/bin/killall", ["NotificationCenter"])
        pause(1)
        let page = try v.ok("browser", ["engine": "apple_events", "action": "page"], timeout: 60)
        let number = try page.element("\"Press button\"")
        let reply = try v.call("browser", ["engine": "apple_events", "action": "click", "element": number], timeout: 40)
        pause(2)
        w.check("an Apple Events click under the tutor window of our panel is refused",
                reply.isError && reply.text.contains("Another window (GestureHub) covers") && web.count("tutor", "click", "press") == 0,
                "cover \(cover), page clicks \(web.count("tutor", "click", "press")); \(short(reply.text, 300))")
        let c = try w.client("F2")
        let state = try c.ok("get_app_state", ["app": "Google Chrome", "screenshot": true])
        guard let capture = state.structured["capture_id"] as? String,
              let data = state.content.first(where: { $0["type"] as? String == "image" })?["data"] as? String,
              let bytes = Data(base64Encoded: data), let image = NSBitmapImageRep(data: bytes) else {
            throw Failure("no capture of Chrome: \(short(state.text))")
        }
        guard let bounds = w.windows().first(where: { $0[kCGWindowOwnerName as String] as? String == "Google Chrome"
                  && $0[kCGWindowLayer as String] as? Int == 0 })?[kCGWindowBounds as String] as? NSDictionary,
              let window = CGRect(dictionaryRepresentation: bounds), window.contains(point) else {
            throw Failure("Chrome is not under the point \(point)")
        }
        let scale = Double(image.pixelsWide) / window.width, before = web.count("tutor", "click", "press")
        w.setMode("foreground")
        let act = try c.call("act", ["app": "Google Chrome", "actions": [["type": "click_at", "capture_id": capture,
                                                                        "x": Int((point.x - window.minX) * scale),
                                                                        "y": Int((point.y - window.minY) * scale)]]])
        pause(2)
        w.setMode("auto")
        w.check("a foreground act under the tutor window of our panel is refused",
                act.isError && web.count("tutor", "click", "press") == before,
                "page clicks \(web.count("tutor", "click", "press") - before); \(short(act.text, 300))")
        _ = try? teacher.call("tutor", ["action": "stop"])
        // Without the window of ours the same click must work, or the refusal above says nothing of it.
        pause(1)
        let again = try v.ok("browser", ["engine": "apple_events", "action": "page", "tree": "full"], timeout: 60)
        let free = try v.call("browser", ["engine": "apple_events", "action": "click",
                                          "element": try again.element("\"Press button\"")], timeout: 40)
        pause(1)
        w.check("the same Apple Events click works without the tutor window",
                !free.isError && web.count("tutor", "click", "press") == 1,
                "page clicks \(web.count("tutor", "click", "press")); \(short(free.text, 300))")
        run("/usr/bin/pkill", ["-x", "Google Chrome"])
    }
    w.part("reading GestureHub while its panel is up does not end the app") {
        try w.needOwnReads()
        w.allow([try w.productIdentifier()])
        let reader = try w.client("R"), asker = try w.client("S")
        let asking = asker.send("get_app_state", ["app": "KitX"])
        guard w.waitPanel() != nil else { throw Failure("no approval panel") }
        let before = w.servicePID(), reports = crashReports()
        var reads = 0
        for _ in 1...10 {
            guard let reply = try? reader.call("get_app_state", ["app": "GestureHub"], timeout: 30), !reply.isError else { break }
            reads += 1
        }
        w.check("10 reads of GestureHub in a row while its panel is up", reads == 10 && w.servicePID() == before && w.panel() != nil,
                "reads \(reads), app \(before.map(String.init) ?? "none") then \(w.servicePID().map(String.init) ?? "none"), new crash reports \(crashReports().subtracting(reports))")
        let reading = reader.send("get_app_state", ["app": "GestureHub"])
        w.tool(["--quit-daemon"])
        _ = try? reading.wait(30)
        _ = try? asking.wait(30)
        pause(3)
        let new = crashReports().subtracting(reports)
        w.check("a read of GestureHub while the app is asked to quit ends without a crash", new.isEmpty, "new crash reports \(new)")
    }
}

/// Names of the crash reports of the product in the guest.
func crashReports() -> Set<String> {
    let folder = NSHomeDirectory() + "/Library/Logs/DiagnosticReports"
    return Set(((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasPrefix("GestureHub") })
}

func windowFrame(_ w: World, _ app: String) -> CGRect? {
    guard let frames = w.events(app).last(where: { $0["frames"] != nil })?["frames"] as? [String: [Int]],
          let r = frames["window"] else { return nil }
    return CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
}

/// Screenshot pixels for each point of the window, from the picture in a get_app_state reply.
func imageScale(_ w: World, _ app: String, _ reply: Client.Reply) -> Double? {
    guard let data = reply.content.first(where: { $0["type"] as? String == "image" })?["data"] as? String,
          let bytes = Data(base64Encoded: data), let image = NSBitmapImageRep(data: bytes),
          let window = windowFrame(w, app), window.width > 0 else { return nil }
    return Double(image.pixelsWide) / window.width
}

func noDockIcon(_ w: World) throws {
    w.reset(allow: [])
    try w.needAccessibility()
    try w.start("KitX")
    try w.openEditor()
    let a = try w.client("A")
    for (label, button) in [("allowed", \Panel.allow), ("declined", \Panel.deny)] {
        w.part("no Dock icon after the last panel is \(label)") {
            w.allow([])
            let client = try label == "allowed" ? a : w.client("B")
            let pending = client.send("get_app_state", ["app": "KitX"])
            guard let panel = w.waitPanel() else { throw Failure("no approval panel") }
            let during = w.dockIcons()
            try w.click(panel[keyPath: button])
            _ = try pending.wait(20)
            pause(2)
            w.check("no Dock icon after the last panel is \(label)", w.dockIcons().isEmpty && w.panel() == nil,
                    "during \(during), after \(w.dockIcons())")
        }
    }
}

/// Both activation policies of the app: the menu bar app alone, and with an ordinary window on the desktop.
func fullScreenPanel(_ w: World) throws {
    try w.needAccessibility()
    for (policy, window) in [("menu bar app", false), ("with a GestureHub window on the desktop", true)] {
        w.part(policy) {
            w.reset(allow: [World.kitX])
            if window {
                run("/usr/bin/open", ["-a", try w.needApp()])
                pause(4)
                w.dismissToolsPrompt()
            }
            try w.start("KitY")
            try w.start("KitX")
            try w.enterFullScreen("KitX")
            /// The full-screen Space is current while the full-screen window is on screen.
            func place() -> String { "front \(w.front()), full-screen window on screen \(w.fixtureWindowsOnScreen("KitX") > 0)" }
            for request in ["first", "second"] {
                let client = try w.client(request + (window ? "-window" : "-menu"))
                let before = place()
                let pending = client.send("get_app_state", ["app": "KitY"])
                guard let panel = w.waitPanel() else { throw Failure("no approval panel: \(pending.reply?.text ?? "")") }
                let during = place()
                w.check("\(policy), \(request) request: the panel is on screen over the full-screen app",
                        w.productFrames().contains { $0.contains(panel.allow) } && w.fixtureWindowsOnScreen("KitX") > 0,
                        "\(during), product windows on screen \(w.productFrames())")
                try w.click(panel.allow)
                let reply = try? pending.wait(10)
                pause(2)
                let after = place()
                w.check("\(policy), \(request) request: one click answers and the person stays in the full-screen app",
                        reply?.isError == false && w.front() == "KitX" && w.fixtureWindowsOnScreen("KitX") > 0,
                        "before: \(before); after: \(after); reply \(reply.map { short($0.text, 120) } ?? "none after 10 s")")
                // A panel that nobody can answer holds the next request behind it.
                if reply == nil { break }
            }
        }
        w.quitProduct()
        w.stopFixtures()
    }
}

/// Removes the Accessibility grant of the tested product. Revert to the snapshot `ready` afterwards.
func guideOverFullScreen(_ w: World) throws {
    w.reset()
    try w.needAccessibility()
    let id = try bundleIdentifier(w)
    w.defer_ { run("/usr/bin/pkill", ["-x", "System Settings"]) }
    let reset = run("/usr/bin/tccutil", ["reset", "Accessibility", id])
    guard reset.status == 0 else { throw Failure("tccutil reset Accessibility: \(reset.text)") }
    w.quitProduct()
    try w.start("KitX")
    try w.enterFullScreen("KitX")
    let reply = w.tool(["--request-accessibility"])
    pause(5)
    // The guide opens System Settings, which takes the person to its desktop. The person goes back.
    try w.activate("KitX")
    pause(2)
    let frame = w.guideFrame()
    w.check("the permission guide is visible over the full-screen app", frame != nil && w.fixtureWindowsOnScreen("KitX") > 0,
            "guide \(frame.map { "\($0)" } ?? "none"), product windows \(w.productFrames()), reply \(short(reply.text, 160))")
    guard let frame else { return }
    try w.click(CGPoint(x: frame.minX + 381, y: frame.minY + 19))
    pause(1)
    w.check("the first click in the guide works", w.guideFrame() == nil, "guide after the click on its close button \(w.guideFrame().map { "\($0)" } ?? "none")")
}

/// How the app was started decides whether its panels can be seen: by an agent's call, by an earlier client
/// with `open -j`, or by a person who then hid it with cmd-H. Removes the screen recording grant.
func panelsByLaunch(_ w: World) throws {
    try w.needAccessibility()
    let app = try w.needApp()
    let id = try bundleIdentifier(w)
    w.defer_ { run("/usr/bin/pkill", ["-x", "System Settings"]) }
    for (variant, short_) in [("started by an agent call", "call"), ("started by an earlier client with -j", "earlier"),
                              ("hidden by the person with cmd-H", "hidden")] {
        w.part(variant) {
            w.reset(allow: [World.kitX])
            w.quitProduct()
            run("/usr/bin/pkill", ["-x", "System Settings"])
            // A running product keeps what it read before the reset, so the grant goes before the start.
            let removed = run("/usr/bin/tccutil", ["reset", "ScreenCapture", id])
            guard removed.status == 0 else { throw Failure("tccutil reset ScreenCapture: \(removed.text)") }
            try w.start("KitY")
            try w.start("KitX")
            if short_ == "earlier" {
                run("/usr/bin/open", ["-g", "-j", "-a", app, "--args", "--menubar"])
                pause(4)
            }
            if short_ == "hidden" {
                run("/usr/bin/open", ["-a", app])
                pause(4)
                w.dismissToolsPrompt()
                run("/usr/bin/open", ["-a", app])
                guard waitUntil(5, { w.front() == "GestureHub" }) else { throw Failure("GestureHub did not come to the front") }
                try w.key("cmd+h")
                pause(1)
            }
            try w.activate("KitX")
            w.dismissNotices()
            pause(1)

            var client: Client?, pending: Client.Pending?
            let ((panel, trail), flashed) = ordinaryWindows(of: "GestureHub") {
                focusTrail { () -> Panel? in
                    client = try? w.client(short_)
                    pending = client?.send("get_app_state", ["app": "KitY", "screenshot": false])
                    let panel = w.waitPanel(20)
                    pause(1)
                    return panel
                }
            }
            guard let client, let pending, let panel else { throw Failure("no approval panel: \(pending?.reply?.text ?? "")") }
            let visible = w.productFrames().contains { $0.contains(panel.allow) }
            w.check("\(variant): the approval panel is visible", visible, w.windowReport())
            if short_ == "call" {
                w.check("\(variant): no GestureHub window flashes up and the front app stays",
                        flashed.isEmpty && trail.components(separatedBy: " > ").allSatisfy { $0.contains(" KitX (") },
                        "ordinary windows \(flashed), focus \(trail)")
            }
            guard visible else { return }
            try w.click(panel.allow)
            _ = try pending.wait(20)
            pause(1)

            try client.ok("tutor", ["action": "start", "app": "KitX", "title": "Panel",
                                    "steps": [["title": "Press count", "target": ["identifier": "count"]]]])
            var point: CGPoint?
            waitUntil(6) {
                point = w.toolProcesses().lazy.compactMap { controlCenter($0.pid, ["튜터 닫기", "Close tutor"], roles: ["AXButton"]) }.first
                return point != nil
            }
            let shown = point.map { point in w.productFrames().contains { $0.contains(point) } } ?? false
            w.check("\(variant): the tutor window is visible", shown, w.windowReport())
            try client.ok("tutor", ["action": "stop"])

            _ = w.tool(["--request-screen-recording"])
            waitUntil(8) { w.guideFrame() != nil }
            w.check("\(variant): the permission guide is visible", w.guideFrame() != nil, w.windowReport())
        }
        w.quitProduct()
        w.stopFixtures()
    }
}
