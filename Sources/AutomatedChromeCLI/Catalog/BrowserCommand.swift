package import ABCore
package import ABProtocol
import BrowserKit
import Foundation
package import HubCatalog
import HubCLI

/// Only a checked page variant can produce a request. No client-supplied RPC names or passthrough keys.
package struct BrowserCommand: Sendable {
    package let name: String
    package let session: SessionID
    package let method: RPCMethod
    package let params: [String: JSONValue]

    package var helpCall: String { Self.entry.variantHelp(name) }

    private static let commands = ChromeCommands.all.filter { $0.guide.access == .page }
    private static let entry = BrowserCatalog.command(ChromeCommands.all)

    package init(_ input: [String: Any], served: ServedList? = nil) throws {
        let arguments: Arguments
        do {
            arguments = try served?.check("browser", input).arguments ?? Arguments(input, for: Self.entry)
        } catch {
            throw Self.explain(error, input)
        }
        try self.init(arguments: arguments)
    }

    init(arguments: Arguments) throws {
        let selector = try arguments.require("command", as: String.self)
        name = selector
        guard let command = Self.commands.first(where: { $0.commandName == selector }),
              let first = command.guide.methods.first else {
            throw InputError("command", "Choose a Chromium page command", help: Self.entry.helpCall)
        }
        do {
            session = try SessionID(arguments.require("session"))
            var values = try command.parameters(arguments)
            values["session"] = .string(session.rawValue)
            method = try Self.translate(first, &values)
            try CommandCatalog.validate(.object(values), for: method)
            try Self.validate(method, .object(values))
            params = values
        } catch let error as ABError {
            throw InputError("command " + name, Self.guidance(error, command: name),
                             help: Self.entry.variantHelp(name))
        }
    }

    /// CLI messages may quote all or part of a selector, key or header. Choose advice without caller data.
    private static func guidance(_ error: ABError, command: String) -> String {
        let details = error.details ?? [:]
        if details["tab"] != nil { return "Use a tab id such as t1 from browser command tab list." }
        if details["session"] != nil { return "Use 1-64 characters from A-Z, a-z, 0-9, . _ - without a leading dot." }
        if details["key"] != nil { return "Use a key such as Enter, Tab, Escape or Shift+Tab." }
        if details["target"] != nil { return "Use @eN from snapshot, css=selector, text=substring or role=button." }
        if details["url"] != nil { return "Use an HTTP or HTTPS URL, or about:blank." }
        if details["path"] != nil { return "Use an absolute file path without parent directory steps." }
        if command == "events" {
            return "Choose kinds from " + SessionEventKind.allCases.map(\.rawValue).joined(separator: ", ")
        }
        return "Invalid options. Check the required fields and combinations in help."
    }

    private static func explain(_ error: any Error, _ input: [String: Any]) -> any Error {
        guard let selector = input["command"] as? String else { return error }
        if let guide = Guide.index[selector], guide.access != .page {
            return InputError("command", guide.access.rawValue, nearest: "browserctl " + selector, help: entry.helpCall)
        }
        if ["human input", "humanInput", "control.humanInput", "control human-input"].contains(selector) {
            return InputError("command", "CLI only. Only a person can send human input",
                              nearest: "browserctl tui", help: entry.helpCall)
        }
        if let options = input["options"] as? [String: Any],
           let command = commands.first(where: { $0.commandName == selector }),
           let key = command.spec.parameters.first(where: { field in
               ChromeCommands.terminalOnly.contains(field.propertyName) && options[field.catalogName] != nil
           }) {
            return InputError("options." + key.catalogName, "CLI only. Secret values and terminal options stay local",
                              nearest: "browserctl " + command.guide.name + " --help",
                              help: entry.variantHelp(selector))
        }
        return error
    }

    /// The few choices that do not correspond to the command's first RPC or to a scalar parameter.
    private static func translate(_ first: RPCMethod, _ values: inout [String: JSONValue]) throws -> RPCMethod {
        if values.removeValue(forKey: "mainWorld") == true { values["world"] = "main" }
        switch first {
        case .pageWait:
            let download = values.removeValue(forKey: "download") == true
            let human = values.removeValue(forKey: "condition") != nil
            if download || human {
                values["load"] = nil  // An explicit false is not a condition.
                return human ? .controlWaitHumanDone : .downloadWait
            }
        case .consoleCapture:
            values["enabled"] = .bool(values.removeValue(forKey: "state") == "on")
        case .eventsList:
            if let kinds = values["kinds"]?.stringValue {
                let list = try SessionEventKind.parseList(kinds).map(\.rawValue).sorted()
                values["kinds"] = .array(list.map(JSONValue.string))
            }
        case .pageScreenshot:
            if let path = values["outputPath"]?.stringValue {
                guard path.hasPrefix("/"), !path.utf8.contains(0) else {
                    throw ABError(.invalidArguments, "output must be an absolute path without NUL")
                }
                values["outputPath"] = .string(URL(fileURLWithPath: path).standardizedFileURL.path)
            }
        default: break
        }
        return first
    }

    /// Run the same value checks used by the CLI and RPC readers before a missing session can open.
    private static func validate(_ method: RPCMethod, _ params: JSONValue) throws {
        _ = try CLIValidation.tabID(params["tab"]?.stringValue)
        for key in ["target", "source", "destination"] {
            if let text = params[key]?.stringValue { _ = try ActionTarget(parsing: text) }
        }
        if method != .cookieDelete {
            for key in ["saveAs", "outputPath", "path"] {
                if let path = params[key]?.stringValue { try PathSandbox().validate(path, purpose: key) }
            }
        }
        for file in params["files"]?.arrayValue ?? [] {
            try PathSandbox().validate(file.stringValue ?? "", purpose: "upload")
        }
        try validatePage(method, params)
        try validateSettings(method, params)
    }

    private static func validatePage(_ method: RPCMethod, _ params: JSONValue) throws {
        switch method {
        case .pageOpen, .tabNew:
            if let url = params["url"]?.stringValue { _ = try PageURL(parsing: url) }
        case .pageSnapshot: _ = try params.decode(PageSnapshotParams.self).validated()
        case .pagePress: _ = try KeyPress(parsing: params["key"]?.stringValue ?? "")
        case .pageSelect: _ = try params.decode(PageSelectParams.self).validated()
        case .pageScroll: _ = try params.decode(PageScrollParams.self).scrollRequest()
        case .pageWait: _ = try params.decode(PageWaitParams.self).waitSpec()
        case .pageGet:
            let request = try params.decode(PageGetParams.self)
            try request.property.validate(target: request.target, attribute: request.attribute)
        default: break
        }
    }

    private static func validateSettings(_ method: RPCMethod, _ params: JSONValue) throws {
        switch method {
        case .cookieDelete:
            let request = try params.decode(CookieDeleteParams.self)
            try CookieRecord.validate(name: request.name, value: "")
            if let url = request.url, try PageURL(parsing: url).rawValue == "about:blank" {
                throw ABError(.invalidArguments, "a cookie URL must be http or https")
            }
        case .routeAdd: _ = try params.decode(RouteAddParams.self).routeAction()
        case .emulateUserAgent: try EmulationState.validateUserAgent(params["userAgent"]?.stringValue ?? "")
        default: break
        }
    }
}

extension ChromeCommands {
    private static let wireNames = [
        "gen": "expectedGeneration", "snapshot": "includeSnapshot", "double": "doubleClick",
        "attr": "attribute", "full": "fullPage", "output": "outputPath",
        "pointX": "x", "pointY": "y", "keyArgument": "key"
    ]

    func parameters(_ arguments: Arguments) throws -> [String: JSONValue] {
        guard !optionFields.isEmpty,
              let options = try arguments.value("options", as: Arguments.self) else { return [:] }
        var values: [String: Any] = [:]
        let included = Set(optionFields.map(\.name))
        for field in spec.parameters where !Self.terminalOnly.contains(field.propertyName) {
            guard included.contains(field.catalogName),
                  try options.isSent(field.catalogName) else { continue }
            let name = Self.wireNames[field.propertyName] ?? field.propertyName
            values[name] = try options.require(field.catalogName, as: Any.self)
        }
        if guide.name == "fill", let option = try options.value("option", as: String.self) {
            values["value"] = option
        }
        return try JSONDecoder().decode([String: JSONValue].self, from: JSONSerialization.data(withJSONObject: values))
    }
}
