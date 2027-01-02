import ABClient
import ABCore
import ABProtocol
import Foundation
import HubCLI

struct PermissionsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "permissions",
        abstract: "Manage CDP permissions and geolocation overrides.",
        subcommands: [Grant.self, Reset.self, Geolocation.self])

    struct Grant: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .permissionsGrant).summary)
        static let commandName = "permissions grant"
        @OptionGroup var options: GlobalOptions

        @Argument(help: "One or more CDP permission names.")
        var permissions: [String]

        @Option(name: .long, help: "Origin URL (defaults to active tab).")
        var origin: String?

        @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
        var tab: String?

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let params = PermissionsGrantParams(
                session: session, tab: try CLIValidation.tabID(tab), permissions: permissions, origin: origin)
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.permissionsGrant, params: params, as: PermissionsResult.self)
            }
            return try CommandOutput(
                result, text: "granted \((result.permissions ?? []).joined(separator: ",")) on \(result.origin ?? "")")
        }
    }

    struct Reset: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .permissionsReset).summary)
        static let commandName = "permissions reset"
        @OptionGroup var options: GlobalOptions

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.permissionsReset, params: SessionParams(session: session),
                                          as: PermissionsResult.self)
            }
            return try CommandOutput(result, text: "permissions reset")
        }
    }

    struct Geolocation: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .permissionsGeolocation).summary)
        static let commandName = "permissions geolocation"
        @OptionGroup var options: GlobalOptions

        @Option(name: .long, parsing: .unconditional, help: "Latitude in degrees (-90 to 90).")
        var latitude: Double?

        @Option(name: .long, parsing: .unconditional, help: "Longitude in degrees (-180 to 180).")
        var longitude: Double?

        @Option(name: .long, parsing: .unconditional, help: "Accuracy in meters.")
        var accuracy: Double?

        @Flag(name: .long, help: "Clear the geolocation override.")
        var clear = false

        @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
        var tab: String?

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let params = PermissionsGeolocationParams(
                session: session, tab: try CLIValidation.tabID(tab),
                latitude: latitude, longitude: longitude, accuracy: accuracy, clear: clear ? true : nil)
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.permissionsGeolocation, params: params, as: PermissionsResult.self)
            }
            return try CommandOutput(result, text: clear ? "geolocation cleared" : "geolocation updated")
        }
    }
}

struct ClipboardCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clipboard",
        abstract: "Read or write text inside the active tab's clipboard scope.",
        subcommands: [Read.self, Write.self])

    struct Read: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .clipboardRead).summary)
        static let commandName = "clipboard read"
        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
        var tab: String?

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let params = PageTabParams(session: session, tab: try CLIValidation.tabID(tab))
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.clipboardRead, params: params, as: ClipboardResult.self)
            }
            return try CommandOutput(result, text: result.text ?? "")
        }
    }

    struct Write: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .clipboardWrite).summary)
        static let commandName = "clipboard write"
        @OptionGroup var options: GlobalOptions

        @Argument(help: "Text to write into the tab's clipboard.")
        var text: String

        @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
        var tab: String?

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let params = ClipboardWriteParams(session: session, tab: try CLIValidation.tabID(tab), text: text)
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.clipboardWrite, params: params, as: ClipboardResult.self)
            }
            return try CommandOutput(result, text: "copied on \(result.origin)")
        }
    }
}

struct HistoryListCommand: ABCommand {
    static let configuration = CommandConfiguration(
        commandName: "history", abstract: CommandCatalog.descriptor(for: .historyList).summary)
    static let commandName = "history"
    @OptionGroup var options: GlobalOptions

    @Option(name: .long, help: "Target tab identifier, such as t1. Defaults to the active tab.")
    var tab: String?

    @Option(name: .long, help: "Scope: tab or profile.")
    var scope: String?

    @Option(name: .long, help: "Case-insensitive URL/title filter.")
    var query: String?

    @Option(name: .long, help: "Maximum entries (1 to 500).")
    var limit: Int?

    func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
        let session = try options.sessionID(environment: context.environment)
        let params = HistoryListParams(
            session: session, tab: try CLIValidation.tabID(tab), scope: scope, query: query, limit: limit)
        let result = try await CLIValidation.withExistingSession(session, in: context) { connection throws(ABError) in
            try await connection.call(.historyList, params: params, as: HistoryListResult.self)
        }
        let lines = result.entries.map { "\($0.title) \($0.url)" }
        return try CommandOutput(result, text: lines.isEmpty ? "no history entries" : lines.joined(separator: "\n"))
    }
}

struct BookmarksCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bookmarks",
        abstract: "List or manage Chromium and agent bookmarks for a profile.",
        subcommands: [List.self, Add.self, Remove.self])

    struct List: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .bookmarksList).summary)
        static let commandName = "bookmarks list"
        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Folder filter.")
        var folder: String?

        @Option(name: .long, help: "Case-insensitive URL/title filter.")
        var query: String?

        @Option(name: .long, help: "Maximum entries (1 to 500).")
        var limit: Int?

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let params = BookmarksListParams(session: session, folder: folder, query: query, limit: limit)
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.bookmarksList, params: params, as: BookmarksListResult.self)
            }
            let lines = result.bookmarks.map { "[\($0.id)] (\($0.source)) \($0.title) \($0.url)" }
            return try CommandOutput(result, text: lines.isEmpty ? "no bookmarks" : lines.joined(separator: "\n"))
        }
    }

    struct Add: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .bookmarksAdd).summary)
        static let commandName = "bookmarks add"
        @OptionGroup var options: GlobalOptions

        @Argument(help: "HTTP or HTTPS bookmark URL.")
        var url: String

        @Option(name: .long, help: "Bookmark title.")
        var title: String?

        @Option(name: .long, help: "Bookmark folder (default Agent).")
        var folder: String?

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let params = BookmarksAddParams(session: session, url: url, title: title, folder: folder)
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.bookmarksAdd, params: params, as: BookmarksMutationResult.self)
            }
            return try CommandOutput(
                result, text: result.bookmark.map { "added \($0.id) \($0.url)" } ?? "added")
        }
    }

    struct Remove: ABCommand {
        static let configuration = CommandConfiguration(
            abstract: CommandCatalog.descriptor(for: .bookmarksRemove).summary)
        static let commandName = "bookmarks remove"
        @OptionGroup var options: GlobalOptions

        @Option(name: .long, help: "Bookmark ID to remove.")
        var id: String?

        @Option(name: .long, help: "Bookmark URL to remove.")
        var url: String?

        func execute(_ context: CommandContext) async throws(ABError) -> CommandOutput {
            let session = try options.sessionID(environment: context.environment)
            let params = BookmarksRemoveParams(session: session, id: id, url: url)
            let result = try await CLIValidation.withExistingSession(
                session, in: context
            ) { connection throws(ABError) in
                try await connection.call(.bookmarksRemove, params: params, as: BookmarksMutationResult.self)
            }
            return try CommandOutput(result, text: "removed \(result.removed)")
        }
    }
}
