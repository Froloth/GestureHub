public import Foundation
public import HubCatalog
public import HubCore

public struct Versions: Codable, Equatable, Sendable {
    public var wire = 1
    public var app: String
    public var catalog = Catalog.version

    public init(app: String) { self.app = app }

    public var description: String { "GestureHub \(app), catalog \(catalog), protocol \(wire)" }

    public func older(than client: Self) -> Bool {
        app.compare(client.app, options: .numeric) == .orderedAscending
    }
}

public struct Hello: Codable, Sendable {
    public var versions: Versions
    public var startedAs = "gesturectl"
    public var owner: String
    public var areas: String?
    public var legacy: Bool
    public var identity = AgentIdentity.detectedFromEnvironment()
    public var directory = FileManager.default.currentDirectoryPath
    public var buildRoots: [String]
    public var browserHome: String?
    public var browser: Browser?

    public struct Browser: Codable, Sendable {
        /// An idle worker may not yet have taken the first frame. Keep all calls within its inbox.
        package static let maxOutstanding = 16
        public var pin: String?
        public var allow: [String]?
        public var deny: [String]?
        public var noEval: Bool?
        public var starts: Bool?
        /// Only `browserctl portal` sets it: this connection asks for a window of the app and for nothing else.
        package var portal: Bool?

        public init(starts: Bool?) { self.starts = starts }
    }

    public var tokens: [String] = []
    public var handoff: Bool?

    public init(versions: Versions, owner: String, legacy: Bool = false) {
        self.versions = versions
        self.owner = owner
        self.legacy = legacy
        let environment = ProcessInfo.processInfo.environment
        buildRoots = (environment["GESTUREHUB_BUILD_ROOTS"] ?? "").split(separator: ":").map { root in
            URL(fileURLWithPath: String(root)).standardizedFileURL.path
        }
        if let path = environment["BROWSERHUB_HOME"], !path.isEmpty { browserHome = path }
    }

    /// The tool list of the client. An area that this version does not know gives the usual list, never an error.
    public var list: ToolList { Self.list(areas: areas, legacy: legacy) }

    public static func list(areas: String?, legacy: Bool) -> ToolList {
        if legacy { return .legacy }
        return areas == "simulator" ? .simulator : .new
    }
}

public enum HostUpdate: Equatable, Sendable {
    case connect
    case replace
    case serveLocally

    public static func decide(client: Versions, host: Versions?, hasWindow: Bool) -> Self {
        if let host, !host.older(than: client) { return .connect }
        return hasWindow ? .serveLocally : .replace
    }
}

public struct Welcome: Codable, Sendable {
    public let versions: Versions
    public let connection: ConnectionID
    public let refusal: String?
    /// nil means this peer cannot report partial resumes.
    public let refusedTokens: [String]?

    public init(versions: Versions, connection: ConnectionID, refusal: String? = nil, refusedTokens: [String]? = nil) {
        self.versions = versions
        self.connection = connection
        self.refusal = refusal
        self.refusedTokens = refusedTokens
    }
}

public struct HubReply: Codable, Sendable {
    public let response: Data
    public let tokens: [String]?

    public init(_ response: Data, tokens: [String]? = nil) {
        self.response = response
        self.tokens = tokens
    }
}
