import ABClient
import ABCore
import ABProtocol
import ABTUI
import Foundation
import HubCLI

struct ReadCommand: ABCommand {
    static let configuration = CommandConfiguration(
        commandName: "read", abstract: CommandCatalog.descriptor(for: .pageRead).summary)
    static let commandName = "read"
    @OptionGroup var options: GlobalOptions

    @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
    var tab: String?

    @Option(name: .long, help: "Structured view: reader, semantic, or both.")
    var view: String?

    @Flag(name: .long, help: "Keep header/nav chrome unfolded instead of focusing main content.")
    var noFocus = false

    @Flag(name: .long, help: "Return only blocks and rows changed since the last read in this generation.")
    var delta = false

    @Option(name: .long, help: "Scope: @eN, @fN, or main.")
    var scope: String?

    @Option(name: .long, help: "Maximum semantic tree depth.")
    var maxDepth: Int?

    @Option(name: .long, help: "Approximate token budget.")
    var maxTokens: Int?

    @Option(name: .long, help: "Timeout in milliseconds.")
    var timeoutMs: Int?

    func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
        let session = try options.sessionID(environment: context.environment)
        let params = PageReadParams(
            session: session, tab: try CLIValidation.tabID(tab), view: view,
            focus: noFocus ? false : nil, delta: delta ? true : nil, scope: scope,
            maxDepth: maxDepth, maxTokens: maxTokens, timeoutMs: try CLIValidation.timeoutMs(timeoutMs))
        let result = try await CLIValidation.withExistingSession(session, in: context) { connection throws(ABError) in
            try await connection.call(.pageRead, params: params, as: ReadEnvelope.self)
        }
        let header = "read gen=\(result.generation) \(result.url) \"\(result.title)\""
        let blocks = result.reader?.blocks.map { "[\($0.id)] \($0.text)" } ?? []
        let rows = result.semantic?.rows.map { "\($0.ref ?? $0.id) \($0.role) \($0.name)" } ?? []
        let body = (blocks + rows).joined(separator: "\n")
        return try CommandOutput(result, text: body.isEmpty ? header : header + "\n" + body)
    }
}

struct MediaCommand: ABCommand {
    static let configuration = CommandConfiguration(
        commandName: "media", abstract: CommandCatalog.descriptor(for: .pageMedia).summary)
    static let commandName = "media"
    @OptionGroup var options: GlobalOptions

    @Argument(help: "Operation: status, play, pause, seek, rate, volume, or mute.")
    var op: String?

    @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
    var tab: String?

    @Option(name: .long, help: "Optional media target (@eN or selector).")
    var target: String?

    @Option(name: .customLong("time-seconds"), parsing: .unconditional, help: "Target time in seconds for seek.")
    var timeSeconds: Double?

    @Option(name: .long, parsing: .unconditional, help: "Playback rate (0.25 to 4.0).")
    var rate: Double?

    @Option(name: .long, parsing: .unconditional, help: "Volume (0.0 to 1.0).")
    var volume: Double?

    @Flag(name: .long, help: "Mute the media element.")
    var muted = false

    @Flag(name: .long, help: "Unmute the media element.")
    var unmuted = false

    @Option(name: .long, help: "Timeout in milliseconds.")
    var timeoutMs: Int?

    func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
        let session = try options.sessionID(environment: context.environment)
        let muteValue: Bool? = muted ? true : (unmuted ? false : nil)
        let params = PageMediaParams(
            session: session, tab: try CLIValidation.tabID(tab), op: op,
            target: try target.map { raw throws(ABError) in try ActionTarget(parsing: raw) },
            timeSeconds: timeSeconds, rate: rate, volume: volume, muted: muteValue,
            timeoutMs: try CLIValidation.timeoutMs(timeoutMs))
        let result = try await CLIValidation.withExistingSession(session, in: context) { connection throws(ABError) in
            try await connection.call(.pageMedia, params: params, as: PageMediaResult.self)
        }
        let lines = result.media.map { item in
            "\(item.kind) paused=\(item.paused) time=\(item.currentTime) rate=\(item.playbackRate) muted=\(item.muted)"
        }
        return try CommandOutput(result, text: lines.isEmpty ? "no media elements" : lines.joined(separator: "\n"))
    }
}

struct TranscriptCommand: ABCommand {
    static let configuration = CommandConfiguration(
        commandName: "transcript", abstract: CommandCatalog.descriptor(for: .pageTranscript).summary)
    static let commandName = "transcript"
    @OptionGroup var options: GlobalOptions

    @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
    var tab: String?

    @Option(name: .long, help: "Optional media target (@eN or selector).")
    var target: String?

    @Option(name: .long, help: "Preferred caption language code.")
    var lang: String?

