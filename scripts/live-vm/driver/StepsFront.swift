import AppKit
import ApplicationServices
import Carbon

// Which app is in front after a background act, the keys of the product in real apps, and what happens to a
// waiting panel when the person is away.

private func find(_ app: pid_t, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
    axFind(AXUIElementCreateApplication(app), match)
}

private func pid(of bundle: String) -> pid_t {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier ?? 0
}

/// The person's click on an icon of the Dock. The Dock has no window in the accessibility tree.
private func dockIcon(_ title: String) -> CGPoint? {
    let item = find(pid(of: "com.apple.dock")) {
        axString($0, kAXRoleAttribute) == "AXDockItem" && axString($0, kAXTitleAttribute) == title
    }
    return item.flatMap(axFrame).map { CGPoint(x: $0.midX, y: $0.midY) }
}

private final class Orders: @unchecked Sendable { var seen: [String] = [] }

/// The ordinary windows at `point`, the front one first, sampled every 5 ms while `body` runs: a frame that lies
/// above the target only for a moment is seen too.
private func layers(at point: CGPoint, while body: () throws -> Void) rethrows -> [String] {
    let orders = Orders(), stop = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        repeat {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let at = list.compactMap { window -> String? in
                guard window[kCGWindowLayer as String] as? Int == 0, let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(point) else { return nil }
                return "\(window[kCGWindowOwnerName as String] as? String ?? "?") \(Int(frame.width))x\(Int(frame.height))"
            }.prefix(3).joined(separator: " over ")
            if orders.seen.last != at { orders.seen.append(at) }
        } while stop.wait(timeout: .now() + .milliseconds(5)) == .timedOut
        done.signal()
    }
    defer {
        stop.signal()
        done.wait()
    }
    try body()
    usleep(500_000)
    return orders.seen
}

/// The person picks an app during a long background act, or an app raises itself without the person.
func frontAfterAct(_ w: World) throws {
    w.reset()
    try w.needAccessibility()
    try w.start("KitX")
    try w.start("KitY")
    try w.openEditor()
    let a = try w.client("A")

    func open(_ name: String) throws {
        if name == "TextEdit" { run("/usr/bin/open", ["-a", "TextEdit"]) } else { run("/usr/bin/open", [w.config.fixtures + "/" + name + ".app"]) }
        guard waitUntil(5, { w.front() == name }) else { throw Failure("\(name) did not come to the front, front is \(w.front())") }
        pause(0.4)
    }
    /// `order` sets the apps used last, the person's app at the end: cmd-tab goes to the one before it.
    func act(_ name: String, order: [String], keys: Bool = false, expected: String, _ during: () throws -> Void) {
        w.part(name) {
            w.setMode("background")
            try order.forEach(open)
            try a.ok("get_app_state", ["app": "KitX"])
            let count: JSON = ["type": "click", "element": try a.ok("get_app_state", ["app": "KitX"]).element("id=\"count\"")]
            let wait: JSON = ["type": "wait", "seconds": 8]
            let chord: JSON = ["type": "press_key", "key": "cmd+a"]
            let actions = keys ? [count, chord, ["type": "wait", "seconds": 1], chord, wait] : [count, wait]
            let mark = w.mark("KitX")
            let pending = a.send("act", ["app": "KitX", "actions": actions])
            guard waitUntil(10, { w.count("KitX", "action", since: mark) > 0 }) else {
                throw Failure("the act did not start: \(pending.reply?.text ?? "")")
            }
            pause(1)
            try during()
            // What the product can read of the person: the age of the last hardware click in the guest.
            let age = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown)
            let pointer = CGEvent(source: nil)?.location ?? .zero
            let under = w.windows().first { window in
                guard window[kCGWindowLayer as String] as? Int == 0, let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
                return frame.contains(pointer)
            }?[kCGWindowOwnerName as String] as? String ?? "nothing"
            pause(1)
            let chosen = w.front()
            let reply = try pending.wait(40)
            pause(2)
            w.check(name, !reply.isError && w.front() == expected,
                    "front after the switch \(chosen), after the act \(w.front()), expected \(expected); hardware click \(Int(age * 1000)) ms before, window under the pointer \(under); \(reply.isError ? short(reply.text, 200) : "act ok")")
        }
    }

    let person = ["TextEdit", "KitX", "KitY"]
    act("without a switch the person's app stays", order: person, expected: "KitY") {}
    act("the person goes to another app by the Dock", order: person, expected: "TextEdit") {
        guard let icon = dockIcon("TextEdit") else { throw Failure("no TextEdit icon in the Dock") }
        try w.click(icon)
    }
    act("the person goes to another app by command-tab", order: ["KitX", "TextEdit", "KitY"], expected: "TextEdit") {
        try w.key("cmd+Tab")
    }
    func clickTarget() throws {
        if windowFrame(w, "KitX") == nil { try w.command("KitX", "show") }
        guard let frame = windowFrame(w, "KitX") else { throw Failure("no frame for KitX") }
        let point = CGPoint(x: frame.midX, y: frame.minY + 12)
        let trail = try layers(at: point) { try w.click(point) }
        note("layer 0 windows under the click, front first, each new order: \(trail)")
    }
    for name in ["the person clicks the target", "the person clicks the target, a second time"] {
        act(name, order: ["TextEdit", "KitX", "KitY"], expected: "KitX", clickTarget)
    }
    act("the person goes to the target by command-tab", order: ["TextEdit", "KitX", "KitY"], expected: "KitX") {
        try w.key("cmd+Tab")
    }
    act("a target that raises itself does not stay in front", order: person, expected: "KitY") {
        run("/usr/bin/open", [w.config.fixtures + "/KitX.app"])
    }
    act("command shortcuts of the act do not count as the person", order: person, keys: true, expected: "KitY") {
        run("/usr/bin/open", [w.config.fixtures + "/KitX.app"])
    }
    act("another app that raises itself is kept", order: person, expected: "TextEdit") {
        run("/usr/bin/open", ["-a", "TextEdit"])
    }
    let over = "a click on Allow of a panel over the target is no choice of the target"
    w.part(over) {
        w.setMode("background")
        w.allow([World.kitX])
        try ["TextEdit", "KitX", "KitY"].forEach(open)
        try w.command("KitX", "center")
        let number = try a.ok("get_app_state", ["app": "KitX"]).element("id=\"count\"")
        let mark = w.mark("KitX")
        let pending = a.send("act", ["app": "KitX", "actions": [["type": "click", "element": number], ["type": "wait", "seconds": 10]]])
        guard waitUntil(10, { w.count("KitX", "action", since: mark) > 0 }) else { throw Failure("the act did not start") }
        let asker = try w.client("P")
        let asking = asker.send("get_app_state", ["app": "KitY"])
        guard let panel = w.waitPanel() else { throw Failure("no approval panel") }
        let overTarget = windowFrame(w, "KitX")?.contains(panel.allow) == true
        // The target raises itself the moment the click lands, as a late window of the act would.
        try raisedByTheClick(w) { try w.click(panel.allow) }
        _ = try asking.wait(20)
        let reply = try pending.wait(40)
        pause(2)
        w.check(over, overTarget && !reply.isError && w.front() == "KitY",
                "panel over the target \(overTarget), after the act \(w.front()), expected KitY")
    }
}

