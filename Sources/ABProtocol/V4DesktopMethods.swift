public import ABCore

// MARK: - Feed & hybrid download

public struct PageFeedParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var tab: TabID?
    public var op: String?
    public var target: ActionTarget?
    public var sortBy: String?
    public var expand: Bool?
    public var maxItems: Int?
    public var maxScrolls: Int?
    public var timeoutMs: Int?

    public init(
        session: SessionID,
        tab: TabID? = nil,
        op: String? = nil,
        target: ActionTarget? = nil,
        sortBy: String? = nil,
        expand: Bool? = nil,
        maxItems: Int? = nil,
        maxScrolls: Int? = nil,
        timeoutMs: Int? = nil
    ) {
        self.session = session
        self.tab = tab
        self.op = op
        self.target = target
        self.sortBy = sortBy
        self.expand = expand
        self.maxItems = maxItems
        self.maxScrolls = maxScrolls
        self.timeoutMs = timeoutMs
    }
}

public struct FeedItemDTO: Sendable, Equatable, Codable {
    public var id: String
    public var kind: String
    public var text: String
    public var refs: [String]
    public var landmark: String

    public init(id: String, kind: String, text: String, refs: [String], landmark: String) {
        self.id = id
        self.kind = kind
        self.text = text
        self.refs = refs
        self.landmark = landmark
    }
}

public struct PageFeedResult: Sendable, Equatable, Codable {
    public var tab: String
    public var url: String
    public var generation: Int
    public var items: [FeedItemDTO]
    public var scrollsPerformed: Int
    public var expandedCount: Int
    public var hasMore: Bool
    public var cursor: String

    private enum CodingKeys: String, CodingKey {
        case tab, url, generation, items, cursor
        case scrollsPerformed = "scrolls_performed"
        case expandedCount = "expanded_count"
        case hasMore = "has_more"
    }

    public init(
        tab: String,
        url: String,
        generation: Int,
        items: [FeedItemDTO],
        scrollsPerformed: Int,
        expandedCount: Int,
        hasMore: Bool,
        cursor: String
    ) {
        self.tab = tab
        self.url = url
        self.generation = generation
        self.items = items
        self.scrollsPerformed = scrollsPerformed
        self.expandedCount = expandedCount
        self.hasMore = hasMore
        self.cursor = cursor
    }
}

public struct DownloadStartParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var tab: TabID?
    public var url: String?
    public var target: ActionTarget?
    public var strategy: String?
    public var format: String?
    public var maxHeight: Int?
    public var subtitles: Bool?
    public var outputDir: String?
    public var saveAs: String?
    public var timeoutMs: Int?

    public init(
        session: SessionID,
        tab: TabID? = nil,
        url: String? = nil,
        target: ActionTarget? = nil,
        strategy: String? = nil,
        format: String? = nil,
        maxHeight: Int? = nil,
        subtitles: Bool? = nil,
        outputDir: String? = nil,
        saveAs: String? = nil,
        timeoutMs: Int? = nil
    ) {
        self.session = session
        self.tab = tab
        self.url = url
        self.target = target
        self.strategy = strategy
        self.format = format
        self.maxHeight = maxHeight
        self.subtitles = subtitles
        self.outputDir = outputDir
        self.saveAs = saveAs
        self.timeoutMs = timeoutMs
    }
}

public struct DownloadStartResult: Sendable, Equatable, Codable {
    public var strategy: String
    public var url: String
    public var path: String
    public var bytes: Int64
    public var sha256: String
    public var mimeType: String?
    public var files: [String]

    private enum CodingKeys: String, CodingKey {
        case strategy, url, path, bytes, sha256, files
        case mimeType = "mime_type"
    }

    public init(
        strategy: String,
        url: String,
        path: String,
        bytes: Int64,
        sha256: String,
        mimeType: String? = nil,
        files: [String]
    ) {
        self.strategy = strategy
        self.url = url
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
        self.mimeType = mimeType
        self.files = files
    }
}

// MARK: - Permissions, clipboard, history, bookmarks

public struct PermissionsGrantParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var tab: TabID?
    public var permissions: [String]
    public var origin: String?

    public init(session: SessionID, tab: TabID? = nil, permissions: [String], origin: String? = nil) {
        self.session = session
        self.tab = tab
        self.permissions = permissions
        self.origin = origin
    }
}

