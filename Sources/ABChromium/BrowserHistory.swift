public import ABCore
internal import Foundation
internal import SQLite3

/// Tab navigation history (CDP) and read-only Chromium profile history (`Default/History` SQLite).
public enum BrowserHistory {
    public struct Entry: Sendable, Equatable {
        public var index: Int?
        public var url: String
        public var title: String
        public var current: Bool?
        public var visitCount: Int?
        public var lastVisitEpochSeconds: Double?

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

    public struct Listing: Sendable, Equatable {
        public var scope: String
        public var currentIndex: Int?
        public var entries: [Entry]
    }

    /// Reads `<userDataDirectory>/Default/History` by copying it (plus WAL/SHM if present) into a private
    /// temporary folder under `scratchDirectory` so a running Chromium lock never blocks or corrupts reads.
    public static func readProfileHistory(
        userDataDirectory: String,
        scratchDirectory: String,
        query: String?,
        limit: Int
    ) throws(ABError) -> [Entry] {
        let clampedLimit = min(max(1, limit), 500)
        let sourceDB = userDataDirectory + "/Default/History"
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceDB) else { return [] }
        let tempDir = scratchDirectory + "/history-copy-" + UUID().uuidString
        defer { try? fm.removeItem(atPath: tempDir) }
        do {
            try fm.createDirectory(
                atPath: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.copyItem(atPath: sourceDB, toPath: tempDir + "/History")
            for suffix in ["-wal", "-shm"] where fm.fileExists(atPath: sourceDB + suffix) {
                try fm.copyItem(atPath: sourceDB + suffix, toPath: tempDir + "/History" + suffix)
            }
        } catch {
            throw ABError(.actionFailed, "cannot read profile history copy: \(error.localizedDescription)")
        }
        return try querySQLite(at: tempDir + "/History", query: query, limit: clampedLimit)
    }

    private static func querySQLite(at path: String, query: String?, limit: Int) throws(ABError) -> [Entry] {
        var db: OpaquePointer?
        let openStatus = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        defer { if db != nil { sqlite3_close(db) } }
        guard openStatus == SQLITE_OK, let db else {
            throw ABError(.actionFailed, "cannot open profile history database")
        }
        let sql: String
        let filter = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if filter.isEmpty {
            sql = "SELECT url, title, visit_count, last_visit_time FROM urls "
                + "ORDER BY last_visit_time DESC LIMIT ?1;"
        } else {
            sql = "SELECT url, title, visit_count, last_visit_time FROM urls "
                + "WHERE lower(url) LIKE lower(?1) OR lower(title) LIKE lower(?1) "
                + "ORDER BY last_visit_time DESC LIMIT ?2;"
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ABError(.actionFailed, "cannot query profile history database")
        }
        defer { sqlite3_finalize(statement) }
        bindParameters(statement: statement, filter: filter, limit: limit)
        var entries: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            entries.append(readRow(statement))
        }
        return entries
    }

    private static func bindParameters(statement: OpaquePointer, filter: String, limit: Int) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        if filter.isEmpty {
            sqlite3_bind_int(statement, 1, Int32(limit))
        } else {
            let pattern = "%\(filter)%"
            pattern.withCString { pointer in
                _ = sqlite3_bind_text(statement, 1, pointer, -1, transient)
            }
            sqlite3_bind_int(statement, 2, Int32(limit))
        }
    }

    private static func readRow(_ statement: OpaquePointer) -> Entry {
        let rawURL = columnText(statement, index: 0)
        let title = columnText(statement, index: 1)
        let visits = Int(sqlite3_column_int64(statement, 2))
        let webKitMicros = sqlite3_column_int64(statement, 3)
        // Chromium stores microseconds since 1601-01-01 UTC; 11_644_473_600 seconds before Unix epoch.
        let epochSeconds = webKitMicros > 0 ? (Double(webKitMicros) / 1_000_000.0) - 11_644_473_600.0 : nil
        return Entry(
            url: redactQuery(rawURL),
            title: title,
            visitCount: visits,
            lastVisitEpochSeconds: epochSeconds)
    }

    static func redactQuery(_ rawURL: String) -> String {
        guard var components = URLComponents(string: rawURL) else { return rawURL }
        var changed = false
        if components.fragment != nil {
            components.fragment = nil
            changed = true
        }
        if let items = components.queryItems, !items.isEmpty {
            let sensitive = [
                "token", "code", "secret", "key", "auth", "sig", "signature", "session", "password", "pass"
            ]
            components.queryItems = items.map { item in
                let lower = item.name.lowercased()
                let masked = sensitive.contains { lower.contains($0) }
                return masked ? URLQueryItem(name: item.name, value: "REDACTED") : item
            }
            changed = true
        }
        return changed ? (components.string ?? rawURL) : rawURL
    }

    private static func columnText(_ statement: OpaquePointer, index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: pointer)
    }
}

extension BrowserPage {
    public func tabHistory(limit: Int) async throws(ABError) -> BrowserHistory.Listing {
        try await ensureAttached()
        let clampedLimit = min(max(1, limit), 500)
        let response = try await send("Page.getNavigationHistory", sessionID: mainSessionID)
        let currentIndex = response["currentIndex"]?.intValue ?? 0
        let rawEntries = response["entries"]?.arrayValue ?? []
        let indexed = rawEntries.enumerated().map { offset, item in
            BrowserHistory.Entry(
                index: offset,
                url: BrowserHistory.redactQuery(item["url"]?.stringValue ?? ""),
                title: item["title"]?.stringValue ?? "",
                current: offset == currentIndex)
        }
        let limited = indexed.count > clampedLimit ? Array(indexed.suffix(clampedLimit)) : indexed
        return BrowserHistory.Listing(scope: "tab", currentIndex: currentIndex, entries: limited)
    }
}
