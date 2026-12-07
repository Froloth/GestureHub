// SPDX-License-Identifier: MIT
import XCTest
@testable import SensorReplay

final class SensorReplayTests: XCTestCase {
    private let onePixelPNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sensor-replay-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func timeline(_ events: String) -> Data { Data(("{\"version\":1,\"events\":[" + events + "]}").utf8) }

    @MainActor func testFiveChannelsArriveInOrder() async throws {
        let bytes = timeline("""
          {"offsetMs":0,"motion":{"steps":5,"accelerationG":{"x":1,"y":0,"z":0}}},
          {"offsetMs":1,"workout":{"heartRateBPM":120,"phase":"running"}},
          {"offsetMs":1,"location":{"latitude":37.5,"longitude":127}},
          {"offsetMs":2,"microphone":{"sampleRate":16000,"pcmS16LE":"AQD//w=="}},
          {"offsetMs":3,"camera":{"imageData":"\(onePixelPNG)"}}
        """)
        var order = [String]()
        try await SensorReplay(data: bytes).play { event in
            switch event.input {
            case .motion(let m): XCTAssertEqual(m.steps, 5); order.append("motion")
            case .workout(let w): XCTAssertEqual(w.heartRateBPM, 120); order.append("workout")
            case .location(let l): XCTAssertEqual(l.location(at: Date()).coordinate.latitude, 37.5); order.append("location")
            case .microphone(let m):
                let buffer = try m.buffer()
                XCTAssertEqual(buffer.frameLength, 2)
                XCTAssertEqual(buffer.int16ChannelData?[0][1], -1)
                order.append("microphone")
            case .camera(let c): XCTAssertEqual(try c.image().width, 1); order.append("camera")
            }
        }
        XCTAssertEqual(order, ["motion", "workout", "location", "microphone", "camera"])
    }

