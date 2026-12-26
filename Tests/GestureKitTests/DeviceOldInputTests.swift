import Foundation
import GestureCore
import HubCatalog
import Testing
import XPC
@testable import GestureAutomationServer
@testable import PhysicalDeviceKit

/// No fake HID connection can be installed. Stop at the packet constructor and never open a connection.
struct DeviceOldInputTests {
    @Test func touches() throws {
        for point in [["x": 40, "y": 25], ["x1": 40, "y1": 25]] {
            var input: [String: Any] = point
            input["action"] = "swipe"
            input["x2"] = 4
            input["y2"] = 5
            let args = try ServedList(GestureMCPServer.catalog, on: .simulator).check("physical", input).arguments
            let start = try CGPoint(x: args.require("x", as: Double.self), y: args.require("y", as: Double.self))
            let unit = try PhysicalDeviceManager.normalized(start.x, start.y, in: CGSize(width: 80, height: 100))
            let packet = PhysicalHIDMessage.touch(unit, phase: 0)
            let payload = try #require(xpc_dictionary_get_dictionary(packet, "payload"))
            let first = try #require(xpc_dictionary_get_dictionary(payload, "pointOne"))
            #expect(xpc_dictionary_get_double(first, "x") == 0.5)
            #expect(xpc_dictionary_get_double(first, "y") == 0.25)
        }
    }

    @Test func buttonsAndKeyboard() throws {
        let buttons: [(PhysicalButton, UInt64)] = [(.home, 64), (.lock, 48), (.side, 48), (.volumeUp, 233), (.volumeDown, 234)]
        #expect(Set(buttons.map(\.0)) == Set(PhysicalButton.allCases))
        for (button, usage) in buttons {
            let packet = PhysicalHIDMessage.button(button, down: true)
            let payload = try #require(xpc_dictionary_get_dictionary(packet, "payload"))
            #expect(xpc_dictionary_get_uint64(payload, "usageCode") == usage)
            #expect(xpc_dictionary_get_uint64(payload, "state") == 1)
        }
        let strokes = Keyboard.strokes(for: "aZ")
        #expect(strokes.map(\.shift) == [false, true])
        let codes = try strokes.map { stroke in
            let packet = PhysicalHIDMessage.key(usage: UInt64(stroke.usage), down: false)
            let payload = try #require(xpc_dictionary_get_dictionary(packet, "payload"))
            return xpc_dictionary_get_uint64(payload, "usageCode")
        }
        #expect(codes == [4, 29])
    }
}