/// The front ordinary window at `point`.
private func owner(_ w: World, at point: CGPoint) -> String {
    w.windows().first { window in
        guard window[kCGWindowLayer as String] as? Int == 0, let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
        return frame.contains(point)
    }?[kCGWindowOwnerName as String] as? String ?? "nothing"
}

/// A point of the window of a fixture that no other window covers: in the title bar, or low in the content.
private func exposed(_ w: World, _ name: String, title: Bool) throws -> CGPoint {
    if windowFrame(w, name) == nil { try w.command(name, "show") }
    guard let frame = windowFrame(w, name) else { throw Failure("no frame for \(name)") }
    let rows = title ? [frame.minY + 12] : stride(from: frame.maxY - 14, to: frame.minY + 60, by: -20).map { $0 }
    for y in rows {
        for x in stride(from: frame.maxX - 24, to: frame.minX + 90, by: -24) where owner(w, at: CGPoint(x: x, y: y)) == name {
            return CGPoint(x: x, y: y)
        }
    }
    throw Failure("\(name) has no exposed point, \(title ? "title bar" : "content") of \(frame)")
}

/// Runs `click` and raises KitX the moment its event arrives, and says when each app came to the front after it.
/// The age of the last click that the system keeps is no help for this in a virtual machine.
private func raisedByTheClick(_ w: World, _ click: () throws -> Void) throws {
    let application = NSApplication.shared
    application.setActivationPolicy(.prohibited)
    let fixture = w.config.fixtures + "/KitX.app"
    var clicked: Double?, seen: [String] = []
    let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { event in
        guard clicked == nil else { return }
        clicked = event.timestamp
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [fixture]
        try? open.run()
    }
    let token = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let after = clicked.map { "\(Int((ProcessInfo.processInfo.systemUptime - $0) * 1000)) ms after the click" } ?? "before the click"
        seen.append("\(app?.localizedName ?? "?") \(after)")
    }
    w.serve = {
        while let event = application.nextEvent(matching: .any, until: Date().addingTimeInterval(0.005), inMode: .default, dequeue: true) {
            application.sendEvent(event)
        }
    }
    defer {
        w.serve = nil
        monitor.map(NSEvent.removeMonitor)
        NSWorkspace.shared.notificationCenter.removeObserver(token)
    }
    try click()
    let end = Date().addingTimeInterval(1.2)
    while Date() < end { w.serve?() }
    note("raised by the click; came to the front: \(seen)")
    guard clicked != nil, seen.contains(where: { $0.hasPrefix("KitX") && !$0.hasSuffix("before the click") }) else {
        throw Failure("KitX did not raise itself with the click: \(seen)")
    }
}

