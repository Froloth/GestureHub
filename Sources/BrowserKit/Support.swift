// Moved from mac-pilot 6965390 mac-cu-src/Support.swift and Browser.swift (see THIRD_PARTY_NOTICES.md).
import ABCore
import Foundation

/// The error every BrowserKit call throws. Callers branch on `kind`; `message` is the text the tool shows.
public struct BrowserError: Error, Equatable, CustomStringConvertible {
    public enum Kind: String, Sendable {
        /// The request is missing an argument or names an unknown action.
        case invalidRequest
        /// BrowserKit refused before sending input or connecting (covered element, foreign endpoint).
        case refused
        /// The selected tab is gone; use tabs, open or select_tab.
        case missingTab
        /// The engine is not available in this build or this host.
        case unsupported
        /// The browser could not be started, reached or stopped.
        case browser
        /// The page threw a JavaScript error.
        case javascript
        /// The page did not become ready in time.
        case timeout
        /// Another session holds the engine and the wait ran out.
        case busy
    }
    public let kind: Kind
    public let message: String
    /// Input that the action had already sent when it stopped (for example "clicked element 1"); empty when it sent none.
    public var sent: [String] = []
    /// The engine's error code, such as "stale_ref" or "human_required", when a hosted engine gave one.
    public var code: String?
    public init(_ kind: Kind, _ message: String, sent: [String] = [], code: String? = nil) {
        (self.kind, self.message, self.sent, self.code) = (kind, message, sent, code)
    }
    /// The command left the transport. Only the caller knows whether this was a read or an action.
    package var commandDispatched = false
    /// The transport refused a world ID before the script could run.
    package var contextMissing = false
    /// UTF-8 JSON object carrying engine error details (such as `handoff`) across the BrowserKit boundary.
    package var detailsJSON: Data?

    /// Decode a remote debugger failure before adding the human-readable method prefix.
    mutating func debuggerFailure(_ method: String, number: Int?, reason: String) {
        guard method == "Runtime.evaluate", kind == .browser else { return }
        if let number, ABError.rejectsContext(method: method, code: number, reason: reason) {
            contextMissing = true
        } else if reason == "Execution context was destroyed." {
            commandDispatched = true
        }
    }

    func afterDispatch(_ action: String, result: String? = nil, menu: Bool = false) -> Self {
        let note: String
        if let result { note = result }
        else if action == "click" { note = "Sent click input. A dialog may be open." }
        else if menu { note = "The selection may have changed. Read the page." }
        else if action == "js" { note = "JavaScript ran and may have changed the page." }
        else { note = "Sent \(action) input. Check the page before retrying." }
        return Self(kind, note + "\n\n" + message, sent: [action], code: code)
    }

    /// The action stopped after some of its steps. They went out and stay.
    func afterSteps(_ action: String, _ steps: [String]) -> Self {
        Self(kind, message + " Already sent in this \(action): \(steps.joined(separator: ", ")).", sent: steps, code: code)
    }

    /// The command went out and no answer came. The browser may have done it.
    func withoutAnswer(_ action: String) -> Self {
        Self(kind, message + " The effect is uncertain. Read the page or the tabs before you retry.",
             sent: [action], code: "effect_unknown")
    }

    /// The client is gone. Nothing more of the call may reach a browser.
    public static let connectionEnded = Self(.refused, "The connection ended before this call finished.", code: "interrupted")

    public static func noHistory(_ action: String) -> Self {
        let direction = action == "back" ? "earlier" : "later"
        return Self(.refused, "No \(direction) page; nothing changed.", code: "no_history")
    }
    public var description: String { message }
}

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String? { self[key] as? String }
    func int(_ key: String) -> Int? {
        guard let n = self[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return self[key] as? Int
    }
    func dbl(_ key: String) -> Double? {
        guard let n = self[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue
    }
    func bool(_ key: String) -> Bool? { self[key] as? Bool }
    func dict(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
    func dicts(_ key: String) -> [[String: Any]]? { self[key] as? [[String: Any]] }
}

func parseJSONDict(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
func encodeJSON(_ value: Any) -> Data? { try? JSONSerialization.data(withJSONObject: value) }

/// A JavaScript string literal for `text`.
public func jsString(_ text: String) -> String { String(String(decoding: encodeJSON([text])!, as: UTF8.self).dropFirst().dropLast()) }

/// The tool's text for a JavaScript value: strings as they are, everything else as pretty JSON.
public func json(_ value: Any?) -> String {
    guard let value, !(value is NSNull) else { return "null" }
    if let text = value as? String { return text }
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .withoutEscapingSlashes]) else { return "\(value)" }
    return String(decoding: data, as: UTF8.self)
}

func listing(_ header: String, _ lines: [String]) -> String { header + "\n" + (lines.isEmpty ? "none" : lines.joined(separator: "\n")) }

/// Runs a system tool with a deadline. Returns its exit status (-1 on timeout or launch failure) and standard output.
func runTool(_ path: String, _ args: [String], timeout: Double) -> (status: Int32, output: String) {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in done.signal() }
    guard (try? process.run()) != nil else { return (-1, "") }
    var output = Data()
    let reader = Thread { output = pipe.fileHandleForReading.readDataToEndOfFile(); done.signal() }
    reader.start()
    let end = DispatchTime.now() + timeout
    guard done.wait(timeout: end) == .success, done.wait(timeout: end) == .success else {
        process.terminate(); return (-1, "")
    }
    return (process.terminationStatus, String(decoding: output, as: UTF8.self))
}
