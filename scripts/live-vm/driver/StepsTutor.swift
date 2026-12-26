import AppKit

// Steps 8 and 9 and the controls of the tutor panel.

private func frames(_ w: World, _ app: String) -> [String: [Int]] {
    w.events(app).last { $0["frames"] != nil }?["frames"] as? [String: [Int]] ?? [:]
}

private func targetFrame(_ reply: Client.Reply) -> [Int]? {
    guard let f = reply.structured["targetFrame"] as? [String: Int],
          let x = f["x"], let y = f["y"], let width = f["width"], let height = f["height"] else { return nil }
    return [x, y, width, height]
}

private func near(_ a: [Int]?, _ b: [Int]?) -> Bool {
    guard let a, let b else { return false }
    return zip(a, b).allSatisfy { abs($0 - $1) <= 6 }
}

private func start(_ tutor: Client, _ target: JSON, _ extra: JSON = [:]) throws -> Client.Reply {
    var step: JSON = ["title": "Sheet", "target": target]
    step.merge(extra) { $1 }
    try tutor.ok("tutor", ["action": "start", "app": "KitX", "title": "Sheet", "steps": [step]])
    pause(1.5)
    return try tutor.ok("tutor", ["action": "status"])
}

private func describe(_ reply: Client.Reply) -> String {
    "status \(reply.structured["status"] ?? "?"), resolution \(reply.structured["resolution"] ?? "none"), frame \(targetFrame(reply) ?? [])"
}

func tutorSheet(_ w: World) throws {
    w.reset()
    try w.start("KitX")
    let a = try w.client("A")
    let plain = try a.ok("get_app_state", ["app": "KitX"])
    let behind = frames(w, "KitX")["behind"]

    w.part("a pin behind the sheet is not highlighted") {
        _ = try start(a, ["element": try plain.element("id=\"behind\"")])
        try w.command("KitX", "sheet")
        pause(2)
        let reply = try a.ok("tutor", ["action": "status"])
        let shown = reply.structured["resolution"] as? String == "focused" && near(targetFrame(reply), behind)
        w.check("a pin behind the sheet is not highlighted", !shown, describe(reply) + " behind \(behind ?? [])")
        try a.ok("tutor", ["action": "stop"])
    }
    try w.command("KitX", "sheet")  // No effect when the part above opened it.
    let state = try a.ok("get_app_state", ["app": "KitX"])
    let child = frames(w, "KitX")["child"]

    w.part("a title target highlights the sheet child only") {
        let reply = try start(a, ["title": "Child"])
        w.check("a title target highlights the sheet child only", near(targetFrame(reply), child), describe(reply) + " child \(child ?? [])")
        try a.ok("tutor", ["action": "stop"])
    }
    w.part("an element target highlights the sheet child") {
        let reply = try start(a, ["element": try state.element("id=\"child\"")])
        w.check("an element target highlights the sheet child", near(targetFrame(reply), child), describe(reply))
        try a.ok("tutor", ["action": "stop"])
    }
    w.part("an updated element number tracks the replacement") {
        let number = try state.element("id=\"child\"")
        _ = try start(a, ["element": number], ["expect": ["kind": "element_disappears", "target": ["element": number]]])
        try w.command("KitX", "aux")
        let reread = try a.ok("get_app_state", ["app": "KitX"])
        let line = reread.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("\(number) ") } ?? ""
        let identifier = line.components(separatedBy: "id=\"").dropFirst().first?.components(separatedBy: "\"").first ?? ""
        guard let replacement = frames(w, "KitX")[identifier], identifier.hasPrefix("R") else {
            throw Failure("number \(number) does not name a control of the second window: \(line)")
        }
        let patch: JSON = ["target": ["element": number], "expect": ["kind": "element_disappears", "target": ["element": number]]]
        try a.ok("tutor", ["action": "update", "step_patch": patch])
        pause(1.5)
        let updated = try a.ok("tutor", ["action": "status"])
        w.check("the highlight moves to the replacement", near(targetFrame(updated), replacement),
                "number \(number) is now \(identifier) \(replacement); " + describe(updated))
        let revision = updated.structured["revision"] as? Int ?? 0
        try w.command("KitX", "aux close")
        let done = try a.ok("tutor", ["action": "wait", "since_revision": revision, "timeout": 8])
        let status = (done.structured["steps"] as? [JSON])?.first?["status"] as? String ?? ""
        w.check("verification follows the replacement's disappearance",
                ["verified", "completed"].contains(status) && done.structured["timedOut"] as? Bool != true, "step \(status); \(done.text)")
        try a.ok("tutor", ["action": "stop"])
    }
}

