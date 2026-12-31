import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

/// One call of a simulator tool whose arguments are checked. It opens the device of the token and words the results of
/// its list: the old lists keep the texts that they always had.
struct SimulatorCall {
    typealias Output = GestureMCPServer.Output

    /// What a result is worth.
    enum Proof: String {
        /// Read back after the change.
        case verified
        /// Delivered. Nothing shows what the app or the system made of it.
        case sent
        /// Some of the wanted changes were made.
        case partial
        /// Nothing changed.
        case none
    }

    let server: GestureMCPServer
    let list: ToolList
    let cancel: CancellationFlag?

    init(server: GestureMCPServer, cancel: CancellationFlag?) {
        self.server = server
        list = server.list
        self.cancel = cancel
    }

    /// The device of the token. Opened after the arguments were read, so a wrong call never reaches it.
    func device(_ arguments: Arguments, finishing: Bool = false) throws -> DeviceController {
        try server.device(token: arguments.require("token"), finishing: finishing)
    }

    /// Once committed, the request has a result even if a late cancellation arrives before the reply is serialized.
    func finishDelivery(_ operation: String) throws {
        if cancel?.finishDelivery() == false {
            throw GestureHubError("Cancelled after sending \(operation). Its effect was not checked.", code: "unconfirmed")
        }
    }

    // MARK: Results

    /// A call that changed something. The new list says in `effect` what the result is worth. A note goes to every list.
    func done(_ proof: Proof, _ text: String, _ korean: String = "", _ data: [String: Any] = [:],
              unchecked: String = "whether the app reacted", note: String? = nil) -> Output {
        var output: Output
        if list == .legacy {
            output = .text(korean)
        } else if data.isEmpty {
            output = .text(text)
        } else {
            output = .object(data, summary: list == .new ? text : nil)
        }
        if list == .new {
            let isOpen = proof == .sent || proof == .partial
            if data.isEmpty {
                output.appendText("effect: \(proof.rawValue)" + (isOpen ? "; not checked: \(unchecked)" : ""))
            } else {
                output.data?["effect"] = proof.rawValue
                if isOpen { output.data?["not_checked"] = unchecked }
            }
        }
        if let note { add(note, as: "note", to: &output) }
        return output
    }

    /// Some clients show only `structuredContent` when there is one, so the new list has the text there too.
    func add(_ text: String, as key: String, to output: inout Output) {
        output.appendText(text)
        if list == .new, output.data != nil { output.data?[key] = text }
    }

    /// Values that were read.
    func value(_ data: [String: Any], summary: String? = nil) -> Output {
        list == .legacy ? .text(GestureMCPServer.compactJSON(data)) : .object(data, summary: summary)
    }

    /// Adds what changed in the accessibility tree, when the caller asked for it.
    func describing(_ arguments: Arguments, _ device: DeviceController, _ output: Output) throws -> Output {
        guard try arguments.require("describe") else { return output }
        let delay = UInt64(SimulatorLimits.describeDelay * 1_000_000_000)
        GestureRunner.sleep(until: DispatchTime.now().uptimeNanoseconds + delay, cancel: cancel)
        if cancel?.isCancelled == true { return output }
        var out = output
        do {
            add(try server.describe(device), as: "accessibility", to: &out)
        } catch {
            add("AX unavailable: \(error.localizedDescription)", as: "accessibility", to: &out)
        }
        return out
    }
}

extension Arguments {
    func point(_ x: String = "x", _ y: String = "y") throws -> NPoint { NPoint(try require(x), try require(y)) }

    /// A parameter of a closed set that is required or has a default.
    func choice<T>(_ key: String, as type: T.Type = T.self) throws -> T
    where T: RawRepresentable, T.RawValue == String {
        guard let value = try option(key, as: type) else {
            return try require(key, as: type) // Names the missing key.
        }
        return value
    }

    /// The scenario that the parser has checked. The file can be another one by now.
    func scenario(_ key: String) throws -> Scenario { try JSONDecoder().decode(Scenario.self, from: document(key).data) }

    func file(_ key: String) throws -> URL { URL(fileURLWithPath: try require(key)) }

    /// The languages of `languages` as Vision names them. An unknown one is an error, because Vision then reads nothing and says nothing.
    func languages(for entry: Entry) throws -> [String]? {
        guard let tags: [String] = try value("languages") else { return nil }
        if let known = try SimulatorOCR.languages(for: tags) { return known }
        throw InputError("languages", "\(tags.joined(separator: ", ")) has an unknown language",
                         valid: try SimulatorOCR.supportedLanguages(), help: entry.helpCall)
    }

    /// The element that `target` describes.
    func target() throws -> SimulatorAXQuery? {
        guard let target: Arguments = try value("target") else { return nil }
        return SimulatorAXQuery(label: try target.value("label"), identifier: try target.value("identifier"),
                                value: try target.value("value"), role: try target.value("role"),
                                index: try target.value("index"), text: try target.value("text"),
                                exact: try target.require("exact"))
    }
}