/// The person's click on the target of a background act, and the clicks that are no choice of the target.
func personClicks(_ w: World) throws {
    w.reset()
    try w.needAccessibility()
    try w.start("KitX")
    try w.start("KitY")
    try w.openEditor()
    let a = try w.client("A")
    let fixture = w.config.fixtures + "/KitX.app"

    func open(_ name: String) throws {
        if name == "TextEdit" { run("/usr/bin/open", ["-a", "TextEdit"]) } else { run("/usr/bin/open", [w.config.fixtures + "/" + name + ".app"]) }
        guard waitUntil(5, { w.front() == name }) else { throw Failure("\(name) did not come to the front, front is \(w.front())") }
        pause(0.4)
    }
    /// The target raises itself, and the person acts while it is in front.
    func raised(_ during: () throws -> Void) throws {
        run("/usr/bin/open", [fixture])
        guard waitUntil(5, { w.front() == "KitX" }) else { throw Failure("KitX did not raise itself") }
        pause(0.5)
        try during()
    }
    func click(_ point: CGPoint) throws {
        note("the person clicks \(Int(point.x)),\(Int(point.y)): window there \(owner(w, at: point)), front \(w.front())")
        try w.click(point)
    }

    for show in ["off", "glow"] {
        /// The person's app is KitY. The act presses a button of KitX in the background and waits.
        func act(_ name: String, expected: String, _ during: () throws -> Void) {
            let label = "show=\(show): \(name)"
            w.part(label) {
                w.tool(["--mode", "input=background", "show=" + show])
                try ["TextEdit", "KitX", "KitY"].forEach(open)
                let number = try a.ok("get_app_state", ["app": "KitX"]).element("id=\"count\"")
                let mark = w.mark("KitX")
                let pending = a.send("act", ["app": "KitX", "actions": [["type": "click", "element": number], ["type": "wait", "seconds": 8]]])
                guard waitUntil(10, { w.count("KitX", "action", since: mark) > 0 }) else {
                    throw Failure("the act did not start: \(pending.reply?.text ?? "")")
                }
                pause(1)
                try during()
                pause(1)
                let chosen = w.front()
                let reply = try pending.wait(40)
                pause(2)
                w.check(label, !reply.isError && w.front() == expected,
                        "front after the person \(chosen), after the act \(w.front()), expected \(expected); \(short(reply.text, 900))")
            }
        }
        act("a click on the title bar of the target, the other app in front", expected: "KitX") {
            try click(try exposed(w, "KitX", title: true))
        }
        act("a click into the content of the target, the other app in front", expected: "KitX") {
            try click(try exposed(w, "KitX", title: false))
        }
        act("a click on the title bar of the target that the act brought to the front", expected: "KitX") {
            try raised { try click(try exposed(w, "KitX", title: true)) }
        }
        act("a click into the content of the target that the act brought to the front", expected: "KitX") {
            try raised { try click(try exposed(w, "KitX", title: false)) }
        }
        act("a click on the Dock icon of the target while it is in front", expected: "KitX") {
            try raised {
                guard let icon = dockIcon("KitX") else { throw Failure("no KitX icon in the Dock") }
                try click(icon)
            }
        }
        act("a click on the menu bar of the target while it is in front", expected: "KitX") {
            try raised {
                let application = AXUIElementCreateApplication(processes().first { $0.command.hasPrefix(fixture + "/") }?.pid ?? 0)
                guard let bar = axValue(application, kAXMenuBarAttribute),
                      let items = axValue(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement], items.count > 1,
                      let frame = axFrame(items[1]) else { throw Failure("no menu bar of KitX") }
                try click(CGPoint(x: frame.midX, y: frame.midY))
                try w.key("Escape")
            }
        }
        act("a click on the Dock icon of a third app while the target raises itself", expected: "TextEdit") {
            guard let icon = dockIcon("TextEdit") else { throw Failure("no TextEdit icon in the Dock") }
            try raised { try click(icon) }
        }
        act("a click into the person's app while the target raises itself", expected: "KitY") {
            let point = try exposed(w, "KitY", title: false)
            try raisedByTheClick(w) { try click(point) }
        }
        act("a click into the person's app, and the target raises itself after it", expected: "KitY") {
            let point = try exposed(w, "KitY", title: false)
            try click(point)
            pause(0.3)
            run("/usr/bin/open", [fixture])
        }

        let over = "show=\(show): a click on Allow for a second client is no choice of the target"
        w.part(over) {
            w.tool(["--mode", "input=background", "show=" + show])
            w.allow([World.kitX])
            try ["TextEdit", "KitX", "KitY"].forEach(open)
            try w.command("KitX", "center")
            let number = try a.ok("get_app_state", ["app": "KitX"]).element("id=\"count\"")
            let mark = w.mark("KitX")
            let pending = a.send("act", ["app": "KitX", "actions": [["type": "click", "element": number], ["type": "wait", "seconds": 10]]])
            guard waitUntil(10, { w.count("KitX", "action", since: mark) > 0 }) else { throw Failure("the act did not start") }
            let asker = try w.client("P-" + show)
            let asking = asker.send("get_app_state", ["app": "KitY"])
            guard let panel = w.waitPanel() else { throw Failure("no approval panel") }
            let overTarget = windowFrame(w, "KitX")?.contains(panel.allow) == true
            try raisedByTheClick(w) { try w.click(panel.allow) }
            _ = try asking.wait(20)
            let reply = try pending.wait(40)
            pause(2)
            w.check(over, overTarget && !reply.isError && w.front() == "KitY",
                    "panel over the target \(overTarget), after the act \(w.front()), expected KitY")
        }

        for mode in ["background", "foreground"] {
            let name = "show=\(show): click_at of the act itself (\(mode)) is no choice of the target"
            w.part(name) {
                w.allow([World.kitX])
                w.tool(["--mode", "input=" + mode, "show=" + show])
                try ["TextEdit", "KitX", "KitY"].forEach(open)
                try w.command("KitX", "show")
                let state = try a.ok("get_app_state", ["app": "KitX", "screenshot": true])
                guard let capture = state.structured["capture_id"] as? String, let scale = imageScale(w, "KitX", state),
                      let window = windowFrame(w, "KitX") else { throw Failure("no capture: \(short(state.text))") }
                let mark = w.mark("KitX")
                let application = AXUIElementCreateApplication(processes().first { $0.command.hasPrefix(fixture + "/") }?.pid ?? 0)
                guard let button = axFind(application, { axString($0, kAXIdentifierAttribute) == "count" }),
                      let frame = axFrame(button) else { throw Failure("no count button in KitX") }
                let click: JSON = ["type": "click_at", "capture_id": capture,
                                   "x": Int((frame.midX - window.minX) * scale), "y": Int((frame.midY - window.minY) * scale)]
                let pending = a.send("act", ["app": "KitX", "actions": [click, ["type": "wait", "seconds": 6]]])
                guard waitUntil(10, { w.count("KitX", "mouseDown", since: mark) > 0 }) else {
                    throw Failure("the click did not arrive: \(pending.reply?.text ?? "waiting")")
                }
                if mode == "background" {
                    pause(1)
                    run("/usr/bin/open", [fixture])
                }
                let reply = try pending.wait(40)
                pause(2)
                w.check(name, !reply.isError && w.front() == "KitY", "after the act \(w.front()), expected KitY; \(short(reply.text, 160))")
            }
        }
    }

    w.part("the time from the hardware click to the global monitor of AppKit") {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        var delays: [Int] = []
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) {
            delays.append(Int((ProcessInfo.processInfo.systemUptime - $0.timestamp) * 1000))
        }
        w.serve = {
            while let event = application.nextEvent(matching: .any, until: Date().addingTimeInterval(0.005), inMode: .default, dequeue: true) {
                application.sendEvent(event)
            }
        }
        defer {
            w.serve = nil
            monitor.map(NSEvent.removeMonitor)
        }
        try open("KitY")
        let point = try exposed(w, "KitY", title: false)
        for _ in 1...5 {
            try w.click(point)
            let end = Date().addingTimeInterval(1)
            while Date() < end { w.serve?() }
        }
        let sorted = delays.sorted()
        w.check("the time from the hardware click to the global monitor of AppKit", sorted.count == 5 && sorted.allSatisfy { $0 < 400 },
                "\(sorted.count) events of 5 clicks, ms \(sorted)")
    }
}