    @Option(name: .long, help: "Timeout in milliseconds.")
    var timeoutMs: Int?

    func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
        let session = try options.sessionID(environment: context.environment)
        let params = PageTranscriptParams(
            session: session, tab: try CLIValidation.tabID(tab),
            target: try target.map { raw throws(ABError) in try ActionTarget(parsing: raw) },
            lang: lang, timeoutMs: try CLIValidation.timeoutMs(timeoutMs))
        let result = try await CLIValidation.withExistingSession(session, in: context) { connection throws(ABError) in
            try await connection.call(.pageTranscript, params: params, as: PageTranscriptResult.self)
        }
        let text = result.cues.map { "[\($0.start)] \($0.text)" }.joined(separator: "\n")
        return try CommandOutput(
            result, text: text.isEmpty ? "no transcript (\(result.source))" : text)
    }
}

struct FramesCommand: ABCommand {
    static let configuration = CommandConfiguration(
        commandName: "frames", abstract: CommandCatalog.descriptor(for: .pageFrames).summary)
    static let commandName = "frames"
    @OptionGroup var options: GlobalOptions

    @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
    var tab: String?

    @Option(name: .long, help: "Optional video target (@eN or selector).")
    var target: String?

    @Option(name: .long, help: "Comma-separated timestamps in seconds.")
    var timestamps: String?

    @Option(name: .customLong("interval-seconds"), parsing: .unconditional, help: "Sampling interval in seconds.")
    var intervalSeconds: Double?

    @Option(name: .long, help: "Frame count (1 to 12, default 4).")
    var count: Int?

    @Option(name: .customLong("output-dir"), help: "Directory for saved PNG frames.")
    var outputDir: String?

    @Option(name: .long, help: "Timeout in milliseconds.")
    var timeoutMs: Int?

    func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
        let session = try options.sessionID(environment: context.environment)
        let resolvedDir = try outputDir.map { path throws(ABError) in
            try CLIPaths.absolute(path, purpose: "frames output directory")
        }
        let params = PageFramesParams(
            session: session, tab: try CLIValidation.tabID(tab),
            target: try target.map { raw throws(ABError) in try ActionTarget(parsing: raw) },
            timestamps: timestamps, intervalSeconds: intervalSeconds, count: count,
            outputDir: resolvedDir, timeoutMs: try CLIValidation.timeoutMs(timeoutMs))
        let result = try await CLIValidation.withExistingSession(session, in: context) { connection throws(ABError) in
            try await connection.call(.pageFrames, params: params, as: PageFramesResult.self)
        }
        let lines = result.frames.map { "\($0.timestamp)s \($0.path) (\($0.width)x\($0.height))" }
        return try CommandOutput(result, text: lines.isEmpty ? "no frames captured" : lines.joined(separator: "\n"))
    }
}

struct FeedCommand: ABCommand {
    static let configuration = CommandConfiguration(
        commandName: "feed", abstract: CommandCatalog.descriptor(for: .pageFeed).summary)
    static let commandName = "feed"
    @OptionGroup var options: GlobalOptions

    @Argument(help: "Operation: load_more, expand, comments, or sort.")
    var op: String?

    @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
    var tab: String?

    @Option(name: .long, help: "Optional feed container (@eN or selector).")
    var target: String?

    @Option(name: .customLong("sort-by"), help: "Sort option label for op=sort.")
    var sortBy: String?

    @Flag(name: .long, help: "Click safe Show more / Read more controls.")
    var expand = false

    @Option(name: .customLong("max-items"), help: "Item budget (1 to 100, default 20).")
    var maxItems: Int?

    @Option(name: .customLong("max-scrolls"), help: "Scroll budget (1 to 20, default 5).")
    var maxScrolls: Int?

    @Option(name: .long, help: "Timeout in milliseconds.")
    var timeoutMs: Int?

    func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
        let session = try options.sessionID(environment: context.environment)
        let params = PageFeedParams(
            session: session, tab: try CLIValidation.tabID(tab), op: op,
            target: try target.map { raw throws(ABError) in try ActionTarget(parsing: raw) },
            sortBy: sortBy, expand: expand ? true : nil, maxItems: maxItems,
            maxScrolls: maxScrolls, timeoutMs: try CLIValidation.timeoutMs(timeoutMs))
        let result = try await CLIValidation.withExistingSession(session, in: context) { connection throws(ABError) in
            try await connection.call(.pageFeed, params: params, as: PageFeedResult.self)
        }
        let lines = result.items.map { "[\($0.id)] \($0.text)" }
        let footer = "scrolls=\(result.scrollsPerformed) expanded=\(result.expandedCount) hasMore=\(result.hasMore)"
        return try CommandOutput(result, text: (lines + [footer]).joined(separator: "\n"))
    }
}
