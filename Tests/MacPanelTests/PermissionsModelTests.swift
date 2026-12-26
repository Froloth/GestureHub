import AppKit
import HubCore
import MacControl
@testable import MacPanel
import os
import Testing

@MainActor
@Suite(.serialized)
struct PermissionsModelTests {
    @Test(arguments: [
        (Int32(0), AutomationStatus.allowed), (-1743, .denied), (-1744, .notAsked), (-600, .notRunning),
        (-1712, .failed(-1712))
    ])
    func everyAnswerOfMacOSHasItsStatus(code: Int32, status: AutomationStatus) {
        #expect(AutomationStatus(code) == status)
    }

    /// The person changes the switches in System Settings while the app runs.
    @Test func statusFollowsTheSwitches() async {
        let mac = FakeMac(), model = mac.model()
        model.refresh()
        #expect(model.state.access[.accessibility] == .missing && model.state.access[.screenRecording] == nil)
        #expect(await eventually { model.state.access[.screenRecording] == .missing })
        #expect(model.state.missing == [.accessibility, .screenRecording])

        mac.set { $0.accessibility = true; $0.newProcessScreen = true }
        model.perform(.openSettings(.screenRecording))
        #expect(model.state.access[.accessibility] == .allowed)
        #expect(await eventually { model.state.access[.screenRecording] == .needsRestart })
        #expect(model.state.missing.isEmpty && model.state.needsRestart)

        mac.set { $0.screen = true }
        model.refresh()
        #expect(model.state.access[.screenRecording] == .allowed && !model.state.needsRestart)
        mac.set { $0.accessibility = false }
        model.refresh()
        #expect(model.state.missing == [.accessibility])
    }

    private func returnToTheApp() {
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    /// Without a permission screen in sight only the two cheap reads of the menu are made.
    @Test func returningToTheAppReadsWhatIsInSight() async {
        let mac = FakeMac(), model = mac.model()
        model.start()
        #expect(await eventually { mac.values.screenProbes == 1 })
        mac.set { $0.accessibility = true; $0.automation = ["com.apple.Safari": -1744] }
        returnToTheApp()
        #expect(model.state.access[.accessibility] == .allowed)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.state.browsers == nil && mac.values.screenProbes == 1)

        var isVisible = false
        let watch = Task { await model.watch(.everything) { isVisible } }
        defer { watch.cancel() }
        #expect(await eventually { model.state.browsers?.map(\.status) == [.notAsked, .notRunning] })
        let reads = mac.values.automationReads
        returnToTheApp()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(mac.values.automationReads == reads)
        isVisible = true
        returnToTheApp()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(mac.values.automationReads == reads + 2 && mac.values.acts.isEmpty)
    }

    /// Every check starts a process, so waiting for the person ends. A return to the app checks once more.
    @Test func waitingForScreenRecordingEnds() async {
        let mac = FakeMac(), model = mac.model()
        model.start()
        model.perform(.openSettings(.screenRecording))
        for _ in 0..<400 {
            model.refresh(.access)
            try? await Task.sleep(for: .milliseconds(2))
        }
        let probes = mac.values.screenProbes
        #expect(probes > 10 && probes <= PermissionsModel.screenChecks + 1)
        returnToTheApp()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(mac.values.screenProbes == probes)

        model.perform(.request(.screenRecording))
        #expect(await eventually { mac.values.screenProbes == probes + 1 })
        try? await Task.sleep(for: .milliseconds(50))
        returnToTheApp()
        #expect(await eventually { mac.values.screenProbes == probes + 2 })
    }

    /// A view that goes away cancels its watch, which must not read once more.
    @Test func aCancelledWatchReadsNoMore() async {
        let mac = FakeMac(), model = mac.model()
        let watch = Task { await model.watch(.everything) { true } }
        #expect(await eventually { mac.values.automationReads == 2 && model.visibleScope == .everything })
        watch.cancel()
        await watch.value
        try? await Task.sleep(for: .milliseconds(100))
        #expect(mac.values.automationReads == 2 && model.visibleScope == .menu)
    }

    /// A browser can take a minute to answer. Only its own row waits, and its late answer does not undo a newer one.
    @Test func aSlowBrowserHoldsNobodyUp() async {
        let mac = FakeMac(), model = mac.model()
        mac.set { $0.stuck = ["com.apple.Safari"]; $0.automation = ["com.apple.Safari": 0, "com.google.Chrome": -1744] }
        model.refresh(.everything)
        #expect(await eventually { model.state.browsers?.map(\.status) == [nil, .notAsked] })
        mac.set { $0.automation["com.google.Chrome"] = 0 }
        model.refresh(.everything)
        #expect(await eventually { model.state.browsers?.map(\.status) == [nil, .allowed] })
        #expect(mac.values.automationReads == 3)

        mac.set { $0.answer = -1743 }
        model.perform(.requestAutomation(FakeMac.safari))
        mac.person.signal()
        #expect(await eventually { model.state.browsers?.map(\.status) == [.denied, .allowed] })
        mac.slowBrowser.signal()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.state.browsers?.map(\.status) == [.denied, .allowed])
    }

