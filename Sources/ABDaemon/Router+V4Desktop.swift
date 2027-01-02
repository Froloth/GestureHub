internal import ABChromium
internal import ABCore
internal import ABProtocol
internal import Foundation

/// Desktop-parity v4 RPC handlers: permissions, geolocation, clipboard, history, and bookmarks.
extension Router {
    func routeV4Desktop(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .permissionsGrant:
            let params = try decode(PermissionsGrantParams.self, from: request)
            let granted = try await withTabs(
                of: params.session, timeout: .seconds(10)
            ) { tabs, policy async throws(ABError) in
                let page = try await tabs.page(for: params.tab)
                return try await page.grantPermissions(params.permissions, origin: params.origin, policy: policy)
            }
            return try reply(
                request, PermissionsResult(ok: true, origin: granted.origin, permissions: granted.permissions))
        case .permissionsReset:
            let params = try decode(SessionParams.self, from: request)
            try await withPage(
                of: params.session, tab: nil, timeout: .seconds(10), access: .noContent
            ) { page async throws(ABError) in
                try await page.resetPermissions()
            }
            return try reply(request, PermissionsResult(ok: true, cleared: true))
        case .permissionsGeolocation:
            return try reply(
                request, try await handleGeolocation(try decode(PermissionsGeolocationParams.self, from: request)))
        case .clipboardRead, .clipboardWrite:
            return try await routeClipboard(method, request)
        case .historyList:
            return try reply(request, try await listHistory(try decode(HistoryListParams.self, from: request)))
        case .bookmarksList:
            return try reply(request, try await listBookmarks(try decode(BookmarksListParams.self, from: request)))
        case .bookmarksAdd:
            return try reply(request, try await addBookmark(try decode(BookmarksAddParams.self, from: request)))
        case .bookmarksRemove:
            return try reply(request, try await removeBookmark(try decode(BookmarksRemoveParams.self, from: request)))
        default:
            throw ABError(.invalidArguments, "unsupported RPC method \(method.rawValue)")
        }
    }

    private func routeClipboard(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        if method == .clipboardRead {
            let params = try decode(PageTabParams.self, from: request)
            let lease = await sessions.control.lease(of: params.session)
            if lease.isHumanControlled || lease.pendingGate != nil {
                let profile = await sessions.sessions[params.session]?.info.profile
                let paired = GateHandoff.pairedDeviceCount(home: configuration.paths.home)
                throw GateHandoff.paused(lease.state, session: params.session, profile: profile, pairedDevices: paired)
            }
            let result = try await withTabs(
                of: params.session, timeout: .seconds(10)
            ) { tabs, policy async throws(ABError) in
                let page = try await tabs.page(for: params.tab)
                try await Self.checkPage(page, in: tabs, policy: policy)
                let read = try await page.readClipboard(policy: policy)
                try await Self.checkPage(page, in: tabs, policy: policy)
                return ClipboardResult(tab: page.tabID.rawValue, origin: read.origin, text: read.text)
            }
            return try reply(request, result)
        }
        let params = try decode(ClipboardWriteParams.self, from: request)
        let result = try await withTabs(
            of: params.session, timeout: .seconds(10)
        ) { tabs, policy async throws(ABError) in
            let page = try await tabs.page(for: params.tab)
            try await Self.checkPage(page, in: tabs, policy: policy)
            let origin = try await page.writeClipboard(params.text, policy: policy)
            return ClipboardResult(tab: page.tabID.rawValue, origin: origin, written: true)
        }
        return try reply(request, result)
    }

    private func handleGeolocation(_ params: PermissionsGeolocationParams) async throws(ABError) -> PermissionsResult {
        if params.clear == true {
            try await withPage(
                of: params.session, tab: params.tab, timeout: .seconds(10), access: .noContent
            ) { page async throws(ABError) in
                try await page.clearGeolocation()
            }
            return PermissionsResult(ok: true, cleared: true)
        }
        guard let latitude = params.latitude, let longitude = params.longitude else {
            throw ABError(.invalidArguments, "geolocation requires latitude and longitude (or clear=true)")
        }
        let accuracy = params.accuracy ?? 10.0
        try await withPage(
            of: params.session, tab: params.tab, timeout: .seconds(10), access: .noContent
        ) { page async throws(ABError) in
            try await page.setGeolocation(latitude: latitude, longitude: longitude, accuracy: accuracy)
        }
        return PermissionsResult(ok: true)
    }

    private func listHistory(_ params: HistoryListParams) async throws(ABError) -> HistoryListResult {
        let scope = (params.scope ?? "tab").lowercased()
        guard scope == "tab" || scope == "profile" else {
            throw ABError(.invalidArguments, "history scope must be tab or profile")
        }
        let limit = min(max(1, params.limit ?? 50), 500)
        if scope == "tab" {
            let listing = try await withPage(
                of: params.session, tab: params.tab, timeout: .seconds(10)
            ) { page async throws(ABError) in
                try await page.tabHistory(limit: limit)
            }
            let filtered = Self.filterHistory(listing.entries, query: params.query, limit: limit)
            return HistoryListResult(
                scope: "tab", currentIndex: listing.currentIndex, entries: filtered.map(Self.mapHistoryDTO))
        }
        let entries = try await withCheckedSession(params.session) { browser, directory, policy async throws(ABError) in
            guard !browser.userDataDirectory.isEmpty else {
                throw ABError(.actionFailed, "profile history is unavailable on an externally attached browser")
            }
            let raw = try BrowserHistory.readProfileHistory(
                userDataDirectory: browser.userDataDirectory,
                scratchDirectory: directory, query: params.query, limit: limit)
            return raw.filter { (try? policy.checkNavigation(to: $0.url)) != nil }
        }
        return HistoryListResult(scope: "profile", currentIndex: nil, entries: entries.map(Self.mapHistoryDTO))
    }

    private func withCheckedSession<T: Sendable>(
        _ session: SessionID,
        _ body: @escaping @Sendable (ChromiumBrowser, String, PolicyEngine) async throws(ABError) -> T
    ) async throws(ABError) -> T {
        let coordinator = rechecksLease ? sessions.control : nil
        let epochs = expectedEpoch.map { ($0, sessions.control) }
        return try await sessions.withPage(
            of: session, timeout: .seconds(10)
        ) { browser, directory, policy async throws(ABError) in
            try await coordinator?.requireAgent(session)
            if let (expected, control) = epochs, await control.settled(session).epoch != expected {
                throw HostedDaemon.staleIntention(session)
            }
            return try await body(browser, directory, policy)
        }
    }

    private static func filterHistory(
        _ entries: [BrowserHistory.Entry], query: String?, limit: Int
    ) -> [BrowserHistory.Entry] {
        let filter = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let matched = filter.isEmpty ? entries : entries.filter { entry in
            entry.url.lowercased().contains(filter) || entry.title.lowercased().contains(filter)
        }
        return Array(matched.prefix(limit))
    }

    private static func mapHistoryDTO(_ entry: BrowserHistory.Entry) -> HistoryEntryDTO {
        HistoryEntryDTO(
            index: entry.index, url: entry.url, title: entry.title, current: entry.current,
            visitCount: entry.visitCount, lastVisitEpochSeconds: entry.lastVisitEpochSeconds)
    }

    private func listBookmarks(_ params: BookmarksListParams) async throws(ABError) -> BookmarksListResult {
        let limit = min(max(1, params.limit ?? 100), 500)
        let items = try await withCheckedSession(params.session) { browser, directory, _ async in
            let storeDir = browser.userDataDirectory.isEmpty ? directory : browser.userDataDirectory
            return BrowserBookmarks.list(
                userDataDirectory: storeDir, folder: params.folder, query: params.query, limit: limit)
        }
        return BookmarksListResult(bookmarks: items.map(Self.mapBookmarkDTO))
    }

    private func addBookmark(_ params: BookmarksAddParams) async throws(ABError) -> BookmarksMutationResult {
        let item = try await withCheckedSession(params.session) { browser, directory, policy async throws(ABError) in
            try policy.checkNavigation(to: params.url)
            let storeDir = browser.userDataDirectory.isEmpty ? directory : browser.userDataDirectory
            CommandDispatch.current?.record()
            return try BrowserBookmarks.add(
                userDataDirectory: storeDir, url: params.url, title: params.title, folder: params.folder)
        }
        return BookmarksMutationResult(bookmark: Self.mapBookmarkDTO(item), removed: 0)
    }

    private func removeBookmark(_ params: BookmarksRemoveParams) async throws(ABError) -> BookmarksMutationResult {
        let removed = try await withCheckedSession(params.session) { browser, directory, _ async throws(ABError) in
            let storeDir = browser.userDataDirectory.isEmpty ? directory : browser.userDataDirectory
            CommandDispatch.current?.record()
            return try BrowserBookmarks.remove(userDataDirectory: storeDir, id: params.id, url: params.url)
        }
        return BookmarksMutationResult(bookmark: nil, removed: removed)
    }

    private static func mapBookmarkDTO(_ item: BrowserBookmarks.Item) -> BookmarkDTO {
        BookmarkDTO(id: item.id, title: item.title, url: item.url, folder: item.folder, source: item.source)
    }
}
