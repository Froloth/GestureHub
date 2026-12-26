import AppKit

// Cases that exist only with the candidate GestureHub.app. None of them ran against mac-cu 3.3.0.

private func appPIDs(_ app: String) -> [pid_t] {
    processes().filter { $0.command.hasPrefix(app + "/Contents/MacOS/GestureHub") }.map(\.pid)
}

private func identifier(_ app: String) -> String {
    NSDictionary(contentsOfFile: app + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String ?? ""
}

func separatePreferences(_ w: World) throws {
    _ = try w.needApp()
    try w.need(w.config.devApp != nil, "needs the development app (--dev-app)")
    try w.need(false, "run scripts/run-dev.sh by hand: the kit does not copy the checkout into the guest")
}

func ownAccessibility(_ w: World) throws {
    try w.needOwnReads()
    w.reset(allow: World.everyTarget + [try w.productIdentifier()])
    let app = try w.needApp()
    run("/usr/bin/open", ["-a", app])
    pause(3)
    let a = try w.client("A")
    let reply = try a.call("get_app_state", ["app": "GestureHub"], timeout: 30)
    w.check("GestureHub's own process can be read through AX", !reply.isError && !reply.text.isEmpty, reply.text)
    let again = try a.call("get_app_state", ["app": "GestureHub"], timeout: 30)
    w.check("a second read answers too", !again.isError, again.text)
}

func badThemeFile(_ w: World) throws {
    w.reset()
    let app = try w.needApp()
    run("/usr/bin/open", ["-a", app])
    pause(3)
    try w.start("KitX")
    let a = try w.client("A")
    try a.ok("get_app_state", ["app": "KitX"])
    let before = appPIDs(app)
    let theme = w.config.run + "/bad.ghtheme"
    try "{ not a theme".write(toFile: theme, atomically: true, encoding: .utf8)
    run("/usr/bin/open", ["-a", app, theme])
    let start = Date()
    var slowest = 0.0
    while Date().timeIntervalSince(start) < 6 {
        let asked = Date()
        _ = try a.call("get_app_state", ["app": "KitX"], timeout: 10)
        slowest = max(slowest, Date().timeIntervalSince(asked))
        pause(0.5)
    }
    w.check("a bad theme file leaves the service responsive", appPIDs(app) == before && !before.isEmpty && slowest < 3,
            "pids \(before) then \(appPIDs(app)), slowest read \(slowest) s")
}

func reopenNow(_ w: World) throws {
    w.reset()
    let app = try w.needApp()
    try w.needAccessibility()
    run("/usr/bin/open", ["-a", app])
    pause(3)
    let domain = identifier(app)
    w.defer_ { run("/usr/bin/defaults", ["delete", domain, "AppleLanguages"]) }
    let before = appPIDs(app)
    guard let pid = before.first else { throw Failure("the app is not running") }
    w.dismissToolsPrompt()
    try w.key("cmd+comma")
    pause(2)
    func press(_ labels: [String], _ roles: [String]) throws {
        var point: CGPoint?
        waitUntil(6) {
            point = controlCenter(pid, labels, roles: roles)
            return point != nil
        }
        guard let point else { throw Failure("no control \(labels) in the settings window") }
        try w.click(point)
        pause(1)
    }
    try press(["앱 언어", "App Language", "시스템 기본값", "System Default"], ["AXPopUpButton"])
    try press(["한국어"], ["AXMenuItem"])
    try press(["지금 다시 열기", "Relaunch Now"], ["AXButton"])
    let replaced = waitUntil(15) { !alive(pid) && !appPIDs(app).isEmpty }
    pause(5)
    let after = appPIDs(app)
    w.check("Reopen Now starts one copy only", replaced && after.count == 1, "before \(before), after \(after)")
}