    /// A browser that just opened answers -600. Waiting for it must not count as asking the person.
    @Test func aStartingBrowserIsAskedAboutOnce() async {
        let reads = OSAllocatedUnfairLock(initialState: 0), asks = OSAllocatedUnfairLock(initialState: 0)
        func ask(readyAfter: Int) async -> Int32 {
            await PermissionSystem.askOnceReady(read: {
                reads.withLock { $0 += 1; return $0 > readyAfter ? -1744 : -600 }
            }, ask: {
                asks.withLock { $0 += 1 }
                return -1743
            }, tries: 5, pause: .milliseconds(1))
        }
        #expect(await ask(readyAfter: 3) == -1743)
        #expect(reads.withLock(\.self) == 4 && asks.withLock(\.self) == 1)
        reads.withLock { $0 = 0 }
        #expect(await ask(readyAfter: 99) == -600)
        #expect(reads.withLock(\.self) == 5 && asks.withLock(\.self) == 1)
    }

    private final class Calls { var asked: [MacMenu.Access] = [], menus = 0 }

    /// The floating guide would open System Settings a second time. A request must not even look for it.
    @Test func theLiveRequestShowsNoGuide() {
        let calls = Calls()
        let system = PermissionSystem.live(URL(filePath: "/tmp/Test.app"), launchLock: URL(filePath: "/tmp/none"),
                                           ask: { calls.asked.append($0) }, menu: {
            calls.menus += 1
            return nil
        })
        system.ask(.accessibility)
        system.ask(.screenRecording)
        #expect(calls.asked == [.accessibility, .screenRecording] && calls.menus == 0)
    }

    /// An open window reads again by itself, asks for nothing and stops when it closes.
    @Test func watchingOnlyReads() async {
        let mac = FakeMac(), model = mac.model(), prompts = PermissionGate.shared.promptCount
        var isVisible = true
        let watch = Task { await model.watch(.everything) { isVisible } }
        #expect(await eventually { model.state.browsers != nil })
        mac.set { $0.accessibility = true }
        #expect(await eventually { model.state.access[.accessibility] == .allowed })
        isVisible = false
        try? await Task.sleep(for: .milliseconds(300))
        let reads = mac.values.automationReads
        try? await Task.sleep(for: .milliseconds(2600))
        #expect(mac.values.automationReads == reads)
        watch.cancel()
        #expect(mac.values.acts.isEmpty && PermissionGate.shared.promptCount == prompts)
    }

