import CoreGraphics
import Foundation
import HubInput
import Synchronization
import Testing
@testable import BrowserKit

@Test func browserInputUsesTheSharedTag() throws {
    let desktop = MacDesktop()
    var deliveries: [InputDelivery] = []
    let record: (CGEvent, InputDelivery) -> Void = { event, destination in
        deliveries.append(destination)
        #expect(event.getIntegerValueField(.eventSourceUserData) == macCuEventTag)
    }
    let mouse = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                     mouseCursorPosition: .zero, mouseButton: .left))
    let key = try #require(CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                                   virtualKey: 1, keyDown: true))
    let denied = #expect(throws: BrowserError.self) {
        try desktop.post(mouse, preflight: { false }, recorder: record)
    }
    #expect(denied?.kind == .refused)
    let missing = #expect(throws: BrowserError.self) {
        try desktop.post(nil, preflight: { true }, recorder: record)
    }
    #expect(missing?.kind == .browser)
    #expect(deliveries.isEmpty)
    for event in [mouse, key] {
        try desktop.post(event, preflight: { true }, recorder: record)
    }
    #expect(deliveries == [.hid, .hid])
}

/// macOS can end a process that asks for the keyboard input source off the main thread, and a call runs on its own.
@Test func theInputSourceIsReadFromAWorkerThread() async {
    @Sendable func refusal() -> String? {
        do { try MacDesktop().checkTyping("a"); return nil } catch { return "\(error)" }
    }
    let worker = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
        Thread.detachNewThread { done.resume(returning: refusal()) }
    }
    #expect(await MainActor.run { refusal() } == worker)
}

/// cmd+shift+a makes six events. The person takes the Mac back before event `stop`.
@Test(arguments: 0...6)
func whatIsDownIsLiftedWhenThePersonTakesOver(stop: Int) throws {
    let desktop = MacDesktop(), stroke = try KeyStroke("cmd+shift+a")
    let events = desktop.events(for: stroke), asked = Atomic(0)
    try #require(events.count == 6)
    var posted: [KeyEvent] = []
    let failure: BrowserError? = DesktopInput.$check.withValue({
        if asked.wrappingAdd(1, ordering: .relaxed).oldValue >= stop { throw BrowserError(.refused, "Stopped: user clicked.") }
    }, operation: {
        do {
            try desktop.post(balanced: events, pause: { _ in 0 }, preflight: { true }, recorder: { event, _ in
                posted.append(KeyEvent(type: event.type, code: CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)), flags: event.flags))
            })
            return nil
        } catch { return error as? BrowserError }
    })
    let planned = keyEvents(stroke)
    let lifted = planned.suffix(min(stop, planned.count - stop))
    #expect(posted.map(\.code) == (planned.prefix(stop) + lifted).map(\.code))
    #expect(posted.map(\.type) == (planned.prefix(stop) + lifted).map(\.type))
    #expect((failure == nil) == (stop == 6))
    #expect(failure?.commandDispatched ?? true == (stop > 0))
}

@Test func aPressedButtonIsLiftedWhenThePersonTakesOver() throws {
    let desktop = MacDesktop(), asked = Atomic(0)
    let events = [CGEventType.leftMouseDown, .leftMouseUp].map {
        CGEvent(mouseEventSource: nil, mouseType: $0, mouseCursorPosition: .zero, mouseButton: .left)
    }
    var posted: [CGEventType] = []
    let failure = #expect(throws: BrowserError.self) {
        try DesktopInput.$check.withValue({
            if asked.wrappingAdd(1, ordering: .relaxed).oldValue == 1 { throw BrowserError(.refused, "Stopped: user clicked.") }
        }, operation: {
            try desktop.post(balanced: events, pause: { _ in 0 }, preflight: { true }, recorder: { event, _ in posted.append(event.type) })
        })
    }
    #expect(posted == [.leftMouseDown, .leftMouseUp])
    #expect(failure?.commandDispatched == true)
}
