import AppKit
@testable import MacControl
import Testing

struct DesktopRepairTests {
    @Test("mac-R12 result") func stopAfterAXTimeout() {
        for name in ["AXPress", "AXShowMenu", "AXSelected on its row"] {
            #expect(clickReply(7, action: name, result: .cannotComplete) ==
                "click 7: \(name) sent; the app has not answered yet")
            #expect(clickReply(7, action: name, result: .success) == "click 7: \(name)")
            for error in [AXError.actionUnsupported, .failure, .attributeUnsupported] {
                #expect(clickReply(7, action: name, result: error) == nil)
            }
        }
    }
}

extension DesktopRepairTests {
    @Test("mac-R10 error") func extremeDesktopNumbers() throws {
        #expect(whole(100.7) == "100" && whole(-1.8) == "-1")
        #expect(whole(1e30) == String(1e30) && whole(-.infinity) == String(-Double.infinity))
        #expect(try wheelDistance(100, pages: 1, forward: true) == -90)
        #expect(throws: ToolError.self) { try wheelDistance(100, pages: 1e12, forward: false) }
        #expect(usableAXFrame(CGPoint(x: CGFloat.infinity, y: 0), .zero) == nil)
        #expect(usableAXFrame(.zero, CGSize(width: 1, height: CGFloat.nan)) == nil)
        #expect(usableAXFrame(.zero, .zero) == .zero)
        #expect(desktopActionData(["pages": -Double.infinity]) == nil)
        #expect(desktopActionData(["pages": 1]) != nil)
    }

    @Test func pictureWindowScale() {
        let session = AgentSession().desktop.session(.current, pid: -8303)
        let first = AXUIElementCreateApplication(-1)
        session.rememberScale(0.5, for: first)
        session.stateWindow = AXUIElementCreateApplication(-2)
        #expect(100 / session.screenshotScale == 100)
        session.rememberScale(1, for: AXUIElementCreateApplication(-2))
        session.stateWindow = first
        #expect(100 / session.screenshotScale == 200)
    }

    @Test("mac-R10 error") func extremeTutorNumbers() throws {
        for number in [42.0, 1.5, 1e30] {
            let value = try TutorExpectation(json: ["kind": "value_equals", "value": number])
            #expect(value.kind == .valueEquals(number == 42 ? "42" : String(number)))
        }
        func rect(_ x: Double) throws -> TutorRelativeRect {
            try TutorRelativeRect(json: ["x": x, "y": -50, "width": 20, "height": 20])
        }
        #expect(throws: TutorInputError.self) { try rect(1e30) }
        #expect(try rect(-50).x == -50)
        var engine = try TutorEngine.start(title: nil, app: "Test", bundleID: nil, steps: [["title": "A"]])
        #expect(throws: TutorInputError.self) { try engine.update(step: .min, patch: ["title": "T"]) }
    }
}

extension DesktopRepairTests {
    @Test("mac-R17 result") func windowScaleHistory() {
        let session = AgentSession().desktop.session(.current, pid: -8303)
        let windows = (1...17).map { AXUIElementCreateApplication(-Int32($0)) }
        for window in windows.prefix(16) { session.rememberScale(0.5, for: window) }
        session.rememberScale(0.25, for: windows[0])
        session.rememberScale(1, for: windows[16])
        #expect(session.scale(for: windows[0]) == 0.25)
        #expect(session.scale(for: windows[1]) == 1)
        #expect(session.scale(for: windows[2]) == 0.5)
    }

    @Test func invalidPageNumber() {
        #expect(json(-Double.infinity) == String(-Double.infinity))
        #expect(json(["v": -Double.infinity]).contains("inf"))
        #expect(json(5) == "5")
        #expect(json([1, 2]).contains("1,"))
        #expect(json(["a": 1]).contains("\"a\" : 1"))
    }

    @Test func invalidReplyID() throws {
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        #expect(!writeLine(writer.fileDescriptor, ["id": -Double.infinity]))
        #expect(writeLine(writer.fileDescriptor, ["id": 7]))
        try writer.close()
        let data = try pipe.fileHandleForReading.readToEnd()
        #expect(data == Data("{\"id\":7}\n".utf8))
    }
}