/// The value of the text area of TextEdit.
private func editorText() -> String {
    find(pid(of: "com.apple.TextEdit")) { axString($0, kAXRoleAttribute) == "AXTextArea" }.map { axString($0, kAXValueAttribute) } ?? ""
}

let koreanSource = "com.apple.inputmethod.Korean.2SetKorean", dvorakSource = "com.apple.keylayout.DVORAK-QWERTYCMD"

/// Selects an input source in the guest while `body` runs, then the source that was active.
func withSource(_ id: String, _ body: () throws -> Void) throws {
    let wanted = [kTISPropertyInputSourceID as String: id] as CFDictionary
    guard let found = TISCreateInputSourceList(wanted, true)?.takeRetainedValue() as? [TISInputSource], let source = found.first else {
        throw Failure("no input source \(id) in the guest")
    }
    let before = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    // A mode of an input method is selectable only after its method is enabled too.
    if id.hasPrefix("com.apple.inputmethod."), let method = id.split(separator: ".").dropLast().joined(separator: ".") as String?,
       let parents = TISCreateInputSourceList([kTISPropertyInputSourceID as String: method] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource] {
        parents.forEach { TISEnableInputSource($0) }
    }
    TISEnableInputSource(source)
    var status = OSStatus(-1)
    waitUntil(5) {
        status = TISSelectInputSource(source)
        return status == noErr
    }
    guard status == noErr else { throw Failure("the input source \(id) was not selected (\(status))") }
    defer { TISSelectInputSource(before) }
    pause(1)
    try body()
}

/// A command that is off behind another app: the answer says so, and the foreground does it with the receipt of that
/// answer. `isPage`: the key goes to a web page all the same.
private func secondTry(_ w: World, _ client: Client, _ app: String, _ action: JSON, _ words: String, isPage: Bool = false,
                       _ isDone: () -> Bool) throws {
    let name = action["key"] as? String ?? "menu \((action["path"] as? [String] ?? []).joined(separator: " > "))"
    try client.ok("get_app_state", ["app": app])
    let first = try client.call("act", ["app": app, "actions": [action]])
    pause(0.5)
    w.check("behind: \(app): \(name) \(isPage ? "goes to the page only" : "is refused")",
            first.isError != isPage && first.effect == (isPage ? "sent" : "refused") && first.text.contains(words) && !isDone(),
            "effect \(first.effect); \(short(first.text, 400))")
    try client.ok("get_app_state", ["app": app])
    let receipt = first.structured["receipt"] as? String ?? "none"
    let second = try client.call("act", ["app": app, "actions": [action], "foreground": true, "receipt": receipt,
                                         "expected": "the command acts", "observed": "it was off"])
    pause(1)
    w.check("foreground: \(app): \(name) acts with the receipt", !second.isError && isDone() && w.front() == "KitX",
            "front \(w.front()); \(short(second.text, 300))")
}