public struct PermissionsGeolocationParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var tab: TabID?
    public var latitude: Double?
    public var longitude: Double?
    public var accuracy: Double?
    public var clear: Bool?

    public init(
        session: SessionID,
        tab: TabID? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        accuracy: Double? = nil,
        clear: Bool? = nil
    ) {
        self.session = session
        self.tab = tab
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.clear = clear
    }
}

public struct PermissionsResult: Sendable, Equatable, Codable {
    public var ok: Bool
    public var origin: String?
    public var permissions: [String]?
    public var cleared: Bool?

    public init(ok: Bool = true, origin: String? = nil, permissions: [String]? = nil, cleared: Bool? = nil) {
        self.ok = ok
        self.origin = origin
        self.permissions = permissions
        self.cleared = cleared
    }
}

public struct ClipboardWriteParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var tab: TabID?
    public var text: String

    public init(session: SessionID, tab: TabID? = nil, text: String) {
        self.session = session
        self.tab = tab
        self.text = text
    }
}

public struct ClipboardResult: Sendable, Equatable, Codable {
    public var tab: String
    public var origin: String
    public var text: String?
    public var written: Bool?

    public init(tab: String, origin: String, text: String? = nil, written: Bool? = nil) {
        self.tab = tab
        self.origin = origin
        self.text = text
        self.written = written
    }
}

public struct HistoryListParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var tab: TabID?
    public var scope: String?
    public var query: String?
    public var limit: Int?

    public init(
        session: SessionID, tab: TabID? = nil, scope: String? = nil, query: String? = nil, limit: Int? = nil
    ) {
        self.session = session
        self.tab = tab
        self.scope = scope
        self.query = query
        self.limit = limit
    }
}

public struct HistoryEntryDTO: Sendable, Equatable, Codable {
    public var index: Int?
    public var url: String
    public var title: String
    public var current: Bool?
    public var visitCount: Int?
    public var lastVisitEpochSeconds: Double?

    private enum CodingKeys: String, CodingKey {
        case index, url, title, current
        case visitCount = "visit_count"
        case lastVisitEpochSeconds = "last_visit_epoch_seconds"
    }

    public init(
        index: Int? = nil,
        url: String,
        title: String,
        current: Bool? = nil,
        visitCount: Int? = nil,
        lastVisitEpochSeconds: Double? = nil
    ) {
        self.index = index
        self.url = url
        self.title = title
        self.current = current
        self.visitCount = visitCount
        self.lastVisitEpochSeconds = lastVisitEpochSeconds
    }
}

public struct HistoryListResult: Sendable, Equatable, Codable {
    public var scope: String
    public var currentIndex: Int?
    public var entries: [HistoryEntryDTO]

    private enum CodingKeys: String, CodingKey {
        case scope, entries
        case currentIndex = "current_index"
    }

    public init(scope: String, currentIndex: Int? = nil, entries: [HistoryEntryDTO]) {
        self.scope = scope
        self.currentIndex = currentIndex
        self.entries = entries
    }
}

public struct BookmarksListParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var folder: String?
    public var query: String?
    public var limit: Int?

    public init(session: SessionID, folder: String? = nil, query: String? = nil, limit: Int? = nil) {
        self.session = session
        self.folder = folder
        self.query = query
        self.limit = limit
    }
}

public struct BookmarksAddParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var url: String
    public var title: String?
    public var folder: String?

    public init(session: SessionID, url: String, title: String? = nil, folder: String? = nil) {
        self.session = session
        self.url = url
        self.title = title
        self.folder = folder
    }
}

public struct BookmarksRemoveParams: Sendable, Equatable, Codable {
    public var session: SessionID
    public var id: String?
    public var url: String?

    public init(session: SessionID, id: String? = nil, url: String? = nil) {
        self.session = session
        self.id = id
        self.url = url
    }
}

public struct BookmarkDTO: Sendable, Equatable, Codable {
    public var id: String
    public var title: String
    public var url: String
    public var folder: String
    public var source: String

    public init(id: String, title: String, url: String, folder: String, source: String) {
        self.id = id
        self.title = title
        self.url = url
        self.folder = folder
        self.source = source
    }
}

public struct BookmarksListResult: Sendable, Equatable, Codable {
    public var bookmarks: [BookmarkDTO]

    public init(bookmarks: [BookmarkDTO]) {
        self.bookmarks = bookmarks
    }
}

public struct BookmarksMutationResult: Sendable, Equatable, Codable {
    public var bookmark: BookmarkDTO?
    public var removed: Int

    public init(bookmark: BookmarkDTO? = nil, removed: Int = 0) {
        self.bookmark = bookmark
        self.removed = removed
    }
}
