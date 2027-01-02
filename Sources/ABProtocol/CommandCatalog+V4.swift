/// Descriptors for v4 `page.read`, rich media, feed, hybrid download, and desktop-parity RPC methods.
extension CommandCatalog {
    static func v4Descriptor(for method: RPCMethod) -> CommandDescriptor {
        switch method {
        case .pageRead: pageReadDescriptor
        case .pageMedia: pageMediaDescriptor
        case .pageTranscript: pageTranscriptDescriptor
        case .pageFrames: pageFramesDescriptor
        case .pageFeed: pageFeedDescriptor
        case .downloadStart: downloadStartDescriptor
        default: v4DesktopDescriptor(for: method)
        }
    }

    private static func v4DesktopDescriptor(for method: RPCMethod) -> CommandDescriptor {
        switch method {
        case .permissionsGrant: permissionsGrantDescriptor
        case .permissionsReset: permissionsResetDescriptor
        case .permissionsGeolocation: permissionsGeolocationDescriptor
        case .clipboardRead: clipboardReadDescriptor
        case .clipboardWrite: clipboardWriteDescriptor
        case .historyList: historyListDescriptor
        case .bookmarksList: bookmarksListDescriptor
        case .bookmarksAdd: bookmarksAddDescriptor
        case .bookmarksRemove: bookmarksRemoveDescriptor
        default: preconditionFailure("Missing CommandDescriptor for \(method.rawValue)")
        }
    }

