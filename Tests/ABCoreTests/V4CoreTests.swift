import ABCore
import Foundation
import Testing

@Suite struct V4CoreTests {
    @Test func functionReturnAndInsertKeysParseAndMapToCDP() throws {
        for num in 1...12 {
            let key = try KeyPress(parsing: "F\(num)")
            #expect(key.key == "F\(num)")
            #expect(key.code == "F\(num)")
            #expect(key.windowsVirtualKeyCode == 111 + num)
        }
        let shifted = try KeyPress(parsing: "Shift+F5")
        #expect(shifted.key == "F5")
        #expect(shifted.modifiers == KeyPress.shiftModifier)

        let ret = try KeyPress(parsing: "Return")
        #expect(ret.key == "Enter")
        #expect(ret.code == "Enter")

        let ins = try KeyPress(parsing: "Insert")
        #expect(ins.key == "Insert")
        #expect(ins.code == "Insert")
        #expect(ins.windowsVirtualKeyCode == 45)
    }

    @Test func gateHandoffPayloadEncodesAllThreeChannels() throws {
        for kind in [GateKind.otp, GateKind.payment] {
            let gate = GateSummary(kind: kind, marker: "test:\(kind.rawValue)", tab: "t1", url: "https://shop.test")
            let payload = GateHandoffPayload(session: "shop", profile: "shop", gate: gate, pairedDevices: 2)
            let data = try JSONEncoder().encode(payload)
            let json = try #require(String(bytes: data, encoding: .utf8))
            #expect(json.contains("\"code\":\"human_required\""))
            #expect(json.contains("\"session\":\"shop\""))
            #expect(json.contains("\"profile\":\"shop\""))
            #expect(json.contains("\"kind\":\"\(kind.rawValue)\""))
            #expect(json.contains("browserctl tui --session shop --takeover"))
            #expect(json.contains("browserctl portal --session shop"))
            #expect(json.contains("\"paired_devices\":2"))
            #expect(json.contains("\"available\":true"))
        }

        let offline = GateHandoffPayload(session: "yt", pairedDevices: 0)
        #expect(!offline.channels.remote.available)
        #expect(offline.channels.remote.pairedDevices == 0)
    }
}
