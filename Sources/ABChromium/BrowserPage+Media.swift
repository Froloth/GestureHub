internal import ABCDP
public import ABCore
internal import Foundation

/// Result types for `media`, `transcript`, and `frames` operations on `<video>`/`<audio>` elements.
public struct TranscriptChapterInfo: Sendable, Equatable {
    public var title: String
    public var start: Double
    public var end: Double?
}

public struct TranscriptOutcome: Sendable, Equatable {
    public var tab: String
    public var url: String
    public var language: String?
    public var source: String
    public var availableTracks: [PageCaptionTrackInfo]
    public var chapters: [TranscriptChapterInfo]
    public var cues: [WebVTTParser.Cue]
}

public struct CapturedFrameInfo: Sendable, Equatable {
    public var timestamp: Double
    public var path: String
    public var width: Int
    public var height: Int
    public var bytes: Int
}

public struct MediaControlRequest: Sendable, Equatable {
    public var op: String
    public var target: ActionTarget?
    public var timeSeconds: Double?
    public var rate: Double?
    public var volume: Double?
    public var muted: Bool?

    public init(
        op: String,
        target: ActionTarget? = nil,
        timeSeconds: Double? = nil,
        rate: Double? = nil,
        volume: Double? = nil,
        muted: Bool? = nil
    ) {
        self.op = op
        self.target = target
        self.timeSeconds = timeSeconds
        self.rate = rate
        self.volume = volume
        self.muted = muted
    }
}

public struct FrameCaptureRequest: Sendable, Equatable {
    public var target: ActionTarget?
    public var timestamps: [Double]?
    public var intervalSeconds: Double?
    public var count: Int
    public var outputDirectory: String

    public init(
        target: ActionTarget? = nil,
        timestamps: [Double]? = nil,
        intervalSeconds: Double? = nil,
        count: Int = 4,
        outputDirectory: String
    ) {
        self.target = target
        self.timestamps = timestamps
        self.intervalSeconds = intervalSeconds
        self.count = count
        self.outputDirectory = outputDirectory
    }
}

public struct MediaControlOutcome: Sendable, Equatable {
    public var tab: String
    public var url: String
    public var generation: Int
    public var media: [PageMediaInfo]
}

public struct FrameCaptureOutcome: Sendable, Equatable {
    public var tab: String
    public var url: String
    public var frames: [CapturedFrameInfo]
}

extension BrowserPage {
    public func controlMedia(
        _ request: MediaControlRequest,
        timeout: Duration = .seconds(10)
    ) async throws(ABError) -> MediaControlOutcome {
        try await ensureAttached()
        let allowed = Set(["status", "play", "pause", "seek", "rate", "volume", "mute"])
        let op = request.op.lowercased()
        guard allowed.contains(op) else {
            throw ABError(.invalidArguments, "unknown media op \(op)")
        }
        if let rate = request.rate, !(0.25...4.0).contains(rate) {
            throw ABError(.invalidArguments, "rate must be between 0.25 and 4.0")
        }
        if let volume = request.volume, !(0.0...1.0).contains(volume) {
            throw ABError(.invalidArguments, "volume must be between 0.0 and 1.0")
        }
        if op == "seek", !(request.timeSeconds?.isFinite == true) {
            throw ABError(.invalidArguments, "seek requires a finite time_seconds value")
        }
        if op == "rate", request.rate == nil {
            throw ABError(.invalidArguments, "rate requires a rate value between 0.25 and 4.0")
        }
        if op == "volume", request.volume == nil {
            throw ABError(.invalidArguments, "volume requires a volume value between 0.0 and 1.0")
        }
        if op == "mute", request.muted == nil {
            throw ABError(.invalidArguments, "mute requires a muted boolean value")
        }
        if op != "status" {
            let objectID = try await resolveMediaElementID(target: request.target)
            CommandDispatch.current?.record()
            try await applyMediaOp(op, request: request, objectID: objectID, timeout: timeout)
        }
        let summary = await readPageSummary()
        let meta = await readRuntimeMetadata()
        return MediaControlOutcome(
            tab: tabID.rawValue, url: summary.url, generation: refs.generation, media: meta.media)
    }

    private func applyMediaOp(
        _ op: String,
        request: MediaControlRequest,
        objectID: String,
        timeout: Duration
    ) async throws(ABError) {
        _ = timeout
        let script = """
            async function(op, timeSeconds, rate, volume, muted) {
              if (op === 'play') { await this.play(); }
              else if (op === 'pause') { this.pause(); }
              else if (op === 'seek' && typeof timeSeconds === 'number') {
                this.currentTime = Math.max(0, timeSeconds);
              }
              else if (op === 'rate' && typeof rate === 'number') { this.playbackRate = rate; }
              else if (op === 'volume' && typeof volume === 'number') { this.volume = volume; }
              else if (op === 'mute' && typeof muted === 'boolean') { this.muted = muted; }
              return true;
            }
            """
        let args: [JSONValue] = [
            .string(op),
            request.timeSeconds.map(JSONValue.number) ?? .null,
            request.rate.map(JSONValue.number) ?? .null,
            request.volume.map(JSONValue.number) ?? .null,
            request.muted.map(JSONValue.bool) ?? .null
        ]
        _ = try await PageInspector.callElementFunction(
            objectID, script, arguments: args, awaitPromise: true, sessionID: mainSessionID, on: self)
    }

    func resolveMediaElementID(target: ActionTarget?) async throws(ABError) -> String {
        if let target {
            guard let resolved = try await TargetResolver.resolveOnce(target, expectedGeneration: nil, on: self) else {
                throw ABError(.targetNotFound, "no media element matches \(target)")
            }
            return resolved.objectID
        }
        let contextID = try await isolatedContextID(frameID: mainFrameID, sessionID: mainSessionID)
        let selectorScript = """
            (() => {
              const all = Array.from(document.querySelectorAll('video, audio'));
              if (all.length === 0) return null;
              const playing = all.find((el) => !el.paused);
              if (playing) return playing;
              return all.sort((a, b) => {
                const ra = a.getBoundingClientRect(), rb = b.getBoundingClientRect();
                return (rb.width * rb.height) - (ra.width * ra.height);
              })[0];
            })()
            """
        let found = try await send(
            "Runtime.evaluate",
            params: [
                "expression": .string(selectorScript),
                "contextId": .number(Double(contextID)),
                "returnByValue": false
            ],
            sessionID: mainSessionID)
        guard let objectID = found["result"]?["objectId"]?.stringValue else {
            throw ABError(.targetNotFound, "no video or audio element found on this page")
        }
        return objectID
    }
}
