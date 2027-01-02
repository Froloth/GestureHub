internal import ABCDP
public import ABCore
internal import Foundation

/// Transcript extraction (HTML5 `<track>` / WebVTT + platform player tracks) and keyframe capture.
extension BrowserPage {
    public func transcript(
        target: ActionTarget?,
        lang: String?,
        timeout: Duration = .seconds(15)
    ) async throws(ABError) -> TranscriptOutcome {
        try await ensureAttached()
        let summary = await readPageSummary()
        let deadline = clock.now + timeout
        let htmlResult = try? await readHTML5Transcript(target: target, lang: lang, deadline: deadline)
        if let htmlResult, !htmlResult.cues.isEmpty || !htmlResult.chapters.isEmpty {
            return htmlResult
        }
        if let ytResult = try? await readYouTubeTranscript(lang: lang, url: summary.url, deadline: deadline),
           !ytResult.cues.isEmpty || !ytResult.availableTracks.isEmpty || !ytResult.chapters.isEmpty {
            return ytResult
        }
        let tracks = htmlResult?.availableTracks ?? []
        return TranscriptOutcome(
            tab: tabID.rawValue, url: summary.url, language: htmlResult?.language,
            source: "none", availableTracks: tracks, chapters: htmlResult?.chapters ?? [], cues: [])
    }