    @Test func aRequestAsksAndOpensThePane() {
        let mac = FakeMac(), model = mac.model()
        model.perform(.request(.accessibility))
        model.perform(.request(.screenRecording))
        #expect(mac.values.acts == [
            "ask accessibility", "open accessibility", "ask screenRecording", "open screenRecording"
        ])
        #expect(model.problem == nil)
        mac.set { $0.opensSettings = false }
        model.perform(.openSettings(.automation))
        #expect(model.problem == .settingsNotOpened)
        model.perform(.revealApp)
        #expect(model.problem == nil)
    }

    /// macOS waits for the person. A second click asks nothing, and a read does not block on the open question.
    @Test func oneQuestionForEachBrowser() async {
        let mac = FakeMac(), model = mac.model()
        mac.set { $0.automation = ["com.apple.Safari": -1744, "com.google.Chrome": 0] }
        model.refresh(.everything)
        #expect(await eventually { model.state.browsers?.map(\.status) == [.notAsked, .allowed] })
        model.perform(.requestAutomation(FakeMac.safari))
        model.perform(.requestAutomation(FakeMac.safari))
        #expect(model.state.asking == ["com.apple.Safari"])
        let reads = mac.values.automationReads
        model.refresh(.everything)
        #expect(await eventually { mac.values.automationReads > reads })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(mac.values.automationReads == reads + 1)

        mac.set { $0.answer = -1743 }
        mac.person.signal()
        #expect(await eventually { model.state.asking.isEmpty })
        #expect(model.state.browsers?.map(\.status) == [.denied, .allowed] && model.problem == nil)
        #expect(mac.values.acts == ["automation com.apple.Safari"])
    }

    @Test func aBrowserThatDidNotOpenIsNamed() async {
        let mac = FakeMac(), model = mac.model()
        mac.set { $0.answer = -600 }
        mac.person.signal()
        model.perform(.requestAutomation(FakeMac.chrome))
        #expect(await eventually { model.problem == .browserNotOpened("Chrome") })
    }

    @Test func aRestartIsAskedForOnce() {
        let mac = FakeMac(), model = mac.model()
        model.perform(.relaunch(resetting: [.accessibility]))
        #expect(model.isRelaunching)
        model.perform(.relaunch(resetting: PermissionService.allCases))
        model.perform(.request(.accessibility))
        #expect(mac.values.acts == [#"relaunch ["Accessibility"]"#])
    }

    /// One click repairs a grant that does not work. A grant that works, or all of them, is asked about first.
    @Test func onlyAResetThatLosesSomethingAsks() {
        let broken = PermissionsState.fixture(.missing, .missing, [.denied, .notAsked])
        let working = PermissionsState.fixture(.allowed, .needsRestart, [.denied, .allowed])
        for service in PermissionService.allCases {
            #expect(!broken.asksBeforeReset([service]) && working.asksBeforeReset([service]))
        }
        #expect(broken.asksBeforeReset(PermissionService.allCases))
    }

    @Test func theMenuNamesWhatIsMissing() {
        let calm = PermissionsText.menuTitle(.fixture(.allowed, .allowed))
        let one = PermissionsText.menuTitle(.fixture(.allowed, .missing))
        let both = PermissionsText.menuTitle(.fixture(.missing, .missing))
        let restart = PermissionsText.menuTitle(.fixture(.allowed, .needsRestart))
        let accessibility = PermissionsText.access(.accessibility), screen = PermissionsText.access(.screenRecording)
        #expect(one.contains(screen) && !one.contains(accessibility))
        #expect(both.contains(screen) && both.contains(accessibility))
        #expect(Set([calm, one, both, restart]).count == 4 && !calm.contains(screen) && !restart.contains(screen))
    }

    /// System Settings takes a file URL. The drag must not carry a copy of the bundle.
    @Test func theDraggedAppIsItsFile() {
        let app = URL(filePath: "/System/Applications/TextEdit.app")
        let item = AppDragView(app: app).draggingItem(at: .zero)
        let board = NSPasteboard(name: .init("PermissionsModelTests"))
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.writeObjects([app as NSURL]) && (item.item as? NSURL) == app as NSURL)
        #expect(board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]))
    }
}