    private static let pageReadDescriptor = CommandDescriptor(
        method: .pageRead,
        summary: "Read structured Reader and Semantic JSON with @eN refs, scroll state, and media metadata.",
        isMutating: false,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("view", .string, isRequired: false, summary: "View: reader, semantic, or both."),
            CommandParameter("focus", .boolean, isRequired: false, summary: "Fold chrome blocks (default true)."),
            CommandParameter("delta", .boolean, isRequired: false, summary: "Return changes since last read."),
            CommandParameter("scope", .string, isRequired: false, summary: "@eN, @fN, or main."),
            CommandParameter("maxDepth", .integer, isRequired: false, summary: "Maximum semantic tree depth."),
            CommandParameter("maxTokens", .integer, isRequired: false, summary: "Token budget for snapshot."),
            timeoutParameter
        ])

    private static let pageMediaDescriptor = CommandDescriptor(
        method: .pageMedia, summary: "Inspect or control HTML5 video/audio elements.", isMutating: true,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter(
                "op", .string, isRequired: false, summary: "status, play, pause, seek, rate, volume, or mute."),
            CommandParameter("target", .string, isRequired: false, summary: "Optional media target \(targetForms)."),
            CommandParameter("timeSeconds", .number, isRequired: false, summary: "Target time in seconds for seek."),
            CommandParameter("rate", .number, isRequired: false, summary: "Playback rate (0.25 to 4.0)."),
            CommandParameter("volume", .number, isRequired: false, summary: "Volume (0.0 to 1.0)."),
            CommandParameter("muted", .boolean, isRequired: false, summary: "Mute state for mute."),
            timeoutParameter
        ])

    private static let pageTranscriptDescriptor = CommandDescriptor(
        method: .pageTranscript, summary: "Extract timed captions and chapters for the active video/audio.",
        isMutating: false,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("target", .string, isRequired: false, summary: "Optional media target \(targetForms)."),
            CommandParameter("lang", .string, isRequired: false, summary: "Preferred caption language code."),
            timeoutParameter
        ])

    private static let pageFramesDescriptor = CommandDescriptor(
        method: .pageFrames, summary: "Seek a video element and capture timestamped PNG keyframes.", isMutating: true,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("target", .string, isRequired: false, summary: "Optional video target \(targetForms)."),
            CommandParameter("timestamps", .string, isRequired: false, summary: "Comma-separated seconds."),
            CommandParameter("intervalSeconds", .number, isRequired: false, summary: "Sampling interval in seconds."),
            CommandParameter("count", .integer, isRequired: false, summary: "Frame count (1 to 12, default 4)."),
            CommandParameter("outputDir", .string, isRequired: false, summary: "Directory for saved PNG frames."),
            timeoutParameter
        ])

    private static let pageFeedDescriptor = CommandDescriptor(
        method: .pageFeed, summary: "Scroll, expand, and collect deduplicated items from infinite feeds or comments.",
        isMutating: true,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("op", .string, isRequired: false, summary: "load_more, expand, comments, or sort."),
            CommandParameter("target", .string, isRequired: false, summary: "Optional feed container \(targetForms)."),
            CommandParameter("sortBy", .string, isRequired: false, summary: "Sort option label for op=sort."),
            CommandParameter("expand", .boolean, isRequired: false, summary: "Click safe Show more/Read more buttons."),
            CommandParameter("maxItems", .integer, isRequired: false, summary: "Item budget (1 to 100, default 20)."),
            CommandParameter("maxScrolls", .integer, isRequired: false, summary: "Scroll budget (1 to 20, default 5)."),
            timeoutParameter
        ])

    private static let downloadStartDescriptor = CommandDescriptor(
        method: .downloadStart,
        summary: "Download a direct file via Chromium or an adaptive stream via cookie-scoped yt-dlp/ffmpeg.",
        isMutating: true,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("url", .string, isRequired: false, summary: "URL to download (defaults to active tab)."),
            CommandParameter("target", .string, isRequired: false, summary: "Element to click for browser download."),
            CommandParameter("strategy", .string, isRequired: false, summary: "auto, browser, or stream."),
            CommandParameter("format", .string, isRequired: false, summary: "best, video, or audio."),
            CommandParameter("maxHeight", .integer, isRequired: false, summary: "Maximum video height in pixels."),
            CommandParameter("subtitles", .boolean, isRequired: false, summary: "Download subtitles with stream."),
            CommandParameter("outputDir", .string, isRequired: false, summary: "Destination directory."),
            CommandParameter("saveAs", .string, isRequired: false, summary: "Destination file path."),
            timeoutParameter
        ])

    private static let permissionsGrantDescriptor = CommandDescriptor(
        method: .permissionsGrant, summary: "Grant CDP browser permissions for an origin.", isMutating: true,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("permissions", .stringList, summary: "Permission names to grant."),
            CommandParameter("origin", .string, isRequired: false, summary: "Origin URL (defaults to active tab).")
        ])

    private static let permissionsResetDescriptor = CommandDescriptor(
        method: .permissionsReset, summary: "Reset granted browser permissions and geolocation override.",
        isMutating: true, parameters: [sessionParameter])

    private static let permissionsGeolocationDescriptor = CommandDescriptor(
        method: .permissionsGeolocation, summary: "Set or clear a geolocation override for the tab.",
        isMutating: true,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("latitude", .number, isRequired: false, summary: "Latitude in degrees (-90 to 90)."),
            CommandParameter("longitude", .number, isRequired: false, summary: "Longitude in degrees (-180 to 180)."),
            CommandParameter("accuracy", .number, isRequired: false, summary: "Accuracy in meters."),
            CommandParameter("clear", .boolean, isRequired: false, summary: "Clear the geolocation override.")
        ])

    private static let clipboardReadDescriptor = CommandDescriptor(
        method: .clipboardRead, summary: "Read text from the active tab's clipboard scope.", isMutating: false,
        parameters: [sessionParameter, tabParameter])

    private static let clipboardWriteDescriptor = CommandDescriptor(
        method: .clipboardWrite, summary: "Write text into the active tab's clipboard scope.", isMutating: true,
        parameters: [
            sessionParameter, tabParameter, CommandParameter("text", .string, summary: "Text to copy.")
        ])

    private static let historyListDescriptor = CommandDescriptor(
        method: .historyList, summary: "List tab navigation history or profile SQLite history (read-only).",
        isMutating: false,
        parameters: [
            sessionParameter, tabParameter,
            CommandParameter("scope", .string, isRequired: false, summary: "tab or profile."),
            CommandParameter("query", .string, isRequired: false, summary: "Case-insensitive URL/title filter."),
            CommandParameter("limit", .integer, isRequired: false, summary: "Maximum entries (1 to 500).")
        ])

    private static let bookmarksListDescriptor = CommandDescriptor(
        method: .bookmarksList, summary: "List Chromium and agent-managed bookmarks for the profile.",
        isMutating: false,
        parameters: [
            sessionParameter,
            CommandParameter("folder", .string, isRequired: false, summary: "Folder name filter."),
            CommandParameter("query", .string, isRequired: false, summary: "Case-insensitive URL/title filter."),
            CommandParameter("limit", .integer, isRequired: false, summary: "Maximum entries (1 to 500).")
        ])

    private static let bookmarksAddDescriptor = CommandDescriptor(
        method: .bookmarksAdd, summary: "Save an HTTP/HTTPS bookmark to the profile's agent bookmarks store.",
        isMutating: true,
        parameters: [
            sessionParameter,
            CommandParameter("url", .string, summary: "HTTP or HTTPS URL."),
            CommandParameter("title", .string, isRequired: false, summary: "Bookmark title."),
            CommandParameter("folder", .string, isRequired: false, summary: "Folder name (default Agent).")
        ])

    private static let bookmarksRemoveDescriptor = CommandDescriptor(
        method: .bookmarksRemove, summary: "Remove an agent-managed bookmark by id or url.", isMutating: true,
        parameters: [
            sessionParameter,
            CommandParameter("id", .string, isRequired: false, summary: "Bookmark id."),
            CommandParameter("url", .string, isRequired: false, summary: "Bookmark URL.")
        ])
}
