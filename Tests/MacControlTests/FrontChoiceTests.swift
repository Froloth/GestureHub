import AppKit
import HubInput
@testable import MacControl
import Testing

/// The return after a background act. The choice of the person wins over the app that was in front at the start.
@Suite(.serialized) @MainActor
struct FrontChoiceTests {
    struct Case: CustomTestStringConvertible {
        let name: String
        /// The apps that come to the front during the act, in this order.
        let switches: [(app: String, byPerson: Bool)]
        /// The app that the end of the act brings back.
        let back: String?

        var testDescription: String { name }
    }

    private static let target = "com.example.app"
    private static let safari = "com.apple.Safari"

    private static let cases: [Case] = [
        Case(name: "the target comes by itself", switches: [(target, false)], back: "Editor"),
        Case(name: "the person changes the app, then the target comes",
             switches: [(safari, true), (target, false)], back: "Safari"),
        Case(name: "the last choice counts",
             switches: [(safari, true), ("com.google.Chrome", true), (target, false)], back: "Google Chrome"),
        Case(name: "an app without a sign is a choice too",
             switches: [(safari, false), (target, false)], back: "Safari"),
        Case(name: "the person goes to the target", switches: [(target, true)], back: nil),
        Case(name: "the target comes, then the person takes it",
             switches: [(target, false), (target, true)], back: nil),
        Case(name: "the person goes away and to the target", switches: [(safari, true), (target, true)], back: nil),
        Case(name: "the person leaves the target", switches: [(target, true), (safari, true)], back: nil)
    ]

