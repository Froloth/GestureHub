import Foundation

/// Capture process defaults at the boundary. Only the device helper inherits the entire environment.
package enum HostEnvironment {
    package static var browser: [String: String] {
        ProcessInfo.processInfo.environment.filter { ["HOME", "PATH", "TMPDIR", "USER"].contains($0.key) }
    }

    package static var customState: Bool {
        ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"]?.isEmpty == false
    }

    package static func deviceHelper(buildRoots: [String]) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["GESTUREHUB_BUILD_ROOTS"] = buildRoots.joined(separator: ":")
        return environment
    }
}