    public func captureFrames(
        _ request: FrameCaptureRequest,
        timeout: Duration = .seconds(30)
    ) async throws(ABError) -> FrameCaptureOutcome {
        try await ensureAttached()
        let safeDir = try PathSandbox().validate(request.outputDirectory, purpose: "output_dir")
        let count = min(max(1, request.count), 12)
        let objectID = try await resolveMediaElementID(target: request.target)
        let state = try await readVideoGeometry(objectID: objectID)
        guard state.width >= 2, state.height >= 2 else {
            throw ABError(.actionFailed, "video element has zero rendered size")
        }
        let times = Self.sampleTimestamps(request: request, state: state, count: count)
        let deadline = clock.now + timeout
        let summary = await readPageSummary()
        try? FileManager.default.createDirectory(
            atPath: safeDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var captured: [CapturedFrameInfo] = []
        CommandDispatch.current?.record()
        _ = try? await PageInspector.callElementFunction(
            objectID, "function() { this.pause(); return true; }", sessionID: mainSessionID, on: self)
        for (idx, timestamp) in times.enumerated() {
            if clock.now >= deadline { break }
            let frame = try await grabFrame(
                objectID: objectID, timestamp: timestamp, index: idx,
                state: state, directory: safeDir)
            captured.append(frame)
        }
        _ = try? await PageInspector.callElementFunction(
            objectID,
            "function(t, wasPaused) { this.currentTime = t; if (!wasPaused) { this.play().catch(() => {}); } }",
            arguments: [.number(state.currentTime), .bool(state.paused)],
            sessionID: mainSessionID, on: self)
        return FrameCaptureOutcome(tab: tabID.rawValue, url: summary.url, frames: captured)
    }

    private struct VideoGeometry {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var currentTime: Double
        var duration: Double?
        var paused: Bool
    }

    private func readVideoGeometry(objectID: String) async throws(ABError) -> VideoGeometry {
        let script = """
            function() {
              const r = this.getBoundingClientRect();
              return {
                x: Math.max(0, r.left),
                y: Math.max(0, r.top),
                width: r.width,
                height: r.height,
                currentTime: Number.isFinite(this.currentTime) ? this.currentTime : 0,
                duration: Number.isFinite(this.duration) ? this.duration : null,
                paused: Boolean(this.paused)
              };
            }
            """
        let value = try await PageInspector.callElementFunction(
            objectID, script, sessionID: mainSessionID, on: self)
        guard case .number(let x) = value["x"],
              case .number(let y) = value["y"],
              case .number(let width) = value["width"],
              case .number(let height) = value["height"]
        else {
            throw ABError(.actionFailed, "cannot measure video bounding box")
        }
        let current = value["currentTime"].flatMap { if case .number(let num) = $0 { num } else { nil } } ?? 0
        let duration = value["duration"].flatMap { val -> Double? in
            if case .number(let num) = val, num.isFinite, num > 0 { num } else { nil }
        }
        return VideoGeometry(
            x: x, y: y, width: width, height: height,
            currentTime: current, duration: duration, paused: value["paused"]?.boolValue ?? true)
    }

    private static func sampleTimestamps(
        request: FrameCaptureRequest, state: VideoGeometry, count: Int
    ) -> [Double] {
        if let explicit = request.timestamps, !explicit.isEmpty {
            return Array(explicit.filter { $0.isFinite && $0 >= 0 }.prefix(12))
        }
        if let interval = request.intervalSeconds, interval > 0 {
            let maxTime = state.duration ?? (state.currentTime + interval * Double(count))
            return (0..<count).compactMap { idx in
                let value = state.currentTime + Double(idx) * interval
                return value <= maxTime ? value : nil
            }
        }
        guard let duration = state.duration, duration > 0 else { return [state.currentTime] }
        if count == 1 { return [min(state.currentTime, duration)] }
        let step = duration / Double(count + 1)
        return (1...count).map { step * Double($0) }
    }

    private func grabFrame(
        objectID: String, timestamp: Double, index: Int, state: VideoGeometry, directory: String
    ) async throws(ABError) -> CapturedFrameInfo {
        let seekScript = """
            async function(t) {
              if (Math.abs(this.currentTime - t) > 0.05) {
                await new Promise((resolve) => {
                  const timer = setTimeout(resolve, 2000);
                  this.addEventListener('seeked', () => { clearTimeout(timer); resolve(); }, { once: true });
                  this.currentTime = t;
                });
              }
              await new Promise((resolve) => setTimeout(resolve, 80));
              return this.currentTime;
            }
            """
        _ = try? await PageInspector.callElementFunction(
            objectID, seekScript, arguments: [.number(timestamp)],
            awaitPromise: true, sessionID: mainSessionID, on: self)
        let clip: JSONValue = [
            "x": .number(state.x),
            "y": .number(state.y),
            "width": .number(state.width),
            "height": .number(state.height),
            "scale": 1
        ]
        let shot = try await send(
            "Page.captureScreenshot",
            params: ["format": "png", "clip": clip],
            sessionID: mainSessionID)
        guard let base64 = shot["data"]?.stringValue, let data = Data(base64Encoded: base64) else {
            throw ABError(.engineError, "frame capture returned no image data")
        }
        let ms = Int((timestamp * 1000.0).rounded())
        let filePath = directory + "/frame-\(tabID.rawValue)-\(index + 1)-\(ms)ms.png"
        do {
            try data.write(to: URL(fileURLWithPath: filePath), options: .atomic)
        } catch {
            throw ABError(.actionFailed, "cannot write captured frame: \(error.localizedDescription)")
        }
        return CapturedFrameInfo(
            timestamp: timestamp, path: filePath,
            width: Int(state.width.rounded()), height: Int(state.height.rounded()), bytes: data.count)
    }

    private func readHTML5Transcript(
        target: ActionTarget?, lang: String?, deadline: ContinuousClock.Instant
    ) async throws(ABError) -> TranscriptOutcome {
        let objectID = try await resolveMediaElementID(target: target)
        let preferred = PageInspector.jsString(lang ?? "")
        let script = """
            async function(preferredLang) {
              const tracks = Array.from(this.querySelectorAll('track'));
              const info = tracks.map((tr) => ({
                lang: tr.srclang || '',
                label: tr.label || '',
                kind: tr.kind || 'subtitles',
                src: tr.src || '',
                autoGenerated: (tr.label || '').toLowerCase().includes('auto')
              }));
              const readLoaded = (kindSet) => {
                const textTracks = Array.from(this.textTracks || []);
                const matching = textTracks.filter((t) => kindSet.includes(t.kind));
                const pick = (preferredLang && matching.find((t) => t.language === preferredLang)) || matching[0];
                if (!pick || !pick.cues || pick.cues.length === 0) return null;
                return {
                  lang: pick.language || null,
                  cues: Array.from(pick.cues).map((c) => ({
                    start: c.startTime, end: c.endTime, text: c.text || ''
                  }))
                };
              };
              const fetchTrack = async (kindSet) => {
                const matching = info.filter((t) => kindSet.includes(t.kind) && t.src);
                const pick = (preferredLang && matching.find((t) => t.lang === preferredLang)) || matching[0];
                if (!pick) return null;
                try {
                  const res = await fetch(pick.src);
                  if (!res.ok) return null;
                  return { lang: pick.lang || null, vtt: await res.text() };
                } catch (_) { return null; }
              };
              const subLoaded = readLoaded(['subtitles', 'captions']);
              const subFetched = subLoaded ? null : await fetchTrack(['subtitles', 'captions']);
              const chapLoaded = readLoaded(['chapters']);
              const chapFetched = chapLoaded ? null : await fetchTrack(['chapters']);
              return { tracks: info, subLoaded, subFetched, chapLoaded, chapFetched };
            }
            """
        _ = deadline
        let value = try await PageInspector.callElementFunction(
            objectID, script, arguments: [.string(lang ?? "")],
            awaitPromise: true, sessionID: mainSessionID, on: self)
        _ = preferred
        return Self.decodeHTML5Transcript(value, tab: tabID.rawValue, url: currentURL)
    }

    private static func decodeHTML5Transcript(_ value: JSONValue, tab: String, url: String) -> TranscriptOutcome {
        let tracks = (value["tracks"]?.arrayValue ?? []).map { item in
            PageCaptionTrackInfo(
                lang: item["lang"]?.stringValue ?? "",
                label: item["label"]?.stringValue ?? "",
                kind: item["kind"]?.stringValue ?? "subtitles",
                autoGenerated: item["autoGenerated"]?.boolValue ?? false)
        }
        let cues: [WebVTTParser.Cue]
        let language: String?
        let source: String
        if case .object(let loaded) = value["subLoaded"], let list = loaded["cues"]?.arrayValue {
            language = loaded["lang"]?.stringValue
            source = "html5_track"
            cues = decodeCues(list)
        } else if case .object(let fetched) = value["subFetched"], let vtt = fetched["vtt"]?.stringValue {
            language = fetched["lang"]?.stringValue
            source = "html5_vtt"
            cues = WebVTTParser.parseVTT(vtt)
        } else {
            language = nil
            source = "none"
            cues = []
        }
        let chapters: [TranscriptChapterInfo]
        if case .object(let loaded) = value["chapLoaded"], let list = loaded["cues"]?.arrayValue {
            chapters = decodeCues(list).map { TranscriptChapterInfo(title: $0.text, start: $0.start, end: $0.end) }
        } else if case .object(let fetched) = value["chapFetched"], let vtt = fetched["vtt"]?.stringValue {
            chapters = WebVTTParser.parseVTT(vtt).map { cue in
                TranscriptChapterInfo(title: cue.text, start: cue.start, end: cue.end)
            }
        } else {
            chapters = []
        }
        return TranscriptOutcome(
            tab: tab, url: url, language: language, source: source,
            availableTracks: tracks, chapters: chapters, cues: cues)
    }

    private static func decodeCues(_ list: [JSONValue]) -> [WebVTTParser.Cue] {
        list.compactMap { item in
            guard case .number(let start) = item["start"],
                  case .number(let end) = item["end"],
                  let text = item["text"]?.stringValue
            else { return nil }
            return WebVTTParser.Cue(start: start, end: end, text: text)
        }
    }

    private func readYouTubeTranscript(
        lang: String?, url: String, deadline: ContinuousClock.Instant
    ) async throws(ABError) -> TranscriptOutcome {
        let host = URLComponents(string: url)?.host?.lowercased() ?? ""
        guard host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be" else {
            throw ABError(.targetNotFound, "not a YouTube watch page")
        }
        let script = Self.youTubeTranscriptScript(preferredLang: PageInspector.jsString(lang ?? ""))
        let response = try await evaluateInMainFrame(
            script, world: .main, awaitPromise: true, deadline: deadline, what: "youtube transcript")
        let value = response["result"]?["value"] ?? .null
        let tracks = (value["tracks"]?.arrayValue ?? []).map { item in
            PageCaptionTrackInfo(
                lang: item["lang"]?.stringValue ?? "", label: item["label"]?.stringValue ?? "",
                kind: "captions", autoGenerated: item["autoGenerated"]?.boolValue ?? false)
        }
        let chapters = Self.parseYouTubeChapters(value["chapters"]?.arrayValue ?? [])
        let json3 = value["json3"]?.stringValue ?? ""
        let cues = json3.isEmpty ? [] : WebVTTParser.parseYouTubeJSON3(json3)
        return TranscriptOutcome(
            tab: tabID.rawValue, url: url, language: value["lang"]?.stringValue,
            source: cues.isEmpty ? "none" : "youtube_timedtext",
            availableTracks: tracks, chapters: chapters, cues: cues)
    }

