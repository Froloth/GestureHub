import GestureAutomationServer
import SimulatorEngine
import Testing

@Test func oneShotKeepsOnlySuccessfulDowns() throws {
    for (command, action) in [("touch", "began"), ("touch", "moved"), ("pointer", "down")] {
        let controller = connectionController("SIM-A")
        defer { controller.closeInput() }
        var input = OneShotInput()
        input.succeeded(command, action: action)
        input.finish(controller)
        try controller.requireOpenInput()
        input.succeeded("touch", action: "ended")
        input.finish(controller)
        #expect(throws: (any Error).self) { try controller.requireOpenInput() }
    }
    let failed = connectionController("SIM-A")
    OneShotInput().finish(failed)
    #expect(throws: (any Error).self) { try failed.requireOpenInput() }
}

@Test func offlineCommandsDoNotOpenAController() {
    let result = OneShotInput.controller(booted: false) {
        Issue.record("Tried to connect to a shut-down simulator")
        return connectionController("SIM-A")
    }
    #expect(result == nil)
}
