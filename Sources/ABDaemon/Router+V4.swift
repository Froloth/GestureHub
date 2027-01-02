internal import ABChromium
internal import ABCore
internal import ABProtocol
internal import ABReader
internal import Foundation
internal import Synchronization

/// Structured `page.read`, rich media, feed, and hybrid download handlers.
extension Router {
    func routeV4(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .pageRead:
            return try reply(request, try await pageRead(try decode(PageReadParams.self, from: request)))
        case .pageMedia:
            return try reply(request, try await pageMedia(try decode(PageMediaParams.self, from: request)))
        case .pageTranscript:
            return try reply(request, try await pageTranscript(try decode(PageTranscriptParams.self, from: request)))
        case .pageFrames:
            return try reply(request, try await pageFrames(try decode(PageFramesParams.self, from: request)))
        case .pageFeed:
            return try reply(request, try await pageFeed(try decode(PageFeedParams.self, from: request)))
        case .downloadStart:
            return try reply(request, try await downloadStart(try decode(DownloadStartParams.self, from: request)))
        default:
            return try await routeV4Desktop(method, request)
        }
    }

    private func pageRead(_ params: PageReadParams) async throws(ABError) -> ReadEnvelope {
        let view = (params.view ?? "reader").lowercased()
        guard ["reader", "semantic", "both"].contains(view) else {
            throw ABError(.invalidArguments, "view must be reader, semantic, or both")
        }
        let scopeMain = params.scope?.lowercased() == "main"
        let scopeTarget = try (!scopeMain && params.scope?.isEmpty == false)
            ? params.scope.map { text throws(ABError) in try Ref(parsing: text) }
            : nil
        let timeout = try Self.timeout(params.timeoutMs, default: 15_000)
        let collected = try await withPage(
            of: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) -> PageReadBundle in
            let snap = try await page.snapshot(request: SnapshotRequest(
                mode: .full, scope: scopeTarget, maxDepth: params.maxDepth, maxTokens: params.maxTokens))
            let meta = await page.readRuntimeMetadata()
            let dialog = try? await page.dialogStatus()
            return PageReadBundle(tab: page.tabID, snapshot: snap, meta: meta, dialog: dialog)
        }
        return await buildReadEnvelope(params: params, view: view, scopeMain: scopeMain, collected: collected)
    }

    private func buildReadEnvelope(
        params: PageReadParams, view: String, scopeMain: Bool, collected: PageReadBundle
    ) async -> ReadEnvelope {
        let lease = await sessions.control.lease(of: params.session)
        let profile = await sessions.sessions[params.session]?.info.profile?.rawValue
        let readerPayload = view == "semantic" ? nil
            : ReaderDocument(snapshot: collected.snapshot).agentProjection(
                focusMode: params.focus ?? true, scopeMainOnly: scopeMain)
        let semanticPayload = view == "reader" ? nil
            : AgentSemanticPayload.build(from: collected.snapshot)
        let previous = sessions.readBaselines.withLock { $0[params.session]?[collected.tab] }
        let outcome = ReadDiffer.apply(
            previous: previous, generation: collected.snapshot.generation,
            url: collected.snapshot.url, reader: readerPayload, semantic: semanticPayload)
        sessions.readBaselines.withLock { $0[params.session, default: [:]][collected.tab] = outcome.nextBaseline }
        let useDelta = params.delta == true
        let heldBy: String?
        if case .humanControl(let owner, _) = lease.state { heldBy = owner.ownerToken } else { heldBy = nil }
        let scroll = ReadScrollState(
            x: collected.meta.scroll.x, y: collected.meta.scroll.y,
            viewportHeight: collected.meta.scroll.viewportHeight,
            documentHeight: collected.meta.scroll.documentHeight,
            atBottom: collected.meta.scroll.atBottom)
        let media = Self.mapMediaSummaries(collected.meta.media, nodes: collected.snapshot.nodes)
        return ReadEnvelope(
            session: params.session.rawValue, profile: profile, tab: collected.tab.rawValue,
            url: collected.snapshot.url, title: collected.snapshot.title,
            generation: collected.snapshot.generation,
            lease: ReadLeaseSummary(state: lease.state.name.rawValue, heldBy: heldBy, gate: lease.pendingGate),
            dialog: collected.dialog, scroll: scroll,
            reader: useDelta ? outcome.reader : readerPayload,
            semantic: useDelta ? outcome.semantic : semanticPayload,
            media: media, delta: useDelta ? outcome.delta : nil)
    }

    private func pageMedia(_ params: PageMediaParams) async throws(ABError) -> PageMediaResult {
        let timeout = try Self.timeout(params.timeoutMs, default: 10_000)
        let request = MediaControlRequest(
            op: params.op ?? "status", target: params.target, timeSeconds: params.timeSeconds,
            rate: params.rate, volume: params.volume, muted: params.muted)
        let outcome = try await withPage(
            of: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.controlMedia(request, timeout: timeout)
        }
        return PageMediaResult(
            tab: outcome.tab, url: outcome.url, generation: outcome.generation,
            media: outcome.media.map(Self.mapMediaDTO))
    }

    private func pageTranscript(_ params: PageTranscriptParams) async throws(ABError) -> PageTranscriptResult {
        let timeout = try Self.timeout(params.timeoutMs, default: 15_000)
        let outcome = try await withPage(
            of: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.transcript(target: params.target, lang: params.lang, timeout: timeout)
        }
        return PageTranscriptResult(
            tab: outcome.tab, url: outcome.url, language: outcome.language, source: outcome.source,
            availableTracks: outcome.availableTracks.map(Self.mapTrackDTO),
            chapters: outcome.chapters.map { TranscriptChapterDTO(title: $0.title, start: $0.start, end: $0.end) },
            cues: outcome.cues.map { TranscriptCueDTO(start: $0.start, end: $0.end, text: $0.text) })
    }

    private func pageFrames(_ params: PageFramesParams) async throws(ABError) -> PageFramesResult {
        let timeout = try Self.timeout(params.timeoutMs, default: 30_000)
        let times = try params.parsedTimestamps()
        let directory = params.outputDir ?? (configuration.paths.sessionArtifactsDirectory(params.session) + "/frames")
        let request = FrameCaptureRequest(
            target: params.target, timestamps: times, intervalSeconds: params.intervalSeconds,
            count: params.count ?? 4, outputDirectory: directory)
        let outcome = try await withPage(
            of: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.captureFrames(request, timeout: timeout)
        }
        let frames = outcome.frames.map { frame in
            CapturedFrameDTO(
                timestamp: frame.timestamp, path: frame.path,
                width: frame.width, height: frame.height, bytes: frame.bytes)
        }
        return PageFramesResult(tab: outcome.tab, url: outcome.url, frames: frames)
    }

    private func pageFeed(_ params: PageFeedParams) async throws(ABError) -> PageFeedResult {
        let timeout = try Self.timeout(params.timeoutMs, default: 30_000)
        let op = (params.op ?? "load_more").lowercased()
        guard ["load_more", "expand", "comments", "sort"].contains(op) else {
            throw ABError(.invalidArguments, "feed op must be load_more, expand, comments, or sort")
        }
        let limit = min(max(1, params.maxItems ?? 20), 100)
        let request = FeedRequest(
            op: op, target: params.target, sortBy: params.sortBy,
            expand: params.expand ?? false, maxItems: limit, maxScrolls: params.maxScrolls ?? 5)
        let outcome = try await withPage(
            of: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.runFeed(request, timeout: timeout)
        }
        let projection = ReaderDocument(snapshot: outcome.snapshot).agentProjection(focusMode: true)
        var seenInReply = Set<String>()
        var uniqueBlocks: [(key: String, dto: FeedItemDTO)] = []
        for block in projection.blocks {
            let key = block.kind + "|" + block.text
            guard !block.text.isEmpty, seenInReply.insert(key).inserted else { continue }
            uniqueBlocks.append((key, FeedItemDTO(
                id: block.id, kind: block.kind, text: block.text, refs: block.refs, landmark: block.landmark)))
        }
        let prior = sessions.feedSeenKeys.withLock { $0[params.session]?[outcome.snapshot.tab] }
        let priorKeys = (prior?.url == outcome.snapshot.url) ? (prior?.keys ?? []) : []
        let unseen = uniqueBlocks.filter { !priorKeys.contains($0.key) }
        let selected = Array(unseen.prefix(limit))
        let updatedKeys = priorKeys.union(selected.map(\.key))
        sessions.feedSeenKeys.withLock { store in
            store[params.session, default: [:]][outcome.snapshot.tab] = (url: outcome.snapshot.url, keys: updatedKeys)
        }
        let hasRemaining = unseen.count > selected.count
        return PageFeedResult(
            tab: outcome.snapshot.tab, url: outcome.snapshot.url, generation: outcome.snapshot.generation,
            items: selected.map(\.dto), scrollsPerformed: outcome.scrollsPerformed,
            expandedCount: outcome.expandedCount, hasMore: outcome.hasMore || hasRemaining, cursor: outcome.cursor)
    }

    private func downloadStart(_ params: DownloadStartParams) async throws(ABError) -> DownloadStartResult {
        let timeout = try Self.timeout(params.timeoutMs, default: CommandWait.milliseconds(for: .downloadStart))
        let strategy = (params.strategy ?? "auto").lowercased()
        guard ["auto", "browser", "stream"].contains(strategy) else {
            throw ABError(.invalidArguments, "download strategy must be auto, browser, or stream")
        }
        let info = try await withTabs(
            of: params.session, timeout: .seconds(10)
        ) { tabs, policy async throws(ABError) -> DownloadPlan in
            let page = try await tabs.page(for: params.tab)
            try await Self.checkPage(page, in: tabs, policy: policy)
            let url: String
            if let explicit = params.url {
                url = explicit
            } else {
                url = await page.latestURL
            }
            let willStream = strategy == "stream"
                || (strategy == "auto" && params.target == nil && StreamDownloader.isAdaptiveStreamURL(url))
            let needsCheck = params.url != nil || willStream
            if needsCheck, !url.isEmpty {
                try policy.checkNavigation(to: url)
            }
            return DownloadPlan(
                url: url, willStream: willStream,
                cookies: willStream ? try await page.cookies(forURLs: Self.streamCookieURLs(for: url)) : [])
        }
        if info.willStream {
            guard info.url.hasPrefix("http://") || info.url.hasPrefix("https://") else {
                throw ABError(.invalidArguments, "stream download requires an http or https URL")
            }
            let outputDir = params.outputDir ?? configuration.paths.sessionDownloadsDirectory(params.session)
            let request = StreamDownloader.Request(
                url: info.url, format: params.format ?? "best", maxHeight: params.maxHeight,
                subtitles: params.subtitles ?? false, outputDirectory: outputDir,
                saveAs: params.saveAs, timeout: timeout)
            let sessionDir = configuration.paths.sessionDirectory(params.session)
            CommandDispatch.current?.record()
            let outcome = try await StreamDownloader.download(
                request, cookies: info.cookies, sessionDirectory: sessionDir,
                environment: configuration.environment)
            return DownloadStartResult(
                strategy: "stream", url: info.url, path: outcome.path, bytes: outcome.bytes,
                sha256: outcome.sha256, mimeType: outcome.mimeType, files: outcome.files)
        }
        return try await browserDownloadStart(params, fallbackURL: info.url, timeout: timeout)
    }

    private func browserDownloadStart(
        _ params: DownloadStartParams, fallbackURL: String, timeout: Duration
    ) async throws(ABError) -> DownloadStartResult {
        if let target = params.target {
            _ = try await performAction(
                session: params.session, tab: params.tab, timeout: timeout
            ) { page async throws(ABError) in
                try await page.click(
                    target: target, button: .left, doubleClick: false,
                    expectedGeneration: nil, includeSnapshot: false, timeout: timeout)
            }
        } else if let rawURL = params.url {
            let parsed = try PageURL(parsing: rawURL)
            _ = try await withTabs(of: params.session, timeout: timeout) { tabs, policy async throws(ABError) in
                try policy.checkNavigation(to: parsed.rawValue)
                let page = try await tabs.page(for: params.tab)
                return try await page.open(parsed, timeout: timeout)
            }
        }
        let saveAs = try params.saveAs.map { path throws(ABError) in
            let checked = try PathSandbox().validate(path, purpose: "save_as")
            try BrowserDownloads.validateDestination(checked)
            return checked
        }
        let record = try await withTabs(of: params.session, timeout: timeout) { tabs, _ async throws(ABError) in
            try await tabs.waitForDownload(tab: params.tab, timeout: timeout, saveAs: saveAs)
        }
        guard let path = record.path, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            throw ABError(.actionFailed, "download completed without a readable file path")
        }
        return DownloadStartResult(
            strategy: "browser", url: record.url.isEmpty ? fallbackURL : record.url,
            path: path, bytes: Int64(data.count), sha256: SHA256.digestHex(data),
            mimeType: nil, files: [path])
    }

    private static func streamCookieURLs(for url: String) -> [String] {
        guard let host = URLComponents(string: url)?.host?.lowercased() else { return [url] }
        return host == "youtu.be" ? [url, "https://www.youtube.com/"] : [url]
    }

    private static func mapTrackDTO(_ track: PageCaptionTrackInfo) -> MediaTrackDTO {
        MediaTrackDTO(
            lang: track.lang, label: track.label, kind: track.kind, autoGenerated: track.autoGenerated)
    }

    private static func mapMediaDTO(_ info: PageMediaInfo) -> MediaElementDTO {
        MediaElementDTO(
            ref: info.ref, kind: info.kind, paused: info.paused, currentTime: info.currentTime,
            duration: info.duration, playbackRate: info.playbackRate, muted: info.muted,
            volume: info.volume, bufferedEnd: info.bufferedEnd, activeTrack: info.activeTrack,
            captionTracks: info.captionTracks.map(mapTrackDTO))
    }

    private static func mapMediaSummaries(_ media: [PageMediaInfo], nodes: [SnapshotNode]) -> [ReadMediaSummary] {
        var refs: [String] = []
        collectMediaRefs(nodes, into: &refs)
        return media.enumerated().map { index, info in
            let ref = info.ref ?? (index < refs.count ? refs[index] : nil)
            let tracks = info.captionTracks.map { track in
                ReadCaptionTrack(
                    lang: track.lang, label: track.label, kind: track.kind, autoGenerated: track.autoGenerated)
            }
            return ReadMediaSummary(
                ref: ref, kind: info.kind, paused: info.paused, currentTime: info.currentTime,
                duration: info.duration, playbackRate: info.playbackRate, muted: info.muted,
                volume: info.volume, captionTracks: tracks)
        }
    }

    private static func collectMediaRefs(_ nodes: [SnapshotNode], into refs: inout [String]) {
        for node in nodes {
            let role = node.role.lowercased()
            if role == "video" || role == "audio", let ref = node.ref {
                refs.append(ref.description)
            }
            collectMediaRefs(node.children, into: &refs)
        }
    }
}

private struct PageReadBundle: Sendable {
    var tab: TabID
    var snapshot: Snapshot
    var meta: PageRuntimeMetadata
    var dialog: PendingDialog?
}

private struct DownloadPlan: Sendable {
    var url: String
    var willStream: Bool
    var cookies: [CookieRecord]
}