    @Test(arguments: cases) func theEndOfAnAct(_ item: Case) throws {
        let call = MacAnswer(id: "test", tool: "act", arguments: MacEffectTests.act(MacEffectTests.save))
        let run = try MacRun(call)
        run.once("performs Press") { mac in
            for step in item.switches { mac.comes(step.app, byPerson: step.byPerson) }
        }
        let answer = try MacEffectTests.answer(of: run)
        let moves = answer.effects.filter { $0.hasPrefix("brings ") }
        let names = ["com.example.app": "Example", "com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome"]
        var apps = item.switches.compactMap { names[$0.app] }
        // An app that is in front already does not come again.
        if apps.count > 1, apps[0] == apps[1] { apps.removeFirst() }
        #expect(moves == (apps + [item.back].compactMap(\.self)).map { "brings \($0) to the front" })
        #expect(answer.text.contains("is in front again") == (item.back != nil))
        if let back = item.back { #expect(answer.text.contains("\(back) is in front again")) }
    }

    /// Two acts on 2 and 3 with 1 in front. The switch comes between their ends.
    @Test(arguments: [true, false]) func aSwitchBetweenTwoEnds(firstEndsFirst: Bool) {
        let (ended, running) = firstEndsFirst ? (pid_t(2), pid_t(3)) : (3, 2)
        struct Switch {
            let app: pid_t
            let byPerson: Bool
            let behind: pid_t
        }
        let all = [Switch(app: 7, byPerson: false, behind: 7), Switch(app: running, byPerson: true, behind: running),
                   Switch(app: running, byPerson: false, behind: 1), Switch(app: ended, byPerson: false, behind: 1),
                   Switch(app: ended, byPerson: true, behind: ended)]
        for item in all {
            let table = BackgroundFront()
            #expect(table.begin(2, front: 1) == 1)
            #expect(table.begin(3, front: 2) == 1)
            table.end(ended)
            #expect(table.app(behind: ended) == nil)
            table.switched(to: item.app, byPerson: item.byPerson)
            #expect(table.app(behind: running) == item.behind, "\(item)")
            // An act that starts now over the target gets the same app.
            #expect(table.begin(5, front: running) == item.behind)
            table.end(5)
            table.end(running)
            // The next act starts without a memory.
            #expect(table.begin(6, front: ended) == ended)
        }
    }

    @Test func aSwitchBeforeBothEnds() {
        let table = BackgroundFront()
        #expect(table.begin(2, front: nil) == nil)
        #expect(table.begin(3, front: 1) == 1)
        table.switched(to: getpid(), byPerson: false)
        #expect(table.app(behind: 2) == nil && table.app(behind: 3) == 1)
        table.switched(to: 7, byPerson: false)
        table.switched(to: 2, byPerson: false)
        table.switched(to: 3, byPerson: false)
        #expect(table.app(behind: 2) == 7 && table.app(behind: 3) == 7)
        table.switched(to: 2, byPerson: true)
        #expect(table.app(behind: 2) == 2 && table.app(behind: 3) == 2)
    }

    struct Click: CustomTestStringConvertible {
        let testDescription: String
        let owner: pid_t?
        let isRegular: Bool
        /// The app that came to the front.
        let app: pid_t
        let isPerson: Bool
    }

    /// 1 is this process, 2 the target of the act, 3 another app, 4 a process that is no regular app.
    private static let clicks: [Click] = [
        Click(testDescription: "the target", owner: 2, isRegular: true, app: 2, isPerson: true),
        Click(testDescription: "a target without a place in the Dock", owner: 4, isRegular: false, app: 4,
              isPerson: true),
        Click(testDescription: "another app", owner: 3, isRegular: true, app: 2, isPerson: false),
        Click(testDescription: "Allow in our panel", owner: 1, isRegular: true, app: 2, isPerson: false),
        Click(testDescription: "our panel, as a menu bar app", owner: 1, isRegular: false, app: 2, isPerson: false),
        Click(testDescription: "our own window", owner: 1, isRegular: false, app: 1, isPerson: true),
        Click(testDescription: "the Dock or the notification centre", owner: 4, isRegular: false, app: 2,
              isPerson: true),
        Click(testDescription: "the Dock, to this app", owner: 4, isRegular: false, app: 1, isPerson: true),
        Click(testDescription: "nobody", owner: nil, isRegular: false, app: 2, isPerson: true)
    ]

    @Test(arguments: clicks) func theAppThatAClickLeadsTo(_ item: Click) {
        #expect(ClickOwner(item.owner, isRegular: item.isRegular, own: 1).leads(to: item.app) == item.isPerson)
    }

    /// A macro calls no mutating function.
    private final class Signs {
        var value: PersonSigns
        init(since start: Double) { value = PersonSigns(since: start) }
        func explains(_ app: pid_t, at now: Double) -> Bool { value.explains(app, at: now) }
        func clicked(_ owner: ClickOwner, at time: Double, front: pid_t?) -> pid_t? {
            value.clicked(owner, at: time, front: front, own: 1)
        }
    }

    /// The act brought its target to the front, and then the person clicks. No switch follows.
    @Test func aClickWhileTheTargetIsInFront() {
        func app(_ owner: ClickOwner, front: pid_t) -> pid_t? {
            Signs(since: 10).clicked(owner, at: 11, front: front)
        }
        #expect(app(.app(2), front: 2) == 2)
        #expect(app(.system, front: 2) == 2, "its Dock icon, its menu, or a target without a place in the Dock")
        #expect(app(.app(2), front: 3) == nil, "its switch follows")
        #expect(app(.app(3), front: 2) == nil, "another app")
        #expect(app(.app(1), front: 1) == nil && app(.system, front: 1) == nil, "this process")
        let signs = Signs(since: 10)
        #expect(signs.clicked(.system, at: 11, front: 2) == 2 && signs.explains(3, at: 11.2), "the Dock, to another")
    }

    /// The switch came first, as measured in a virtual machine: its click arrived later and is older.
    @Test func aClickThatArrivesLate() {
        for owner in [ClickOwner.app(2), .system] {
            let signs = Signs(since: 10)
            #expect(!signs.explains(2, at: 11))
            // Another target raises itself before the click arrives.
            #expect(!signs.explains(3, at: 11.1))
            #expect(signs.clicked(owner, at: 10.75, front: 3) == 2)
        }
        let signs = Signs(since: 10)
        #expect(!signs.explains(2, at: 11))
        #expect(signs.clicked(.app(3), at: 10.75, front: 2) == nil, "a click into another app")
        #expect(signs.clicked(.app(2), at: 11.1, front: 3) == nil, "a click after the switch")
    }

    /// Else the click explains also the next target, which raises itself.
    @Test func oneClickExplainsOneSwitch() {
        let early = Signs(since: 10)
        #expect(early.clicked(.system, at: 11, front: 9) == 9)
        #expect(early.explains(7, at: 11.1) && !early.explains(2, at: 11.2))
        let late = Signs(since: 10)
        #expect(!late.explains(7, at: 11) && late.clicked(.system, at: 10.75, front: 7) == 7)
        #expect(!late.explains(2, at: 11.2))
    }

    @Test func aClickBeforeItsSwitch() {
        let signs = Signs(since: 10)
        // The click on Allow that started the act.
        #expect(signs.clicked(.app(2), at: 9.9, front: 2) == nil && !signs.explains(2, at: 10.1))
        #expect(signs.clicked(.app(2), at: 11, front: 3) == nil && signs.explains(2, at: 11.25))
        #expect(signs.clicked(.app(2), at: 12, front: 3) == nil && !signs.explains(2, at: 13.1), "too old")
        // A panel of ours that closed by its click: the owner is that of the moment of the click.
        #expect(signs.clicked(.app(1), at: 14, front: 3) == nil && !signs.explains(2, at: 14.1))
        signs.value.command = 15
        #expect(signs.explains(2, at: 15.4) && !signs.explains(2, at: 15.6))
    }

    /// The person clicks at the very end, long after the target came to the front.
    @Test func aLateSignAtTheEnd() throws {
        let call = MacAnswer(id: "test", tool: "act", arguments: MacEffectTests.act(MacEffectTests.save))
        let run = try MacRun(call)
        run.once("performs Press") { mac in mac.comes(Self.target, byPerson: false, signAfter: 0.6) }
        #expect(!(try MacEffectTests.answer(of: run)).text.contains("is in front again"))
    }

    /// Events of no window, made here and given to the watch only.
    @Test(.enabled(if: NSWorkspace.shared.frontmostApplication != nil)) func theWatchReportsClicksUntilItsEnd() throws {
        var reports = 0
        let watch = FrontWatch { _, isPerson in reports += isPerson ? 1 : 0 }
        func click(tag: Int64) throws {
            let event = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                             mouseCursorPosition: CGPoint(x: -9000, y: -9000), mouseButton: .left))
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            event.timestamp = UInt64((ProcessInfo.processInfo.systemUptime + 1) * 1_000_000_000)
            watch.clicked(try #require(NSEvent(cgEvent: event)))
        }
        try click(tag: macCuEventTag)
        #expect(reports == 0, "a click of an act")
        try click(tag: 0)
        #expect(reports == 1)
        watch.end()
        try click(tag: 0)
        #expect(reports == 1, "after the end")
    }
}