    private static func youTubeTranscriptScript(preferredLang: String) -> String {
        """
        (async () => {
          const preferredLang = \(preferredLang);
          const pr = window.ytInitialPlayerResponse;
          const list = pr?.captions?.playerCaptionsTracklistRenderer?.captionTracks || [];
          const tracks = list.map((t) => ({
            lang: t.languageCode || '',
            label: (t.name && (t.name.simpleText || (t.name.runs || []).map((r) => r.text).join(''))) || '',
            kind: 'captions', autoGenerated: t.kind === 'asr', baseUrl: t.baseUrl || ''
          }));
          const overlayRoot = window.ytInitialData?.playerOverlays || pr?.playerOverlays;
          const markers = overlayRoot?.playerOverlayRenderer?.decoratedPlayerBarRenderer
            ?.decoratedPlayerBarRenderer?.playerBar?.multiMarkersPlayerBarRenderer?.markersMap || [];
          const chapterList = [];
          for (const m of markers) {
            for (const c of (m?.value?.chapters || [])) {
              const r = c.chapterRenderer;
              if (!r) continue;
              const title = r.title?.simpleText || (r.title?.runs || []).map((x) => x.text).join('') || '';
              const start = Number(r.timeRangeStartMillis || 0) / 1000;
              if (title) chapterList.push({ title, start });
            }
          }
          const chosen = (preferredLang && tracks.find((t) => t.lang === preferredLang))
            || tracks.find((t) => !t.autoGenerated) || tracks[0];
          if (!chosen || !chosen.baseUrl) return { tracks, chapters: chapterList, json3: null, lang: null };
          try {
            const sep = chosen.baseUrl.includes('?') ? '&' : '?';
            const res = await fetch(chosen.baseUrl + sep + 'fmt=json3', { credentials: 'include' });
            if (!res.ok) return { tracks, chapters: chapterList, json3: null, lang: chosen.lang };
            return { tracks, chapters: chapterList, json3: await res.text(), lang: chosen.lang };
          } catch (_) { return { tracks, chapters: chapterList, json3: null, lang: chosen.lang }; }
        })()
        """
    }

    private static func parseYouTubeChapters(_ raw: [JSONValue]) -> [TranscriptChapterInfo] {
        let items: [(title: String, start: Double)] = raw.compactMap { item in
            guard let title = item["title"]?.stringValue, !title.isEmpty,
                  case .number(let start) = item["start"], start.isFinite
            else { return nil }
            return (title, start)
        }
        return items.enumerated().map { idx, entry in
            let end = idx + 1 < items.count ? items[idx + 1].start : nil
            return TranscriptChapterInfo(title: entry.title, start: entry.start, end: end)
        }
    }
}