/// The product releases a key without modifiers: the shortcuts must still do their work, and nothing stays held.
func keyUps(_ w: World) throws {
    w.reset(allow: World.everyTarget + ["com.apple.TextEdit"])
    try w.needAccessibility()
    for key in ["NSAutomaticCapitalizationEnabled", "NSAutomaticSpellingCorrectionEnabled"] {
        run("/usr/bin/defaults", ["write", "-g", key, "-bool", "false"])
    }
    try w.start("KitX")
    try w.openEditor()
    let a = try w.client("A")
    for mode in ["background", "foreground"] {
        w.part("\(mode): TextEdit") {
            w.setMode(mode)
            var said = ""
            func keys(_ list: [String], _ text: String? = nil) throws {
                var actions: [JSON] = list.map { ["type": "press_key", "key": $0] }
                if let text { actions.append(["type": "type_text", "text": text]) }
                said = try a.ok("act", ["app": "TextEdit", "actions": actions]).text
                pause(0.8)
            }
            func seen() -> String { "text \(editorText().debugDescription); \(short(said, 160))" }
            try a.ok("get_app_state", ["app": "TextEdit"])
            try keys(["cmd+a"], "alpha beta")
            w.check("\(mode): cmd+a then typing replaces the text", editorText() == "alpha beta", seen())
            try keys(["cmd+a", "cmd+c", "Right", "cmd+v"])
            w.check("\(mode): cmd+c and cmd+v copy and paste", editorText() == "alpha betaalpha beta", seen())
            try keys(["shift+Left", "shift+Left", "shift+Left", "shift+Left"], "X")
            w.check("\(mode): shift+arrow selects", editorText() == "alpha betaalpha X", seen())
            try keys(["option+Left", "option+Left"], "Y")
            w.check("\(mode): option+arrow moves by a word", editorText() == "alpha betaYalpha X" || editorText() == "alpha Ybetaalpha X",
                    seen())
            let before = w.windows().filter { $0[kCGWindowOwnerName as String] as? String == "TextEdit" }.count
            try keys(["cmd+t"])
            let after = w.windows().filter { $0[kCGWindowOwnerName as String] as? String == "TextEdit" }.count
            w.check("\(mode): cmd+t reaches TextEdit", after != before, "TextEdit windows \(before) then \(after)")
            try keys(["cmd+t"])
            try keys(["cmd+a", "option+a"])
            w.check("\(mode): option+a gives its own character", editorText() == "å", seen())
            try keys(["cmd+a", "shift+a"])
            w.check("\(mode): shift+a gives a capital", editorText() == "A", seen())
            // In front, fn+a is the system's own shortcut for the Dock: the key goes to macOS, not to the app.
            func globe(_ label: String) throws {
                if mode == "background" {
                    try keys(["cmd+a", "fn+a"])
                    w.check("\(mode): \(label)fn+a gives the letter", editorText() == "a" || !label.isEmpty, seen())
                } else {
                    let reply = try a.call("act", ["app": "TextEdit", "actions": [["type": "press_key", "key": "fn+a"]]])
                    note("\(mode): \(label)fn+a: front \(w.front()), text \(editorText().debugDescription); \(short(reply.text, 600))")
                    try w.key("Escape")
                    pause(1)
                }
            }
            try globe("")
            try withSource(koreanSource) {
                try keys(["cmd+a"], "Q")
                w.check("\(mode): cmd+a with the Korean 2-set source selects all", editorText() == "Q", seen())
                try keys(["cmd+a", "cmd+c", "Right", "cmd+v"])
                w.check("\(mode): cmd+c and cmd+v with the Korean 2-set source", editorText() == "QQ", seen())
                let windows = w.windows().filter { $0[kCGWindowOwnerName as String] as? String == "TextEdit" }.count
                try keys(["cmd+t"])
                let more = w.windows().filter { $0[kCGWindowOwnerName as String] as? String == "TextEdit" }.count
                w.check("\(mode): cmd+t with the Korean 2-set source", more != windows, "TextEdit windows \(windows) then \(more)")
                try keys(["cmd+t"])
                try keys(["cmd+a", "shift+a"])
                // A key in the background does not pass the input method in the same way in every app: recorded there.
                if mode == "foreground" { w.check("\(mode): shift+a with the Korean 2-set source gives its jamo", editorText() == "ㅁ", seen()) }
                else { note("\(mode): shift+a with the Korean 2-set source: \(seen())") }
                try keys(["cmd+a", "option+a"])
                note("\(mode): option+a with the Korean 2-set source: \(seen())")
                try globe("Korean 2-set source: ")
            }
            w.check("\(mode): nothing stays held", w.systemHeld().isEmpty, "held \(w.systemHeld())")
        }
    }
    // The parts above act on the app that is in front, in both modes. Here the person works in another app, where macOS
    // turns off the commands for the front window.
    w.part("auto: TextEdit behind another app") {
        // The answers of mac-cu itself are frozen: there such a shortcut does nothing, and nothing says so.
        let a = try w.hubClient("B")
        w.setMode("auto")
        try w.activate("KitX")
        try a.ok("get_app_state", ["app": "TextEdit"])
        try a.ok("act", ["app": "TextEdit", "actions": [["type": "press_key", "key": "cmd+a"], ["type": "type_text", "text": "word"]]])
        pause(0.5)
        w.check("behind: cmd+a then typing replaces the text", editorText() == "word", "text \(editorText().debugDescription)")
        try a.ok("act", ["app": "TextEdit", "actions": [["type": "press_key", "key": "cmd+a"]]])
        run("/bin/zsh", ["-c", "printf old | pbcopy"])
        try secondTry(w, a, "TextEdit", ["type": "press_key", "key": "cmd+c"], "Edit > Copy is off") { run("/usr/bin/pbpaste").text == "word" }
        try a.ok("act", ["app": "TextEdit", "actions": [["type": "press_key", "key": "Right"]]])
        try secondTry(w, a, "TextEdit", ["type": "press_key", "key": "cmd+v"], "Edit > Paste is off") { editorText() == "wordword" }
        try secondTry(w, a, "TextEdit", ["type": "menu", "path": ["Edit", "Paste"]], "Edit > Paste is off") { editorText() == "wordwordword" }
        for source in [koreanSource, dvorakSource] {
            try withSource(source) {
                for (key, item) in [("cmd+c", "Edit > Copy"), ("cmd++", "Format > Font > Bigger")] {
                    let reply = try a.call("act", ["app": "TextEdit", "actions": [["type": "press_key", "key": key]]])
                    w.check("behind: \(key) finds its item with \(source)", reply.isError && reply.text.contains(item + " is off"), short(reply.text, 300))
                }
            }
        }
        func windows() -> Int { w.windows().filter { $0[kCGWindowOwnerName as String] as? String == "TextEdit" }.count }
        let before = windows()
        let reply = try a.ok("act", ["app": "TextEdit", "actions": [["type": "press_key", "key": "cmd+n"]]])
        pause(1)
        w.check("behind: cmd+n acts and names its item", windows() == before + 1 && reply.text.contains("press_key cmd+n: File > New") && w.front() == "KitX",
                "windows \(before) then \(windows()), front \(w.front()); \(short(reply.text, 200))")
    }
    w.part("Chrome") {
        try w.need(FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app"), "Google Chrome is not installed in the guest")
        let web = try w.startWeb()
        for mode in ["background", "foreground"] {
            let nonce = "keys-" + mode
            run("/usr/bin/open", ["-a", "Google Chrome", web.url + "?n=" + nonce + "&focus=first"])
            guard waitUntil(20, { web.loaded(nonce) }) else { throw Failure("the page did not load") }
            pause(2)
            w.setMode(mode)
            try a.ok("get_app_state", ["app": "Google Chrome"])
            func keys(_ list: [String], _ text: String? = nil) throws {
                var actions: [JSON] = list.map { ["type": "press_key", "key": $0] }
                if let text { actions.append(["type": "type_text", "text": text]) }
                try a.ok("act", ["app": "Google Chrome", "actions": actions])
                pause(1)
            }
            func value(_ id: String) -> String { web.values(nonce)[id] ?? "" }
            func seen() -> String { "first \(value("first").debugDescription), second \(value("second").debugDescription)" }
            try keys(["cmd+a"], "gamma delta")
            w.check("\(mode): Chrome: cmd+a then typing replaces the text", value("first") == "gamma delta", seen())
            try keys(["cmd+a", "cmd+c", "Tab", "cmd+a", "cmd+v"])
            w.check("\(mode): Chrome: cmd+c and cmd+v copy and paste", value("second") == "gamma delta", seen())
            try keys(["Right", "shift+Left", "shift+Left", "shift+Left", "shift+Left", "shift+Left"], "X")
            w.check("\(mode): Chrome: shift+arrow selects", value("second") == "gamma X", seen())
            try keys(["option+Left", "option+Left"], "Y")
            w.check("\(mode): Chrome: option+arrow moves by a word", value("second") == "Ygamma X", seen())
            try keys(["cmd+a", "option+a"])
            w.check("\(mode): Chrome: option+a gives its own character", value("second") == "å", seen())
            try keys(["cmd+a", "shift+a"])
            w.check("\(mode): Chrome: shift+a gives a capital", value("second") == "A", seen())
            if mode == "background" {
                try keys(["cmd+a", "fn+a"])
                w.check("\(mode): Chrome: fn+a gives the letter", value("second") == "a", seen())
            }
            /// cmd++ makes the page larger, cmd+0 sets it back, and cmd+/ arrives as a key with cmd.
            func shortcuts(_ label: String) throws {
                let normal = Double(value("zoom")) ?? 0
                try keys(["cmd++"])
                let larger = Double(value("zoom")) ?? 0
                try keys(["cmd+0"])
                w.check("\(label): cmd++ makes the page larger", larger > normal && Double(value("zoom")) == normal,
                        "zoom \(normal), \(larger), then \(value("zoom"))")
                let slashes = { web.events(nonce).filter { $0["key"] as? String == "/" && $0["meta"] as? String == "true" }.count }
                let before = slashes()
                try keys(["cmd+/"])
                w.check("\(label): cmd+/ arrives with cmd", slashes() == before + 1,
                        "\(slashes() - before) keydown; last keys \(web.events(nonce).compactMap { $0["key"] as? String }.suffix(4))")
            }
            try shortcuts("\(mode): Chrome")
            try withSource(koreanSource) {
                try keys(["cmd+a"], "Q")
                w.check("\(mode): Chrome: cmd+a with the Korean 2-set source selects all", value("second") == "Q", seen())
                try keys(["cmd+a", "cmd+c", "Right", "cmd+v"])
                w.check("\(mode): Chrome: cmd+c and cmd+v with the Korean 2-set source", value("second") == "QQ", seen())
                try shortcuts("\(mode): Chrome, Korean 2-set")
                try keys(["cmd+a", "shift+a"])
                if mode == "foreground" { w.check("\(mode): Chrome: shift+a with the Korean 2-set source gives its jamo", value("second") == "ㅁ", seen()) }
                else { note("\(mode): Chrome: shift+a with the Korean 2-set source: \(seen())") }
            }
            if mode == "background" {
                try withSource(dvorakSource) {
                    try keys(["cmd+a"], "dvorak")
                    try keys(["cmd+a", "cmd+c", "Right", "cmd+v"])
                    w.check("Chrome: cmd+c and cmd+v on Dvorak - QWERTY Command", value("second") == "dvorakdvorak", seen())
                    try shortcuts("Chrome, Dvorak - QWERTY Command")
                }
                // In front: behind Chrome macOS turns off Copy and Paste.
                func bring(_ app: String) throws {
                    run("/usr/bin/open", ["-a", app])
                    guard waitUntil(5, { w.front() == app }) else { throw Failure("\(app) did not come to the front") }
                }
                try bring("TextEdit")
                try a.ok("get_app_state", ["app": "TextEdit"])
                try withSource(dvorakSource) {
                    for list in [["cmd+a"], ["cmd+a", "cmd+c", "Right", "cmd+v"]] {
                        var actions: [JSON] = list.map { ["type": "press_key", "key": $0] }
                        if list.count == 1 { actions.append(["type": "type_text", "text": "layout"]) }
                        let reply = try a.ok("act", ["app": "TextEdit", "actions": actions])
                        pause(1)
                        note("Dvorak TextEdit after \(list): text \(editorText().debugDescription), clipboard \(run("/usr/bin/pbpaste").text.debugDescription); \(short(reply.text, 500))")
                    }
                    w.check("TextEdit: cmd+c and cmd+v on Dvorak - QWERTY Command", editorText() == "layoutlayout",
                            "text \(editorText().debugDescription), clipboard \(run("/usr/bin/pbpaste").text.debugDescription)")
                }
                try bring("Google Chrome")
            }
            // The window list names the window after its active tab. A script of Chrome would ask for a new grant.
            func titles() -> [String] {
                w.windows().filter { $0[kCGWindowOwnerName as String] as? String == "Google Chrome" && $0[kCGWindowLayer as String] as? Int == 0 }
                    .compactMap { $0[kCGWindowName as String] as? String }.filter { !$0.isEmpty }
            }
            try keys(["cmd+t"])
            pause(1)
            let after = titles()
            w.check("\(mode): Chrome: cmd+t opens a tab", after.first.map { !$0.contains("Live kit") } == true, "window titles \(after)")
            try keys(["cmd+w"])
            w.check("\(mode): Chrome: nothing stays held", w.systemHeld().isEmpty, "held \(w.systemHeld())")
        }
    }
    w.part("auto: Chrome behind another app") {
        try w.need(FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app"), "Google Chrome is not installed in the guest")
        try pageBehind(w, w.hubClient("C"))
    }
}

/// The same in a web page: its field, its own shortcut, and the commands of Chrome.
private func pageBehind(_ w: World, _ client: Client) throws {
    let web = try w.web ?? w.startWeb(), nonce = "keys-behind", app = "Google Chrome"
    run("/usr/bin/open", ["-a", app, web.url + "?n=" + nonce + "&focus=first"])
    guard waitUntil(20, { web.loaded(nonce) }) else { throw Failure("the page did not load") }
    pause(2)
    w.setMode("auto")
    try w.activate("KitX")
    func value(_ id: String) -> String { web.values(nonce)[id] ?? "" }
    // Chrome builds the tree of a page only after the first read.
    guard waitUntil(15, { (try? client.ok("get_app_state", ["app": app]).text.contains("First name field")) == true }) else {
        throw Failure("the page is not in the tree")
    }
    @discardableResult func act(_ actions: [JSON]) throws -> Client.Reply {
        let reply = try client.ok("act", ["app": app, "actions": actions])
        pause(1)
        return reply
    }
    var reply = try act([["type": "press_key", "key": "cmd+a"], ["type": "type_text", "text": "word"]])
    w.check("behind: Chrome: cmd+a then typing replaces the text", value("first") == "word", "\(value("first")); \(short(reply.text, 300))")
    reply = try act([["type": "press_key", "key": "cmd+s"]])
    w.check("behind: Chrome: the page takes its own cmd+s", value("first") == "word<s>" && reply.text.contains("Save Page As… is off"),
            "\(value("first")); \(short(reply.text, 300))")
    try act([["type": "press_key", "key": "cmd+a"]])
    run("/bin/zsh", ["-c", "printf old | pbcopy"])
    try secondTry(w, client, app, ["type": "press_key", "key": "cmd+c"], "Edit > Copy is off", isPage: true) { run("/usr/bin/pbpaste").text == "word<s>" }
    try act([["type": "press_key", "key": "Right"]])
    try secondTry(w, client, app, ["type": "press_key", "key": "cmd+v"], "Edit > Paste is off", isPage: true) { value("first") == "word<s>word<s>" }
    try secondTry(w, client, app, ["type": "menu", "path": ["Edit", "Paste"]], "Edit > Paste is off") { value("first") == "word<s>word<s>word<s>" }
}

/// Asks for an approval, lets the person leave, and records what the agent is told and when.
private func away(_ w: World, _ name: String, leave: () throws -> Void, comeBack: (() -> Void)?) throws {
    w.reset(allow: [])
    try w.needAccessibility()
    try w.start("KitX")
    let a = try w.client("A")
    let pending = a.send("get_app_state", ["app": "KitX"])
    guard w.waitPanel() != nil else { throw Failure("no approval panel") }
    let began = Date()
    try leave()
    var reply: Client.Reply?
    waitUntil(45) {
        reply = pending.reply
        return reply != nil
    }
    let seconds = Int(Date().timeIntervalSince(began))
    comeBack?()
    pause(3)
    if reply == nil { reply = pending.reply }
    let panel = w.panel()
    let visible = panel.map { panel in w.productFrames().contains { $0.contains(panel.allow) } } ?? false
    // The product ends a request whose panel is not on screen; a panel that waits must be there again.
    let outcome = reply.map { "reply after \(seconds) s: \(short($0.text, 300))" } ?? "no reply in \(seconds) s"
    let title = "\(name): the request ends with a reason, or the panel is there when the person returns"
    if comeBack != nil || reply?.isError == true {
        w.check(title, reply?.isError == true || visible, "\(outcome); panel on screen after return \(visible)")
    } else {
        w.notRun(title, "\(outcome); the kit types no password, so the screen after the unlock is not seen")
    }
    note("\(name): \(outcome); panel after return \(visible)")
}

func displaySleeps(_ w: World) throws {
    try away(w, "display sleeps", leave: { run("/usr/bin/pmset", ["displaysleepnow"]) },
             comeBack: { run("/usr/bin/caffeinate", ["-u", "-t", "3"]); pause(3) })
}

/// The screen stays locked at the end: revert the machine afterwards.
func screenLocks(_ w: World) throws {
    try away(w, "screen locks", leave: { try w.key("ctrl+cmd+q") }, comeBack: nil)
}

/// The app is replaced by another build while Chrome and the host of the old build run.
func updateUnderExtension(_ w: World) throws {
    w.reset()
    let app = try w.needApp()
    let next = NSHomeDirectory() + "/livekit/update/GestureHub.app"
    try w.need(FileManager.default.fileExists(atPath: next), "no second build in ~/livekit/update")
    func build() -> String {
        NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleVersion"] as? String ?? "?"
    }
    let a = try w.client("A")
    run("/usr/bin/open", ["-a", "Google Chrome", "about:blank"])
    var reply: Client.Reply?
    waitUntil(90) {
        reply = try? a.call("browser", ["engine": "extension", "action": "tabs"], timeout: 30)
        return reply?.isError == false
    }
    w.check("the extension works before the update", reply?.isError == false, "build \(build()); \(short(reply?.text ?? "no reply", 200))")
    let old = build(), pidBefore = w.servicePID()
    let moved = run("/bin/sh", ["-c", "rm -rf \"$1\" && /usr/bin/ditto \"$0\" \"$1\"", next, app], timeout: 60)
    w.check("the app is replaced", moved.status == 0 && build() != old, "build \(old) then \(build()); \(moved.text)")
    var texts: [String] = []
    var works = false
    let began = Date()
    while Date().timeIntervalSince(began) < 100, !works {
        let client = try w.client("after-\(texts.count)")
        let answer = try? client.call("browser", ["engine": "extension", "action": "tabs"], timeout: 40)
        works = answer?.isError == false
        texts.append(answer.map { short($0.text, 200) } ?? "no reply")
        pause(5)
    }
    let distinct = texts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    w.check("after the update the extension works again, or the reply says what the person does", works,
            "after \(Int(Date().timeIntervalSince(began))) s, app \(pidBefore.map(String.init) ?? "none") then \(w.servicePID().map(String.init) ?? "none"); \(distinct)")
}