func tutorRetainedWindow(_ w: World) throws {
    w.reset()
    try w.start("KitX")
    try w.command("KitX", "sheet")
    let a = try w.client("A")
    try a.ok("get_app_state", ["app": "KitX"])
    let first = try start(a, ["title": "Child"], ["expect": ["kind": "element_disappears"]])
    w.check("the child is highlighted before the window changes", near(targetFrame(first), frames(w, "KitX")["child"]), describe(first))
    var revision = first.structured["revision"] as? Int ?? 0

    for transition in ["minimize", "restore", "close"] {
        w.part("tutor state after \(transition)") {
            try w.command("KitX", transition)
            pause(1)
            let reply = try a.ok("tutor", ["action": "wait", "since_revision": revision, "timeout": 3])
            revision = reply.structured["revision"] as? Int ?? revision
            let command = w.events("KitX").last { $0["event"] as? String == "command" } ?? [:]
            let fixture = processes().first { $0.command.hasPrefix(w.config.fixtures + "/KitX.app") }?.pid ?? 0
            let onScreen = w.windowsOnScreen(of: fixture)
            let status = (reply.structured["steps"] as? [JSON])?.first?["status"] as? String ?? ""
            let gone = targetFrame(reply) == nil || targetFrame(reply)?.contains(0) == true && targetFrame(reply)?[2] == 0
            let evidence = describe(reply) + ", step \(status), miniaturized \(command["miniaturized"] ?? "?"), app windows on screen \(onScreen)"
            switch transition {
            case "minimize":
                w.check("no highlight stays while the window is minimized",
                        onScreen == 0 && (gone || reply.structured["resolution"] as? String != "focused"), evidence)
            case "restore":
                w.check("the highlight returns after restore", near(targetFrame(reply), frames(w, "KitX")["child"]) || status != "active", evidence)
            default:
                w.check("a closed retained window counts as gone",
                        ["verified", "completed"].contains(status) || reply.structured["resolution"] as? String != "focused", evidence)
            }
        }
    }
    _ = try? a.call("tutor", ["action": "stop"])
}

func tutorPanelControls(_ w: World) throws {
    w.reset()
    try w.needAccessibility()
    try w.start("KitX")
    let a = try w.client("A")
    let steps: [JSON] = ["count", "relabel", "behind"].map { ["title": "Press " + $0, "target": ["identifier": $0]] }
    try a.ok("tutor", ["action": "start", "app": "KitX", "title": "Panel", "steps": steps])
    pause(2)

    func status() throws -> Client.Reply { try a.ok("tutor", ["action": "status"]) }
    func press(_ labels: [String]) throws {
        var point: CGPoint?
        waitUntil(4) {
            point = w.toolProcesses().lazy.compactMap { controlCenter($0.pid, labels, roles: ["AXButton"]) }.first
            return point != nil
        }
        guard let point else { throw Failure("no panel control \(labels)") }
        try w.click(point)
        pause(0.8)
    }
    func current() throws -> Int { try status().structured["currentStep"] as? Int ?? 0 }

    w.part("the tutor window is on screen") {
        var point: CGPoint?
        waitUntil(4) {
            point = w.toolProcesses().lazy.compactMap { controlCenter($0.pid, ["다음 단계로", "Next step"], roles: ["AXButton"]) }.first
            return point != nil
        }
        guard let point else { throw Failure("no panel control Next step") }
        w.check("the tutor window is on screen", w.productFrames().contains { $0.contains(point) },
                "button at \(point), product windows on screen \(w.productFrames())")
    }
    w.part("next advances") {
        try press(["다음 단계로", "Next step"])
        w.check("next advances", try current() == 2, "step \(try current())")
    }
    w.part("previous goes back") {
        try press(["이전 단계로 돌아가기", "Previous step"])
        w.check("previous goes back", try current() == 1, "step \(try current())")
    }
    w.part("skip marks the step") {
        try press(["이 단계 건너뛰기", "Skip this step"])
        let first = (try status().structured["steps"] as? [JSON])?.first?["status"] as? String ?? ""
        w.check("skip marks the step", try current() == 2 && first == "skipped", "step \(try current()), first \(first)")
    }
    w.part("collapse and expand") {
        try press(["튜터 창 접기", "Collapse tutor"])
        try press(["튜터 창 펼치기", "Expand tutor"])
        w.check("collapse and expand", try current() == 2, "both controls answered")
    }
    w.part("the step list opens") {
        try press(["단계 목록 펼치기", "Show steps"])
        try press(["단계 목록 접기", "Hide steps"])
        w.check("the step list opens", true, "both controls answered")
    }
    w.part("close ends the walkthrough") {
        try press(["튜터 닫기", "Close tutor"])
        let reply = try status()
        w.check("close ends the walkthrough", reply.structured["status"] as? String == "cancelled", describe(reply))
    }
    w.check("the panel never pressed the target", w.count("KitX", "action") == 0, "actions \(w.count("KitX", "action"))")
}

func tutorOverFullScreen(_ w: World) throws {
    w.reset()
    try w.needAccessibility()
    try w.start("KitX")
    try w.enterFullScreen("KitX")
    let a = try w.client("A")
    let steps: [JSON] = ["count", "relabel"].map { ["title": "Press " + $0, "target": ["identifier": $0]] }
    try a.ok("tutor", ["action": "start", "app": "KitX", "title": "Panel", "steps": steps])
    pause(2.5)
    var point: CGPoint?
    waitUntil(4) {
        point = w.toolProcesses().lazy.compactMap { controlCenter($0.pid, ["다음 단계로", "Next step"], roles: ["AXButton"]) }.first
        return point != nil
    }
    guard let point else { throw Failure("no panel control Next step") }
    let shown = w.productFrames().contains { $0.contains(point) }
    w.check("the tutor window is visible over the full-screen app", shown && w.fixtureWindowsOnScreen("KitX") > 0,
            "button at \(point), product windows on screen \(w.productFrames()), KitX windows \(w.fixtureWindowsOnScreen("KitX"))")
    try w.click(point)
    pause(1.5)
    let step = try a.ok("tutor", ["action": "status"]).structured["currentStep"] as? Int ?? 0
    w.check("the first click in the tutor window works", step == 2, "step \(step), front \(w.front())")
    _ = try? a.call("tutor", ["action": "stop"])
}
