import ABChromium
import ABCore
import ABSystem
package import BrowserKit
import Foundation
package import HubCatalog

/// `help` of the old list, and what a process without a running service knows about the state.
public enum BrowserHelp {
    /// The names of the new list stay out: a client of this one has no way to call them.
    private static let entries = BrowserCatalog.entries.filter { $0.lists != [.new] && $0.about != [.new] }
    package static let catalog = Catalog(entries.map { entry in
        // What the browser cannot do is missing here too, and it comes before the commands of the shell.
        entry.with { missing in
            guard missing.kind == .unsupported else { return }
            missing.about = [.browserHub, .browserCommand]
            if let words = BrowserCatalog.shellWays[missing.action] {
                missing.nearest = .command(words, on: .browserCommand)
            } else if case .call(let call, on: .new)? = missing.nearest {
                missing.nearest = .call(old(call), on: .browserHub)
            }
        }
    }, appVersion: BuildIdentity.version, summaries: ["browser": BrowserCatalog.summary])

    /// The old names write the two backends under a key of their own.
    private static func old(_ call: Call) -> Call {
        Call(call.tool, BackendKind.allCases.reduce(call.arguments) { text, kind in
            text.replacingOccurrences(of: "\"engine\":\"\(kind.rawValue)\"", with: "\"backend\":\"\(kind.rawValue)\"")
        })
    }

    private static let searchable = catalog.indexed(on: .browserHub)

    /// The result of `help`. It never starts a browser or a service and never asks a person.
    package static func answer(_ arguments: [String: Any], _ probe: BrowserProbe) -> [String: Any] {
        let state = BrowserState(probe, on: .browserHub)
        // An old client sends null for what it leaves out.
        let input = arguments.filter { !($0.value is NSNull) && !$0.key.hasPrefix("_") }
        do {
            let source = input["query"] == nil ? catalog : searchable
            let text = try source.with { state.live($0) }.help(input, on: .browserHub)
            return ["content": [["type": "text", "text": text]]]
        } catch {
            return ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
        }
    }

    /// What any process sees without the service, which alone knows its sessions and its permissions. `executable` is
    /// its program, which the extension must accept. Without one it is the program of this process.
    package static func local(environment: [String: String], home: BrowserHome, pin: String? = nil,
                              executable: String? = nil, _ patience: Patience) -> BrowserProbe {
        var probe = BrowserProbe()
        probe.start { start(environment: environment, home: home.folder.path, pin: pin) }
        probe.pin = {
            guard pin?.isEmpty == false else { return nil }
            guard case .failure(let refusal) = start(environment: environment, home: home.folder.path, pin: pin) else {
                return nil
            }
            return refusal
        }
        probe.extensions = {
            patience.ask("extensions") {
                ExtensionEngines(home: home).profileConnections(service: executable).map(BrowserProbe.Extension.init)
            }
        }
        probe.hasChrome = BrowserProbe.findsChrome
        return probe
    }

    /// `browserctl` of its own bundle, whose service is another process of the same program.
    package static func standalone(_ patience: Patience) -> BrowserProbe {
        local(environment: ProcessInfo.processInfo.environment, home: .standard, patience)
    }

    /// The Chrome that a new session would start. `pin` is the choice of a client, which must be the same one.
    package static func start(environment: [String: String], home: String,
                              pin: String? = nil) -> Result<BrowserProbe.Executable, BrowserProbe.Refusal> {
        let found: BrowserExecutable
        do {
            found = try BrowserLocator.locate(explicitPath: nil, environment: environment, home: home) { path in
                FileManager.default.isExecutableFile(atPath: path)
            }
        } catch {
            return .failure(.init(error.message, cure: "The person runs browserctl install"))
        }
        if let pin, !pin.isEmpty {
            let expected = BrowserSettings.real(URL(fileURLWithPath: pin))
            guard expected == BrowserSettings.real(URL(fileURLWithPath: found.path)) else {
                return .failure(.init(
                    "the browser pin \(pin) of this client differs from GestureHub's \(found.path)",
                    cure: "Start the client with the same BROWSERHUB_AUTOMATED_CHROME, or without it"
                ))
            }
        }
        return .success(.init(found.path, isPinned: found.source != .system))
    }
}
