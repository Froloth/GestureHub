import Foundation
import GestureCore
import HubCatalog
import PhysicalDeviceKit

extension PhysicalAction: CatalogAction {
    /// A call that is over has changed something on the device or in the app. Its answer stays when somebody cancels it
    /// late: a program that reads only `cancelled` would repeat an input that went out.
    static func completedChange(_ checked: CheckedCall?) -> Bool {
        guard let checked, checked.entry.tool == "physical", let action = Self(rawValue: checked.entry.action) else { return false }
        return action.writesDevice || action == .allow || action == .release
    }

    func run(_ arguments: Arguments, on call: SimulatorCall) throws -> GestureMCPServer.Output {
        var output = try call.server.physicalTool(self, arguments)
        guard call.list == .new else { return output }
        let proof: SimulatorCall.Proof
        switch self {
        case .tap, .swipe, .button, .type:
            proof = output.data?["acknowledged"] as? Bool == true ? .sent : .partial
        case .testTap, .testSwipe, .testType, .activate, .start: proof = .sent
        case .list, .allow, .release, .screenshot, .ocr, .testOCR, .status, .describe, .wait, .ping, .stop, .replay: proof = .verified
        }
        if output.data == nil { output.appendText("effect: " + proof.rawValue) }
        else { output.data?["effect"] = proof.rawValue }
        if !entry.effect.unproved.isEmpty { call.add(entry.effect.unproved, as: "not_checked", to: &output) }
        return output
    }
}

/// Both front ends validate the same catalog fields before resolving a running session.
package enum PhysicalXCTestInput {
    case element(PhysicalXCTestSelector)
    case tap(Double, Double)
    case swipe(Double, Double, Double, Double, Double, hold: Double)

    package init(_ action: String, _ args: Arguments) throws {
        switch action {
        case "xctest_tap":
            if let x: Double = try args.value("x") {
                self = try .tap(x, args.require("y"))
            } else if let id: String = try args.value("identifier") {
                self = .element(.identifier(id))
            } else {
                self = try .element(.label(args.require("label")))
            }
        case "xctest_swipe":
            self = try .swipe(args.require("x"), args.require("y"), args.require("x2"), args.require("y2"), args.require("seconds"),
                              hold: args.require("hold"))
        default: throw GestureHubError("Expected xctest_tap or xctest_swipe.")
        }
    }

    package func send(to session: PhysicalXCTestSession) throws -> String {
        let frame: PhysicalAppFrame
        let result: String
        switch self {
        case .element(let selector):
            try session.tap(selector)
            return "Tapped"
        case .tap(let x, let y):
            frame = try session.tap(x: x, y: y)
            result = "Tapped (\(x), \(y))"
        case .swipe(let x, let y, let x2, let y2, let seconds, let hold):
            frame = try session.swipe(x: x, y: y, x2: x2, y2: y2, seconds: seconds, hold: hold)
            result = "Swiped (\(x), \(y)) -> (\(x2), \(y2))"
        }
        return "\(result) in app.frame \(frame.width) x \(frame.height) pt"
    }
}

/// The same points and durations for a command and a session.
package enum PhysicalInput {
    case tap(Double, Double, Double)
    case swipe(CGPoint, CGPoint, Double)
    case button(PhysicalButton, Double)
    case type(String)

    package init(_ action: String, _ args: Arguments) throws {
        switch action {
        case "tap": self = try .tap(args.require("x"), args.require("y"), args.require("seconds"))
        case "swipe": self = try .swipe(args.point().cgPoint, args.point("x2", "y2").cgPoint, args.require("seconds"))
        case "button": self = try .button(args.choice("button"), args.require("seconds"))
        case "type": self = try .type(args.require("text"))
        default: throw GestureHubError("Unknown physical input action.")
        }
    }

    package func send(to id: UUID, using manager: PhysicalDeviceManager) throws -> PhysicalInputReport {
        switch self {
        case .tap(let x, let y, let duration): try manager.tap(deviceID: id, x: x, y: y, holdSeconds: duration)
        case .swipe(let from, let to, let duration): try manager.swipe(deviceID: id, from: from, to: to, seconds: duration)
        case .button(let button, let duration): try manager.press(button, deviceID: id, holdSeconds: duration)
        case .type(let text): try manager.type(text, deviceID: id)
        }
    }
}

extension GestureMCPServer {
    /// The client reads a protected file once. The app retains the physical allowance and checks the document again.
    package static func physicalFileArguments(_ args: [String: Any], on list: ToolList) throws -> [String: Any] {
        let checked = try ServedList(catalog, on: list).check("physical", args)
        let data = try checked.arguments.document("timeline").data
        var result = args
        result.removeValue(forKey: "path")
        if list.isOld { result["timeline"] = String(decoding: data, as: UTF8.self) }
        else { result["timeline"] = try JSONSerialization.jsonObject(with: data) }
        return result
    }
}
