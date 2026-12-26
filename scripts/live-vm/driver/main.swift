import AppKit
import ApplicationServices

struct Step {
    let id: String, title: String, run: (World) throws -> Void
}

// The order is the order of a full run. `3a` removes the grants, so it is last.
let steps: [Step] = [
    Step(id: "1", title: "UI probes: tutor-ui, status-item-popover, desktop-e2e", run: uiProbes),
    Step(id: "2", title: "Old daemon and migration", run: oldDaemon),
    Step(id: "3b", title: "Approval ownership", run: approvalOwnership),
    Step(id: "4", title: "Overlapping clients and the mode file", run: overlappingClients),
    Step(id: "5", title: "Interruption of a chain", run: interruption),
    Step(id: "6", title: "Lifecycle: quit and signals", run: lifecycle),
    Step(id: "7", title: "Browser routes (M1 to M3)", run: browserRoutes),
    Step(id: "8", title: "Tutor on a sheet", run: tutorSheet),
    Step(id: "9", title: "Tutor on a retained window", run: tutorRetainedWindow),
    Step(id: "10", title: "Delayed AXPress", run: delayedPress),
    Step(id: "11", title: "Nested editor", run: nestedEditor),
    Step(id: "12", title: "Typed inputs", run: typedInputs),
    Step(id: "13", title: "Separate preferences", run: separatePreferences),
    Step(id: "fullscreen", title: "Approval panel over a full-screen Space", run: fullScreenPanel),
    Step(id: "quit2", title: "A second quit while sessions end", run: secondQuit),
    Step(id: "ownax", title: "Read GestureHub's own process through AX", run: ownAccessibility),
    Step(id: "dock", title: "No Dock icon after the last panel", run: noDockIcon),
    Step(id: "theme", title: "A bad theme file", run: badThemeFile),
    Step(id: "reopen", title: "Reopen Now starts one copy", run: reopenNow),
    Step(id: "signals", title: "Signals with held input", run: signalsWithHeldInput),
    Step(id: "tutorpanel", title: "Tutor panel controls", run: tutorPanelControls),
    Step(id: "tutorfull", title: "Tutor window over a full-screen app", run: tutorOverFullScreen),
    Step(id: "front", title: "The app in front after a background act", run: frontAfterAct),
    Step(id: "clicks", title: "The person's click on the target of a background act (F7)", run: personClicks),
    Step(id: "keyups", title: "Shortcuts in TextEdit and Chrome with key-ups without modifiers", run: keyUps),
    Step(id: "update", title: "The app is replaced under the Chrome extension", run: updateUnderExtension),
    Step(id: "display", title: "The display sleeps while a panel waits", run: displaySleeps),
    Step(id: "lock", title: "The screen locks while a panel waits (revert afterwards)", run: screenLocks),
    Step(id: "launch", title: "Panels by how the app was started (removes the screen recording grant)", run: panelsByLaunch),
    Step(id: "3a", title: "Permission requests (removes the grants)", run: permissionRequests),
    Step(id: "guidefull", title: "Permission guide over a full-screen app (removes a grant)", run: guideOverFullScreen),
]

func requireVirtualMachine() {
    var virtualMachine: Int32 = 0, size = MemoryLayout<Int32>.size
    sysctlbyname("kern.hv_vmm_present", &virtualMachine, &size, nil, 0)
    guard virtualMachine == 1 else { print("not a virtual machine: this runs only in the test machine"); exit(77) }
}

var config = Config()
var arguments = Array(CommandLine.arguments.dropFirst())
var chosen: String?
while !arguments.isEmpty {
    let flag = arguments.removeFirst()
    if flag == "--list" {
        for step in steps { print("\(step.id)\t\(step.title)") }
        exit(0)
    }
    if flag == "--trust" {
        print("accessibility=\(AXIsProcessTrusted()) screenRecording=\(CGPreflightScreenCaptureAccess())")
        exit(0)
    }
    if flag == "--windows" {
        printWindows()
        exit(0)
    }
    if flag == "--korean" {
        requireVirtualMachine()
        koreanTexts("dev.gesturehub.GestureHub")
        exit(0)
    }
    if flag == "--menu" {
        // Opens the status menu of the app, or presses an item of it, for a look by hand.
        requireVirtualMachine()
        let path = arguments.first.map { $0.split(separator: "/").map(String.init) } ?? []
        pressStatusMenu("dev.gesturehub.GestureHub", path)
        exit(0)
    }
    if flag == "--hold-own-reads" {
        config.holdOwnReads = true
        continue
    }
    guard !arguments.isEmpty else { print("\(flag) needs a value"); exit(64) }
    if flag == "--source" {
        requireVirtualMachine()
        // Holds an input source for a while, for a look by hand.
        let id = arguments.removeFirst(), seconds = arguments.isEmpty ? 30 : Double(arguments.removeFirst()) ?? 30
        do { try withSource(id) { note("source \(id)"); pause(seconds) } } catch { note("\(error)"); exit(1) }
        exit(0)
    }
    let value = arguments.removeFirst()
    switch flag {
    case "--focus":
        sampleFocus(count: Int(value) ?? 20, interval: 50)
        exit(0)
    case "--startup":
        // It starts the product, so it is kept to the test machine as the steps are.
        requireVirtualMachine()
        measureStartup(value, count: 5)
        exit(0)
    case "--serve":
        // The local test page for a look by hand. The guest has no web server of its own without Xcode.
        requireVirtualMachine()
        do {
            guard !config.kit.isEmpty else { throw Failure("--serve needs --kit before it") }
            let server = try WebServer(folder: config.kit + "/web")
            note(server.url)
            pause(Double(value) ?? 600)
        } catch { note("\(error)"); exit(1) }
        exit(0)
    case "--step": chosen = value
    case "--tool": config.tool = value
    case "--old": config.old = value
    case "--app": config.app = value
    case "--gesturectl": config.gesturectl = value
    case "--dev-app": config.devApp = value
    case "--fault": config.fault = value
    case "--only": config.only = value
    case "--kit": config.kit = value
    default: print("unknown option \(flag)"); exit(64)
    }
}
guard let step = steps.first(where: { $0.id == chosen }) else { print("choose --step; see --list"); exit(64) }
// A step makes the product send real input and rewrites its saved approvals, so it never runs on a real Mac.
requireVirtualMachine()
guard FileManager.default.isExecutableFile(atPath: config.tool) else { print("no executable at \(config.tool)"); exit(66) }
signal(SIGPIPE, SIG_IGN)

let world = World(config, step: step.id)
let began = Date()
do {
    world.releaseLeftovers()
    try world.clearPrompt()
    try step.run(world)
} catch NeedMissing.missing(let reason) {
    world.notRun(step.title, reason)
} catch {
    world.check("the step ran to its end", false, "\(error)")
}
world.finish()

let states = world.checks.compactMap { $0["status"] as? String }
let status = states.contains("fail") ? "fail"
    : !states.contains("pass") ? "not run"
    : states.contains("not run") ? "partial" : "pass"
emit("result", ["step": step.id, "title": step.title, "status": status, "seconds": Int(Date().timeIntervalSince(began)),
                "checks": world.checks])
