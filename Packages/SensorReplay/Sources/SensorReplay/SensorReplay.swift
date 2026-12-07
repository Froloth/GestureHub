// SPDX-License-Identifier: MIT
// Copyright (c) 2026 oozoofrog and GestureHub contributors.
//
// Zero-dependency sensor replay SDK for iOS/watchOS test apps.
// A host tool (GestureHub `SensorReplayStager`, or mac-pilot) stages a v1 timeline JSON into the app's
// Documents folder as `<prefix><UUID>.json` and then publishes it with an empty `<file>.ready` marker.
// `receiveNext()` claims a ready file with an atomic `.ready` -> `.claim` rename, decodes it in memory and
// removes the fixture and both markers from Documents before it returns, on success and on failure.
import AVFAudio
import CoreLocation
import Foundation
import ImageIO

public struct SensorReplay: Sendable {
    public struct InvalidFixture: Error, LocalizedError, Equatable {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    public struct Vector: Decodable, Sendable { public let x, y, z: Double }
    public struct Motion: Decodable, Sendable { public let accelerationG, rotationRate: Vector?; public let steps: Int? }
    public struct Workout: Decodable, Sendable {
        public let heartRateBPM, distanceMeters, activeEnergyKcal, cadenceSPM: Double?
        public let phase: String?
    }
    public struct Location: Decodable, Sendable {
        public let latitude, longitude: Double
        public let altitudeMeters, horizontalAccuracyMeters, verticalAccuracyMeters, speedMPS, courseDegrees: Double?
        public func location(at date: Date) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: longitude), altitude: altitudeMeters ?? 0,
                       horizontalAccuracy: horizontalAccuracyMeters ?? 0,
                       verticalAccuracy: verticalAccuracyMeters ?? (altitudeMeters == nil ? -1 : 0),
                       course: courseDegrees ?? -1, speed: speedMPS ?? -1, timestamp: date)
        }
    }
    public struct Microphone: Decodable, Sendable {
        public let sampleRate: Int, pcmS16LE: Data
        /// Mono 16-bit PCM buffer at `sampleRate`.
        public func buffer() throws -> AVAudioPCMBuffer {
            guard (8000...192_000).contains(sampleRate), !pcmS16LE.isEmpty, pcmS16LE.count.isMultiple(of: 2) else {
                throw InvalidFixture("Invalid mono PCM16LE microphone sample.")
            }
            let frames = AVAudioFrameCount(pcmS16LE.count / 2)
            let byteCount = Int(frames) * MemoryLayout<Int16>.stride
            guard let fmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
                  let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames),
                  let ch = buf.int16ChannelData else { throw InvalidFixture("Cannot allocate microphone buffer.") }
            buf.frameLength = frames
            _ = pcmS16LE.copyBytes(to: UnsafeMutableRawBufferPointer(start: ch[0], count: byteCount), count: byteCount)
            return buf
        }
    }
    public struct Camera: Decodable, Sendable {
        public let imageData: Data
        /// Decoded PNG or JPEG frame, at most 8192 px per side and 16 megapixels.
        public func image() throws -> CGImage {
            guard let src = CGImageSourceCreateWithData(imageData as CFData, nil),
                  let kind = CGImageSourceGetType(src) as String?, ["public.jpeg", "public.png"].contains(kind),
                  let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
                  (1...8192).contains(w), (1...8192).contains(h), w * h <= 16_777_216,
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                throw InvalidFixture("Expected a decodable PNG or JPEG frame up to 16 megapixels.")
            }
            return img
        }
    }

    public enum Input: Sendable {
        case motion(Motion), workout(Workout), location(Location), microphone(Microphone), camera(Camera)
    }

    public struct Event: Decodable, Sendable {
        public let offsetMs: Int, input: Input
        private enum Key: String, CodingKey, CaseIterable { case offsetMs, motion, workout, location, microphone, camera }
        private struct AnyKey: CodingKey {
            var stringValue: String
            var intValue: Int?
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { self.intValue = intValue; self.stringValue = "\(intValue)" }
        }
        public init(from decoder: Decoder) throws {
            let raw = try decoder.container(keyedBy: AnyKey.self)
            let known = Set(Key.allCases.map(\.rawValue))
            if let extra = raw.allKeys.first(where: { !known.contains($0.stringValue) }) {
                throw InvalidFixture("Unknown event key \"\(extra.stringValue)\".")
            }
            let c = try decoder.container(keyedBy: Key.self)
            offsetMs = try c.decode(Int.self, forKey: .offsetMs)
            let keys = c.allKeys.filter { $0 != .offsetMs }
            guard keys.count == 1, let key = keys.first else { throw InvalidFixture("Expected exactly one sensor per event.") }
            switch key {
            case .motion:
                let v = try c.decode(Motion.self, forKey: key)
                try SensorReplay.require((v.steps != nil || v.accelerationG != nil || v.rotationRate != nil)
                                         && (v.steps.map { $0 >= 0 } ?? true), "Invalid motion sample.")
                input = .motion(v)
            case .workout:
                let v = try c.decode(Workout.self, forKey: key)
                let m = [v.heartRateBPM, v.distanceMeters, v.activeEnergyKcal, v.cadenceSPM].compactMap { $0 }
                try SensorReplay.require((!m.isEmpty || v.phase != nil) && m.allSatisfy { $0.isFinite && $0 >= 0 }
                                         && (v.phase.map(["running", "paused", "ended"].contains) ?? true), "Invalid workout sample.")
                input = .workout(v)
            case .location:
                let v = try c.decode(Location.self, forKey: key)
                try SensorReplay.require((-90...90).contains(v.latitude) && (-180...180).contains(v.longitude), "Invalid location coordinates.")
                let nonNeg = [v.horizontalAccuracyMeters, v.verticalAccuracyMeters, v.speedMPS].compactMap { $0 }
                try SensorReplay.require(nonNeg.allSatisfy { $0.isFinite && $0 >= 0 } && (v.altitudeMeters?.isFinite ?? true)
                                         && (v.courseDegrees.map { (0..<360).contains($0) } ?? true),
                                         "Location accuracy and speed must be zero or more; course must be 0 to under 360.")
                input = .location(v)
            case .microphone:
                let v = try c.decode(Microphone.self, forKey: key)
                try SensorReplay.require((8000...192_000).contains(v.sampleRate) && !v.pcmS16LE.isEmpty
                                         && v.pcmS16LE.count.isMultiple(of: 2), "Invalid mono PCM16LE sample.")
                input = .microphone(v)
            case .camera:
                let v = try c.decode(Camera.self, forKey: key)
                _ = try v.image()
                input = .camera(v)
            case .offsetMs:
                throw InvalidFixture("Missing sensor payload.")
            }
        }
    }

    /// Largest accepted fixture: 16 MiB.
    public static let byteLimit = 16 * 1024 * 1024
    public static let maxEvents = 100_000
    /// Offsets are milliseconds from replay start, at most one day.
    public static let maxOffsetMs = 86_400_000
    /// File name prefix GestureHub writes.
    public static let defaultPrefix = "GestureHubReplay-"
    /// Every prefix `receiveNext()` accepts (GestureHub first, then mac-pilot compatibility).
    public static let acceptedPrefixes = ["GestureHubReplay-", "MacPilotReplay-"]

    public let events: [Event]
    private struct Document: Decodable { let version: Int, events: [Event] }
    static func require(_ ok: Bool, _ msg: String) throws { if !ok { throw InvalidFixture(msg) } }

    /// Decodes and validates a whole v1 timeline. Any invalid event rejects the whole replay.
    public init(data: Data) throws {
        try Self.require(data.count <= Self.byteLimit, "Fixture exceeds 16 MiB.")
        let doc: Document
        do { doc = try JSONDecoder().decode(Document.self, from: data) } catch let e as InvalidFixture { throw e } catch {
            throw InvalidFixture("Invalid timeline JSON: \(error.localizedDescription)")
        }
        try Self.require(doc.version == 1, "Expected version 1.")
        try Self.require((1...Self.maxEvents).contains(doc.events.count), "Expected 1 to 100000 events.")
        var prev = 0
        for e in doc.events {
            try Self.require((prev...Self.maxOffsetMs).contains(e.offsetMs), "Offsets must increase or stay equal within one day.")
            prev = e.offsetMs
        }
        events = doc.events
    }

    // MARK: Staged files

    public static func filename(id: UUID, prefix: String = defaultPrefix) -> String { "\(prefix)\(id.uuidString).json" }

    static func documents(create: Bool) throws -> URL {
        try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: create)
    }

    static func isMissing(_ err: Error) -> Bool {
        if let c = err as? CocoaError { return c.code == .fileNoSuchFile || c.code == .fileReadNoSuchFile }
        return (err as NSError).domain == NSPOSIXErrorDomain && (err as NSError).code == Int(ENOENT)
    }

    /// Parses `<prefix><UUID>.json.ready` and returns its prefix and id. Anything else returns nil.
    static func parseReadyMarker(_ name: String) -> (prefix: String, id: UUID)? {
        guard name.hasSuffix(".json.ready") else { return nil }
        for prefix in acceptedPrefixes where name.hasPrefix(prefix) {
            let core = name.dropFirst(prefix.count).dropLast(".json.ready".count)
            guard let id = UUID(uuidString: String(core)), filename(id: id, prefix: prefix) + ".ready" == name else { return nil }
            return (prefix, id)
        }
        return nil
    }

    /// Reads the file into memory (size-checked first) and validates it.
    static func load(file: URL) throws -> Self {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        try Self.require(size <= byteLimit, "Fixture exceeds 16 MiB.")
        return try Self(data: Data(contentsOf: file))
    }

    public static func load(id: UUID) throws -> Self { try load(id: id, in: nil) }
    static func load(id: UUID, in dir: URL?) throws -> Self {
        let dir = try dir ?? documents(create: false)
        var lastError: Error = InvalidFixture("No staged fixture for \(id.uuidString).")
        for prefix in acceptedPrefixes {
            do { return try load(file: dir.appendingPathComponent(filename(id: id, prefix: prefix))) } catch where isMissing(error) {
                continue
            } catch { lastError = error; break }
        }
        throw lastError
    }

    /// Deletes the fixture and its `.ready`/`.claim` markers for every accepted prefix.
    public static func remove(id: UUID) throws { try remove(id: id, in: nil) }
    static func remove(id: UUID, in dir: URL?) throws {
        let dir = try dir ?? documents(create: false)
        for prefix in acceptedPrefixes { try remove(id: id, prefix: prefix, in: dir) }
    }
    static func remove(id: UUID, prefix: String, in dir: URL) throws {
        for s in ["", ".ready", ".claim"] {
            do { try FileManager.default.removeItem(at: dir.appendingPathComponent(filename(id: id, prefix: prefix) + s)) }
            catch where isMissing(error) {}
        }
    }

    /// Waits for the next ready fixture in Documents, claims it, decodes it in memory and deletes it.
    /// Unready fixtures (no `.ready` marker) are ignored. Cancelling the task ends the wait with `CancellationError`.
    public static func receiveNext() async throws -> (id: UUID, replay: SensorReplay) { try await receiveNext(in: nil) }
    static func receiveNext(in customDir: URL?, pollInterval: Duration = .milliseconds(250)) async throws -> (id: UUID, replay: SensorReplay) {
        let fm = FileManager.default
        let dir = try customDir ?? documents(create: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        while true {
            try Task.checkCancellation()
            if let claimed = try claimNext(in: dir) { return claimed }
            try await Task.sleep(for: pollInterval)
        }
    }

    /// One scan: claims the oldest ready fixture (FIFO by file timestamp, then name), or returns nil when none is ready.
    static func claimNext(in dir: URL) throws -> (id: UUID, replay: SensorReplay)? {
        let fm = FileManager.default
        let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey])
        let readyEntries: [(name: String, date: Date, prefix: String, id: UUID)] = urls.compactMap { url in
            let name = url.lastPathComponent
            guard let (prefix, id) = parseReadyMarker(name) else { return nil }
            let vals = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let date = vals?.contentModificationDate ?? vals?.creationDate ?? .distantPast
            return (name, date, prefix, id)
        }.sorted { a, b in
            a.date != b.date ? a.date < b.date : a.name < b.name
        }
        for entry in readyEntries {
            let base = filename(id: entry.id, prefix: entry.prefix)
            let readyURL = dir.appendingPathComponent(base + ".ready")
            let claimURL = dir.appendingPathComponent(base + ".claim")
            // Atomic claim: only one listener wins the rename; others see ENOENT and move on.
            do { try fm.moveItem(at: readyURL, to: claimURL) }
            catch where isMissing(error) { continue }
            catch let err as CocoaError where err.code == .fileWriteFileExists { continue }
            defer { try? remove(id: entry.id, prefix: entry.prefix, in: dir) }
            return (entry.id, try load(file: dir.appendingPathComponent(base)))
        }
        return nil
    }

    /// Delivers events in order at their offsets from now, on a `ContinuousClock`.
    @MainActor public func play(_ consume: @MainActor (Event) throws -> Void) async throws {
        let clock = ContinuousClock(), start = clock.now
        for e in events {
            let target = start.advanced(by: .milliseconds(e.offsetMs))
            if target > clock.now {
                try await clock.sleep(until: target, tolerance: nil)
            }
            try Task.checkCancellation()
            try consume(e)
        }
    }
}
