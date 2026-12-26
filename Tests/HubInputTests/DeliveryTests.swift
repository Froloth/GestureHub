import CoreGraphics
@testable import HubInput
import Testing

struct DeliveryTests {
    @Test func tagAndTakeover() throws {
        let untagged = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: true))
        var arbiter = InputArbiter()
        var received: [InputDelivery] = []
        for route in [InputDelivery.hid, .pid(101)] {
            let user = try #require(ObservedInput(type: .keyDown, event: untagged, time: 1))
            #expect(arbiter.observe(user) == .userTakeover("Stopped: user pressed a key."))
            // Source metadata comes from the private source at creation, as it does for posts and lifts.
            let source = try #require(makeMacCuEventSource())
            let event = try #require(CGEvent(keyboardEventSource: source, virtualKey: 1, keyDown: true))
            postMacEvent(event, via: route) { recorded, destination in
                received.append(destination)
                #expect(recorded.getIntegerValueField(.eventSourceUserData) == macCuEventTag)
            }
            let own = try #require(ObservedInput(type: .keyDown, event: event, time: 2))
            #expect(arbiter.observe(own) == .ignore)
        }
        #expect(received == [.hid, .pid(101)])
    }

    /// macOS switches a tap off that is too slow. The tap says so, because nobody saw the person meanwhile.
    @Test func aTapThatWasOffSaysSo() throws {
        let event = try #require(CGEvent(source: nil))
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput, .keyDown] {
            var gaps = 0, decisions = 0
            let tap = InputEventTap(onGap: { gaps += 1 }, onDecision: { _ in decisions += 1 })
            tap.handle(type, event)
            #expect(gaps == (type == .keyDown ? 0 : 1) && decisions == 0)
        }
    }
}

struct LaunchReturnTests {
    /// Chrome (7) starts while app 1 is in front.
    @Test(arguments: [
        ([1, 7], 1), ([1, 1, 7, 7], 1), ([1, 2, 7], 2), ([1, 7, 2, 7], 2), ([1, nil, 7], 1),
        ([1, 2, 2], nil), ([7, 7], nil), ([nil, 7], nil)
    ] as [([Int32?], Int32?)]) func theLastChoiceWins(_ seen: [Int32?], _ expected: Int32?) {
        var now = seen[0], back: Int32?
        var front = LaunchReturn { now }
        for next in seen.dropFirst() {
            now = next
            back = front.look(launched: 7)
        }
        #expect(back == expected)
    }
}
