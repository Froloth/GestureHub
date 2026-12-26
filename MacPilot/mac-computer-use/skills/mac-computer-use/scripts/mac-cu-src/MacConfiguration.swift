import Foundation

/// The host supplies paths explicitly. The Mac contract has its own version, independent of the host bundle.
public struct MacConfiguration: Equatable, Sendable {
    public static let contractVersion = "3.3.0"
    static var productionSupport: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/mac-cu")
    }

    let hosted: Bool
    let application: URL
    let resources: URL
    let executable: URL
    let helper: URL
    let support: URL
    let version: String
    let identifier: String
    let overlayRoot: URL
    var displayName: String { hosted ? "GestureHub" : "mac-cu" }
    var liveEvents: Bool { support.standardizedFileURL.path == Self.productionSupport.standardizedFileURL.path }
    var socket: URL { support.appendingPathComponent("daemon.sock") }
    var modes: URL { support.appendingPathComponent("modes.json") }
    var savedAllow: URL { support.appendingPathComponent("always-allow.txt") }
    var bundledAllow: URL { resources.appendingPathComponent("always-allow.txt") }
    var companion: URL { support.appendingPathComponent("companion-v1.sock") }
    var sockets: URL { support.appendingPathComponent("chrome-sockets") }
    var chromeExtension: URL { support.appendingPathComponent("chrome-extension") }
    var browserProfile: URL { support.appendingPathComponent("browser-profile") }

    public init(application: URL, resources: URL, executable: URL, helper: URL, identifier: String,
                support: URL? = nil) {
        hosted = true
        self.application = application
        self.resources = resources
        self.executable = executable
        self.helper = helper
        self.identifier = identifier
        self.support = support ?? Self.productionSupport
        overlayRoot = support ?? FileManager.default.temporaryDirectory
        version = Self.contractVersion
    }

    #if !canImport(HubApproval)
    /// Only the standalone shell and its command-line probes infer these values from the process.
    static let standalone = MacConfiguration(bundle: .main, argv0: CommandLine.arguments[0])
    private init(bundle: Bundle, argv0: String) {
        hosted = false
        application = bundle.bundleURL
        executable = bundle.executableURL ?? URL(fileURLWithPath: argv0)
        helper = executable
        resources = bundle.resourceURL ?? executable.deletingLastPathComponent()
        support = Self.productionSupport
        overlayRoot = FileManager.default.temporaryDirectory
        version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        identifier = bundle.bundleIdentifier ?? ""
    }
    #endif
}

/// Process-wide paths cannot change underneath a queued request, running script or native host.
final class MacConfigurationSlot {
    static let process = MacConfigurationSlot()
    private let lock = NSLock()
    private var configured: MacConfiguration?
    enum ConfigurationError: Error { case alreadyConfigured }

    func install(_ value: MacConfiguration) throws {
        try lock.withLock {
            guard configured == nil || configured == value else { throw ConfigurationError.alreadyConfigured }
            configured = value
        }
    }

    var value: MacConfiguration? { lock.withLock { configured } }
}

var macConfiguration: MacConfiguration {
    if let configured = MacConfigurationSlot.process.value { return configured }
    #if canImport(HubApproval)
    preconditionFailure("Configure the Mac area before using its paths.")
    #else
    return .standalone
    #endif
}
