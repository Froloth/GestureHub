public import ABCore
internal import Darwin
internal import Foundation

/// Reads Chromium's `Default/Bookmarks` read-only and persists agent-managed bookmarks atomically in
/// `<userDataDirectory>/ab-bookmarks.json` (mode `0600`) so a running Chromium process is never corrupted.
public enum BrowserBookmarks {
    public struct Item: Sendable, Equatable, Codable {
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

    private struct StoreFile: Codable {
        var bookmarks: [Item]
    }

    private static let agentStoreFile = "ab-bookmarks.json"

    public static func list(
        userDataDirectory: String,
        folder: String? = nil,
        query: String? = nil,
        limit: Int = 100
    ) -> [Item] {
        let clampedLimit = min(max(1, limit), 500)
        var combined = readChromiumBookmarks(userDataDirectory: userDataDirectory)
        combined += readAgentBookmarks(userDataDirectory: userDataDirectory)
        let folderFilter = folder?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let textFilter = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let filtered = combined.filter { item in
            let matchesFolder = folderFilter.isEmpty || item.folder.lowercased() == folderFilter
            let matchesQuery = textFilter.isEmpty
                || item.url.lowercased().contains(textFilter)
                || item.title.lowercased().contains(textFilter)
            return matchesFolder && matchesQuery
        }
        return Array(filtered.prefix(clampedLimit))
    }

    public static func add(
        userDataDirectory: String,
        url: String,
        title: String?,
        folder: String?
    ) throws(ABError) -> Item {
        let parsed = try PageURL(parsing: url)
        guard parsed.rawValue.hasPrefix("http://") || parsed.rawValue.hasPrefix("https://") else {
            throw ABError(.invalidArguments, "bookmark url must be http or https")
        }
        var items = readAgentBookmarks(userDataDirectory: userDataDirectory)
        let resolvedFolder = (folder?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { text in
            text.isEmpty ? nil : text
        } ?? "Agent"
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { text in
            text.isEmpty ? nil : text
        } ?? parsed.rawValue
        let item = Item(
            id: "bm-\(UUID().uuidString.prefix(8).lowercased())",
            title: resolvedTitle,
            url: parsed.rawValue,
            folder: resolvedFolder,
            source: "agent")
        items.append(item)
        try writeAgentBookmarks(items, userDataDirectory: userDataDirectory)
        return item
    }

    public static func remove(userDataDirectory: String, id: String?, url: String?) throws(ABError) -> Int {
        guard (id?.isEmpty == false) || (url?.isEmpty == false) else {
            throw ABError(.invalidArguments, "bookmarks remove requires id or url")
        }
        var items = readAgentBookmarks(userDataDirectory: userDataDirectory)
        let before = items.count
        items.removeAll { item in
            if let id, !id.isEmpty, item.id == id { return true }
            if let url, !url.isEmpty, item.url == url { return true }
            return false
        }
        let removed = before - items.count
        if removed > 0 {
            try writeAgentBookmarks(items, userDataDirectory: userDataDirectory)
        }
        return removed
    }

    private static func readChromiumBookmarks(userDataDirectory: String) -> [Item] {
        let path = userDataDirectory + "/Default/Bookmarks"
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .object(let roots) = json["roots"]
        else { return [] }
        var items: [Item] = []
        for rootKey in ["bookmark_bar", "other", "synced"] {
            if let root = roots[rootKey] {
                collectNode(root, folder: root["name"]?.stringValue ?? rootKey, into: &items)
            }
        }
        return items
    }

    private static func collectNode(_ node: JSONValue, folder: String, into items: inout [Item]) {
        switch node["type"]?.stringValue {
        case "url":
            guard let url = node["url"]?.stringValue else { return }
            let id = node["id"]?.stringValue ?? "cr-\(items.count)"
            let title = node["name"]?.stringValue ?? url
            items.append(Item(id: id, title: title, url: url, folder: folder, source: "chromium"))
        case "folder":
            let nextFolder = node["name"]?.stringValue ?? folder
            for child in node["children"]?.arrayValue ?? [] {
                collectNode(child, folder: nextFolder, into: &items)
            }
        default:
            break
        }
    }

    private static func readAgentBookmarks(userDataDirectory: String) -> [Item] {
        let path = userDataDirectory + "/" + agentStoreFile
        guard let data = FileManager.default.contents(atPath: path),
              let store = try? JSONDecoder().decode(StoreFile.self, from: data)
        else { return [] }
        return store.bookmarks
    }

    private static func writeAgentBookmarks(_ items: [Item], userDataDirectory: String) throws(ABError) {
        let fm = FileManager.default
        let target = userDataDirectory + "/" + agentStoreFile
        let temporary = target + ".tmp-" + UUID().uuidString
        let data: Data
        do {
            try fm.createDirectory(
                atPath: userDataDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            data = try JSONEncoder().encode(StoreFile(bookmarks: items))
        } catch {
            throw ABError(.internalError, "cannot encode bookmarks: \(error.localizedDescription)")
        }
        guard fm.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temporary, target) == 0
        else {
            try? fm.removeItem(atPath: temporary)
            throw ABError(.internalError, "cannot persist agent bookmarks")
        }
    }
}
