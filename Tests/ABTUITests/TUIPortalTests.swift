import ABCore
import ABProtocol
import ABTUI
import TerminalUI
import Testing

@Suite struct TUIPortalTests {
    @Test(arguments: [BrowserTUIMode.reader, .semantic, .pixel])
    func toggleRequiresControlAndKeepsTheView(mode: BrowserTUIMode) {
        var state = TUIFixtures.state(.populated)
        state.mode = mode
        let key = TerminalUI.KeyPress(key: .character("w"))
        #expect(state.handle(key) == .handled())
        #expect(state.status == "take over first: press t")
        for verb in ["portal", "window"] {
            #expect(TUICommandLine.parse(verb, rows: []) == .intent(.portal))
            #expect(TUICommandLine.parse(verb + " extra", rows: []) == .failure("\(verb) takes no argument"))
            state.prompt = .command
            state.promptText = verb
            #expect(state.submitPrompt().isEmpty)
            #expect(state.status == BrowserTUIState.takeoverHint)
        }
        TUIFixtures.takeControl(of: &state)
        #expect(state.handle(key) == .handled([.portal]))
        for verb in ["portal", "window"] {
            state.prompt = .command
            state.promptText = verb
            #expect(state.submitPrompt() == [.portal])
        }
        #expect(state.mode == mode)
    }

    @Test func helpFitsAndDescribesBothWaysToToggle() {
        #expect(TUIHelp.lines.allSatisfy { $0.count <= 76 })
        #expect(TUIHelp.lines.contains("  w              page in a Mac window: the gate, or the whole page"))
        #expect(TUIHelp.lines.contains("  portal  window            open or close the page window (w)"))
    }

    @Test func localWindowPolicy() {
        #expect(TUIPortalPolicy.isAllowed(environment: [:]))
        for flag in ["1", "true", "TRUE", "yes", "YeS"] {
            #expect(!TUIPortalPolicy.isAllowed(environment: ["BROWSERHUB_NO_PORTAL": flag]))
        }
        for key in ["SSH_CONNECTION", "SSH_TTY"] {
            #expect(!TUIPortalPolicy.isAllowed(environment: [key: "remote", "BROWSERHUB_NO_PORTAL": "0"]))
            #expect(TUIPortalPolicy.isAllowed(environment: [key: "", "BROWSERHUB_NO_PORTAL": "false"]))
        }
    }

    @Test func gateProgressSurvivesUnreadablePagesAndResetsWhenAGateReturns() {
        var state = TUIFixtures.state(.gate)
        let gate = GateInfo(kind: .auth, marker: "login", tab: .first)
        var status = ControlStatusResult(
            session: .default, state: .humanControl(owner: TUIFixtures.owner, preTakeoverURL: ""),
            heldBy: TUIFixtures.owner, liveGateChecked: false)
        state.apply(control: status)
        #expect(state.lease.gate?.kind == .captcha && !state.lease.gateCleared)
        status.liveGateChecked = true
        state.apply(control: status)
        #expect(state.lease.gateCleared && state.lease.gate == nil)
        status.liveGate = gate
        state.apply(control: status)
        status.liveGate = nil
        status.liveGateChecked = false
        state.apply(control: status)
        #expect(state.lease.liveGate == gate && !state.lease.gateCleared)
        status.liveGateChecked = true
        state.apply(control: status)
        #expect(state.lease.gateCleared && state.lease.liveGate == nil)
        #expect(state.banner?.text == "AUTH CLEARED · press h to hand back to agent")
    }
}
