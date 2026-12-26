#if canImport(HubApproval)
import Foundation

/// What the hosted app refuses for the arguments alone, with the code and the lists of the tools. It looks at no app,
/// window or permission, so a server that runs no call can give these answers too.
package enum MacRefusals {
    private static let configuration: MacConfiguration = {
        let app = URL(fileURLWithPath: "/Applications/GestureHub.app"), contents = app.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/GestureHub")
        let value = MacConfiguration(application: app, resources: contents.appendingPathComponent("Resources"),
                                     executable: executable, helper: executable, identifier: gestureHubBundleID)
        // The catalog reads its version there. The slot of the app has its value already and keeps it.
        try? value.configureClient()
        return value
    }()

    /// The text of the refusal on the new list. Nil when the state of the Mac decides.
    package static func text(_ tool: String, _ input: [String: Any]) -> String? {
        let configuration = Self.configuration
        do {
            let args = try checkedArguments(tool, input, on: .new).values
            // A name such as "iPhone Backup" is refused only when no Mac app of that name runs.
            return try refusedTarget(tool, args, configuration: configuration) { target in
                gestureHubRoute(for: target, runningApp: true).map { gestureHubAnswer(target, $0, launch: .running) }
            }.map(text)
        } catch let error as ToolError {
            return text(refusalResult(error.explained(by: tool, input, on: .new), on: .new))
        } catch {
            return "\(error)"
        }
    }

    /// The app asks for each browser with this check first.
    package static func checkBrowser(_ name: String, bundleID: String) throws {
        try checkProtectedTarget(name: name, bundleID: bundleID)
    }

    private static func text(_ result: [String: Any]) -> String {
        (result.dicts("content") ?? []).compactMap { $0.str("text") }.joined(separator: "\n")
    }
}
#endif