    func testTimelineValidationRejectsBadDocuments() {
        let bad: [(String, String)] = [
            ("version 2", #"{"version":2,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#),
            ("no events", #"{"version":1,"events":[]}"#),
            ("two sensors", #"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":1},"workout":{"phase":"ended"}}]}"#),
            ("no sensor", #"{"version":1,"events":[{"offsetMs":0}]}"#),
            ("unknown phase", #"{"version":1,"events":[{"offsetMs":0,"workout":{"phase":"sprinting"}}]}"#),
            ("negative steps", #"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":-1}}]}"#),
            ("odd pcm", #"{"version":1,"events":[{"offsetMs":0,"microphone":{"sampleRate":16000,"pcmS16LE":"AQ=="}}]}"#),
            ("low sample rate", #"{"version":1,"events":[{"offsetMs":0,"microphone":{"sampleRate":100,"pcmS16LE":"AQD//w=="}}]}"#),
            ("not an image", #"{"version":1,"events":[{"offsetMs":0,"camera":{"imageData":"AAAA"}}]}"#),
            ("not json", "not-json"),
        ]
        for (label, doc) in bad { XCTAssertThrowsError(try SensorReplay(data: Data(doc.utf8)), label) }
        XCTAssertThrowsError(try SensorReplay(data: Data(count: SensorReplay.byteLimit + 1)), "oversize")
    }

    func testOffsetsMustBeMonotonicWithinOneDay() throws {
        XCTAssertThrowsError(try SensorReplay(data: timeline(#"{"offsetMs":1,"motion":{"steps":2}},{"offsetMs":0,"workout":{"phase":"ended"}}"#)))
        XCTAssertThrowsError(try SensorReplay(data: timeline(#"{"offsetMs":-1,"motion":{"steps":2}}"#)))
        XCTAssertThrowsError(try SensorReplay(data: timeline(#"{"offsetMs":86400001,"motion":{"steps":2}}"#)))
        let edge = try SensorReplay(data: timeline(#"{"offsetMs":0,"motion":{"steps":1}},{"offsetMs":0,"motion":{"steps":2}},{"offsetMs":86400000,"motion":{"steps":3}}"#))
        XCTAssertEqual(edge.events.map(\.offsetMs), [0, 0, 86_400_000])
    }

    func testLocationDefaultsAndBounds() throws {
        let events = try SensorReplay(data: timeline("""
          {"offsetMs":0,"location":{"latitude":37.5,"longitude":127.0,"altitudeMeters":48.5}},
          {"offsetMs":1,"location":{"latitude":37.5,"longitude":127.0}},
          {"offsetMs":2,"location":{"latitude":37.5,"longitude":127.0,"verticalAccuracyMeters":3.25,"courseDegrees":359.5,"speedMPS":0}}
        """)).events
        guard case .location(let a) = events[0].input, case .location(let b) = events[1].input, case .location(let c) = events[2].input else {
            return XCTFail("Expected location events")
        }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(a.location(at: now).altitude, 48.5)
        XCTAssertEqual(a.location(at: now).verticalAccuracy, 0)
        XCTAssertEqual(b.location(at: now).verticalAccuracy, -1)
        XCTAssertEqual(c.location(at: now).verticalAccuracy, 3.25)
        XCTAssertEqual(c.location(at: now).course, 359.5)
        for bad in [#"{"latitude":90.1,"longitude":127}"#, #"{"latitude":37.5,"longitude":-180.1}"#,
                    #"{"latitude":37.5,"longitude":127,"courseDegrees":360}"#, #"{"latitude":37.5,"longitude":127,"speedMPS":-2}"#] {
            XCTAssertThrowsError(try SensorReplay(data: timeline(#"{"offsetMs":0,"location":"# + bad + "}")), bad)
        }
    }

    func testReadyMarkerNameParsing() {
        let id = UUID()
        XCTAssertEqual(SensorReplay.parseReadyMarker("GestureHubReplay-\(id.uuidString).json.ready")?.id, id)
        XCTAssertEqual(SensorReplay.parseReadyMarker("MacPilotReplay-\(id.uuidString).json.ready")?.prefix, "MacPilotReplay-")
        XCTAssertNil(SensorReplay.parseReadyMarker("GestureHubReplay-\(id.uuidString).json"))
        XCTAssertNil(SensorReplay.parseReadyMarker("GestureHubReplay-\(id.uuidString.lowercased()).json.ready"))
        XCTAssertNil(SensorReplay.parseReadyMarker("OtherReplay-\(id.uuidString).json.ready"))
        XCTAssertNil(SensorReplay.parseReadyMarker("GestureHubReplay-not-a-uuid.json.ready"))
    }

    func testReceiveNextClaimsReadyFixtureAndCleansUp() async throws {
        let dir = try tempDir()
        let fixture = Data(#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":9}}]}"#.utf8)
        let unreadyID = UUID(), readyID = UUID()
        let unready = dir.appendingPathComponent(SensorReplay.filename(id: unreadyID))
        try fixture.write(to: unready)
        let ready = dir.appendingPathComponent(SensorReplay.filename(id: readyID))
        try fixture.write(to: ready)
        try Data().write(to: ready.appendingPathExtension("ready"))

        let (claimed, replay) = try await SensorReplay.receiveNext(in: dir, pollInterval: .milliseconds(10))
        XCTAssertEqual(claimed, readyID)
        XCTAssertEqual(replay.events.count, 1)
        for suffix in ["", ".ready", ".claim"] { XCTAssertFalse(FileManager.default.fileExists(atPath: ready.path + suffix), suffix) }
        // The unready fixture stays until a marker appears.
        XCTAssertTrue(FileManager.default.fileExists(atPath: unready.path))
        XCTAssertNil(try SensorReplay.claimNext(in: dir))
        XCTAssertEqual(try SensorReplay.load(id: unreadyID, in: dir).events.count, 1)
        try SensorReplay.remove(id: unreadyID, in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: unready.path))
    }

    func testReceiveNextAcceptsMacPilotPrefix() async throws {
        let dir = try tempDir()
        let id = UUID()
        let file = dir.appendingPathComponent(SensorReplay.filename(id: id, prefix: "MacPilotReplay-"))
        try Data(#"{"version":1,"events":[{"offsetMs":0,"workout":{"phase":"ended"}}]}"#.utf8).write(to: file)
        try Data().write(to: file.appendingPathExtension("ready"))
        let (claimed, _) = try await SensorReplay.receiveNext(in: dir, pollInterval: .milliseconds(10))
        XCTAssertEqual(claimed, id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    func testInvalidReadyFixtureIsRejectedAndStillRemoved() async throws {
        let dir = try tempDir()
        let id = UUID()
        let file = dir.appendingPathComponent(SensorReplay.filename(id: id))
        try Data("not-json".utf8).write(to: file)
        try Data().write(to: file.appendingPathExtension("ready"))
        do {
            _ = try await SensorReplay.receiveNext(in: dir, pollInterval: .milliseconds(10))
            XCTFail("Expected invalid fixture failure")
        } catch is SensorReplay.InvalidFixture {}
        for suffix in ["", ".ready", ".claim"] { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + suffix), suffix) }
    }

    func testReadyMarkerWithoutFixtureIsCleanedUp() throws {
        let dir = try tempDir()
        let id = UUID()
        let marker = dir.appendingPathComponent(SensorReplay.filename(id: id) + ".ready")
        try Data().write(to: marker)
        XCTAssertThrowsError(try SensorReplay.claimNext(in: dir))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    func testWaitingListenerStopsOnCancellation() async throws {
        let dir = try tempDir()
        let waiter = Task { try await SensorReplay.receiveNext(in: dir, pollInterval: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(60))
        waiter.cancel()
        do {
            _ = try await waiter.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {}
    }

    func testMicrophoneBufferRejectsOddByteCountWithoutOverflow() throws {
        // 3 bytes ("AQID") is odd length for 16-bit PCM and must throw instead of overflowing AVAudioPCMBuffer.
        let mic = try JSONDecoder().decode(SensorReplay.Microphone.self,
                                           from: Data(#"{"sampleRate":16000,"pcmS16LE":"AQID"}"#.utf8))
        XCTAssertThrowsError(try mic.buffer())
    }
}
