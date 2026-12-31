import CryptoKit
import Darwin
import Foundation
import UIKit
import XCTest

// GestureHub physical-device XCTest runner.
// Built and signed by PhysicalRunner/prepare.py; started by GestureKit's PhysicalXCTestSession with
// GESTUREHUB_SESSION, GESTUREHUB_KEY, GESTUREHUB_PORT, GESTUREHUB_TRANSPORT and GESTUREHUB_TARGET.
//
// RunnerFrame MUST stay byte-compatible with EncryptedRunnerFrame in Sources/GestureKit/PhysicalXCTest.swift:
//   [UInt32 BE length][UInt64 BE sequence][AES-GCM nonce 12 | ciphertext | tag 16]
//   AAD = direction ("c2s" | "s2c") | session UUID (16 bytes) | sequence (8 bytes, BE)
//   c2s sequences start at 1, s2c at 0 ("ready"); request-N is answered by reply-N.
//
// describe replies are bounded in UTF-8 bytes, not characters: each identifier/label/value is cut to
// DescribeBuffer.maxFieldBytes on a Unicode scalar boundary, and the walk stops with `truncated = true` once the
// serialized rows reach DescribeBuffer.maxPayloadBytes, which stays below RunnerDirection.serverToClient.plaintextLimit.
// PhysicalXCTestPolicy.maxFieldBytes in Sources/GestureKit/PhysicalXCTest.swift mirrors maxFieldBytes.

private enum RunnerDirection: String {
    case clientToServer = "c2s", serverToClient = "s2c"
    var firstSequence: UInt64 { self == .clientToServer ? 1 : 0 }
    var plaintextLimit: Int { self == .clientToServer ? 16_384 : 1_048_576 }
}

private enum RunnerFailure: LocalizedError, Equatable {
    case message(String), timeout, closed, truncated, frame
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .timeout: return "The runner deadline expired."
        case .closed: return "The runner connection closed."
        case .truncated: return "Incomplete runner frame."
        case .frame: return "Invalid runner frame."
        }
    }
}

private func check(_ ok: Bool, _ message: String) throws { if !ok { throw RunnerFailure.message(message) } }
private var now: Double { ProcessInfo.processInfo.systemUptime }

private final class RunnerFrame {
    static let lengthBytes = 4, sequenceBytes = 8, overhead = 28
    private let key: SymmetricKey, session: UUID
    private(set) var nextSend = RunnerDirection.serverToClient.firstSequence
    private(set) var nextReceive = RunnerDirection.clientToServer.firstSequence

    init(key: SymmetricKey, session: UUID) { (self.key, self.session) = (key, session) }

    private func aad(_ d: RunnerDirection, _ seq: UInt64) -> Data {
        var data = Data(d.rawValue.utf8)
        withUnsafeBytes(of: session.uuid) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: seq.bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    static func bodyLength(_ header: Data, _ d: RunnerDirection) throws -> Int {
        guard header.count >= lengthBytes else { throw RunnerFailure.truncated }
        let n = Int(header.prefix(lengthBytes).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard (sequenceBytes + overhead...sequenceBytes + overhead + d.plaintextLimit).contains(n) else { throw RunnerFailure.frame }
        return n
    }

    func seal(_ plain: Data) throws -> Data {
        guard plain.count <= RunnerDirection.serverToClient.plaintextLimit,
              let body = try AES.GCM.seal(plain, using: key, authenticating: aad(.serverToClient, nextSend)).combined else {
            throw RunnerFailure.frame
        }
        var out = Data()
        withUnsafeBytes(of: UInt32(Self.sequenceBytes + body.count).bigEndian) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: nextSend.bigEndian) { out.append(contentsOf: $0) }
        out.append(body)
        nextSend += 1
        return out
    }

    /// Opens only the next expected request; replays and reordered frames are refused.
    func open(_ raw: Data) throws -> Data {
        let frame = Data(raw)
        let n = try Self.bodyLength(frame, .clientToServer)
        guard frame.count >= Self.lengthBytes + n else { throw RunnerFailure.truncated }
        guard frame.count == Self.lengthBytes + n else { throw RunnerFailure.frame }
        let seq = frame.dropFirst(Self.lengthBytes).prefix(Self.sequenceBytes).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard seq == nextReceive else { throw RunnerFailure.message("Unexpected request sequence \(seq); expected \(nextReceive).") }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: frame.dropFirst(Self.lengthBytes + Self.sequenceBytes)),
                                     using: key, authenticating: aad(.clientToServer, seq))
        nextReceive += 1
        return plain
    }
}

/// Collects `describe` rows under node, depth, per-field and total-size limits.
private struct DescribeBuffer {
    static let maxNodes = 200, maxDepth = 32
    /// UTF-8 bytes per identifier, label or value.
    static let maxFieldBytes = 512
    /// Serialized row bytes at most; leaves 64 KiB below the s2c frame limit for the reply envelope and JSON escaping drift.
    static let maxPayloadBytes = RunnerDirection.serverToClient.plaintextLimit - 65_536

    private(set) var rows: [[String: Any]] = []
    private(set) var payloadBytes = 0
    private(set) var truncated = false
    private var stopped = false

    /// True once no further row may be added anywhere in the walk.
    var isFull: Bool { stopped || rows.count >= Self.maxNodes }

    mutating func markTruncated() { truncated = true }

    /// Cuts `text` to at most `maxBytes` UTF-8 bytes without splitting a Unicode scalar.
    static func bounded(_ text: String, maxBytes: Int = maxFieldBytes) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var out = String.UnicodeScalarView(), used = 0
        for scalar in text.unicodeScalars {
            let width = UTF8.width(scalar)
            if used + width > maxBytes { break }
            out.append(scalar)
            used += width
        }
        return String(out)
    }

    /// Returns false when the row was refused; `truncated` is then set and, for size or count, the walk should stop.
    @discardableResult
    mutating func append(depth: Int, type: Int, identifier: String, label: String, value: String?, enabled: Bool) -> Bool {
        guard rows.count < Self.maxNodes, depth <= Self.maxDepth else { truncated = true; return false }
        var row: [String: Any] = ["depth": depth, "type": type, "identifier": Self.bounded(identifier),
                                  "label": Self.bounded(label), "enabled": enabled]
        if let value { row["value"] = Self.bounded(value) }
        // Measure the real JSON size (control characters escape to six bytes); a row that cannot be measured is refused.
        guard let size = (try? JSONSerialization.data(withJSONObject: row).count).map({ $0 + 1 }),
              payloadBytes + size <= Self.maxPayloadBytes else {
            truncated = true
            stopped = true
            return false
        }
        payloadBytes += size
        rows.append(row)
        return true
    }
}

/// The app as a JPEG that fits into one frame of the protocol. Its fractions are those that `tap` and `swipe` take.
private enum AppPicture {
    static let maxSide: CGFloat = 1280
    /// Base64 needs a third more than the picture.
    static let maxBytes = DescribeBuffer.maxPayloadBytes / 4 * 3

    @MainActor
    static func jpeg(of app: XCUIApplication) throws -> Data {
        // The screenshot of the app itself shows another part of the screen in landscape and in a small iPad window
        // (measured on iOS 27.3 simulators). That of its window is right. The frame of the app has the size of the window.
        let frame = app.frame.size
        func fits(_ size: CGSize) -> Bool { abs(size.width - frame.width) <= 1 && abs(size.height - frame.height) <= 1 }
        let windows = app.windows.allElementsBoundByIndex.map { ($0, $0.frame) }.filter { fits($0.1.size) }
        guard let (window, place) = windows.first, windows.allSatisfy({ $0.1 == place }) else {
            throw RunnerFailure.message("The app has no window, or several, that its frame describes.")
        }
        // Drawing the image, unlike its PNG data, turns it upright.
        let image = window.screenshot().image, size = image.size
        try check(!size.width.isZero && fits(size), "The picture does not have the size of the app frame.")
        let scale = min(image.scale, maxSide / max(size.width, size.height))
        let target = CGRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        #if os(watchOS)
        UIGraphicsBeginImageContextWithOptions(target.size, true, 1)
        defer { UIGraphicsEndImageContext() }
        image.draw(in: target)
        let drawn = UIGraphicsGetImageFromCurrentImageContext()
        #else
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        let drawn: UIImage? = UIGraphicsImageRenderer(size: target.size, format: format).image { _ in image.draw(in: target) }
        #endif
        for quality in [0.8, 0.5, 0.2] {
            if let data = drawn?.jpegData(compressionQuality: quality), data.count <= maxBytes { return data }
        }
        throw RunnerFailure.message("The picture of the app is too large.")
    }
}

private struct Request: Decodable {
    let action: String
    var target: String?
    var label: String?
    var seconds: Double?
    var text: String?
    var x, y, x2, y2: Double?

    func point(_ x: Double?, _ y: Double?) throws -> CGVector {
        guard let x, let y, (0...1).contains(x), (0...1).contains(y) else {
            throw RunnerFailure.message("Pass both normalized coordinates from 0 to 1.")
        }
        return CGVector(dx: x, dy: y)
    }
}

#if !os(watchOS)
private struct LoopbackSocket {
    let fd: Int32

    func wait(_ events: Int16, until deadline: Double) throws {
        var pfd = pollfd(fd: fd, events: events, revents: 0)
        while now < deadline {
            let rc = poll(&pfd, 1, Int32(min(250, ceil(max(0, deadline - now) * 1000))))
            if rc > 0 { guard pfd.revents & events != 0 else { throw RunnerFailure.closed }; return }
            if rc < 0 && errno != EINTR { throw RunnerFailure.closed }
        }
        throw RunnerFailure.timeout
    }

    func read(_ count: Int, until deadline: Double) throws -> Data {
        var data = Data(count: count), off = 0
        while off < count {
            try wait(Int16(POLLIN), until: deadline)
            let n = data.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + off, count - off, MSG_DONTWAIT) }
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw RunnerFailure.closed }
            off += n
        }
        return data
    }

    func write(_ data: Data, until deadline: Double) throws {
        var off = 0
        while off < data.count {
            try wait(Int16(POLLOUT), until: deadline)
            let n = data.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + off, data.count - off, MSG_DONTWAIT) }
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw RunnerFailure.closed }
            off += n
        }
    }
}
#endif

final class GestureHubRunnerTests: XCTestCase {
    private static let idleTimeout: TimeInterval = 86_400
    private let issueLock = NSLock()
    private var issueCount = 0

    override func record(_ issue: XCTIssue) {
        issueLock.withLock { issueCount += 1 }
        super.record(issue)
    }

    func testServe() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let session = UUID(uuidString: env["GESTUREHUB_SESSION"] ?? ""),
              let secret = Data(base64Encoded: env["GESTUREHUB_KEY"] ?? ""), secret.count == 32 else {
            throw RunnerFailure.message("Start this runner from GestureHub.")
        }
        let codec = RunnerFrame(key: SymmetricKey(data: secret), session: session)
        let target = env["GESTUREHUB_TARGET"]
        #if os(watchOS)
        let files = true
        #else
        // A network-connected iPhone or iPad has no USB loopback and uses the watch's file exchange.
        let files = env["GESTUREHUB_TRANSPORT"] == "files"
        #endif
        if files {
            try await serveFiles(codec: codec, session: session, target: target)
            return
        }
        #if !os(watchOS)
        try await serveLoopback(codec: codec, port: env["GESTUREHUB_PORT"], target: target)
        #endif
    }

    // MARK: Transports

    private func serveFiles(codec: RunnerFrame, session: UUID, target: String?) async throws {
        let fm = FileManager.default
        let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("gesturehub-\(session.uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        func path(_ name: String) -> URL { dir.appendingPathComponent(name) }
        try await serve(codec: codec, target: target, receive: { deadline in
            let seq = codec.nextReceive
            let request = path("request-\(seq)")
            while now < deadline {
                if fm.fileExists(atPath: request.path) {
                    let handle = try FileHandle(forReadingFrom: request)
                    let bytes: Data = try {
                        defer { try? handle.close() }
                        return try handle.read(upToCount: RunnerFrame.lengthBytes + RunnerFrame.sequenceBytes
                                               + RunnerFrame.overhead + RunnerDirection.clientToServer.plaintextLimit + 1) ?? Data()
                    }()
                    do {
                        let data = try codec.open(bytes)
                        // The Mac's file service still inspects the current request; remove only the previous one.
                        if seq > RunnerDirection.clientToServer.firstSequence { try? fm.removeItem(at: path("request-\(seq - 1)")) }
                        return data
                    } catch RunnerFailure.truncated {
                        // Still being written; read it again.
                    }
                }
                try await Task.sleep(nanoseconds: 150_000_000)
            }
            throw RunnerFailure.timeout
        }, reply: { frame, seq in
            try frame.write(to: path("reply-\(seq)"), options: .atomic)
            if seq > 0 { try? fm.removeItem(at: path("reply-\(seq - 1)")) }
        })
    }

    #if !os(watchOS)
    private func serveLoopback(codec: RunnerFrame, port rawPort: String?, target: String?) async throws {
        guard let port = UInt16(rawPort ?? ""), port >= 49152 else { throw RunnerFailure.message("Invalid USB port.") }
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        try check(listener >= 0, "Cannot create the runner socket.")
        defer { close(listener) }
        var addr = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET),
                               sin_port: port.bigEndian, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")),
                               sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try check(bound == 0 && listen(listener, 1) == 0, "Cannot listen on the runner loopback port.")
        try LoopbackSocket(fd: listener).wait(Int16(POLLIN), until: now + Self.idleTimeout)
        let fd = accept(listener, nil, nil)
        try check(fd >= 0, "Cannot accept the USB connection.")
        defer { close(fd) }
        var one: Int32 = 1
        try check(setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one))) == 0,
                  "Cannot configure the USB connection.")
        let socket = LoopbackSocket(fd: fd)
        try await serve(codec: codec, target: target, receive: { deadline in
            let header = try socket.read(RunnerFrame.lengthBytes, until: deadline)
            let body = try socket.read(try RunnerFrame.bodyLength(header, .clientToServer), until: deadline)
            return try codec.open(header + body)
        }, reply: { frame, _ in
            try socket.write(frame, until: now + 5)
        })
    }
    #endif

    // MARK: Protocol

    private func serve(codec: RunnerFrame, target: String?, receive: (Double) async throws -> Data,
                       reply: (Data, UInt64) throws -> Void) async throws {
        func send(_ payload: [String: Any]) throws {
            let seq = codec.nextSend
            try reply(codec.seal(JSONSerialization.data(withJSONObject: payload)), seq)
        }
        var activeTarget = target
        try send(["state": "ready"])
        while true {
            let data: Data
            do {
                data = try await receive(now + Self.idleTimeout)
            } catch RunnerFailure.timeout {
                print("GestureHub runner idle timeout")
                return
            } catch RunnerFailure.closed {
                print("GestureHub runner connection closed")
                return
            }
            let request = try JSONDecoder().decode(Request.self, from: data)
            if request.action == "stop" { return }
            var result: [String: Any]
            do {
                let before = issueLock.withLock { issueCount }
                let next = request.action == "retarget" ? request.target : activeTarget
                let value = try await execute(request, bundleID: next)
                try check(issueLock.withLock { issueCount == before }, "XCTest reported an interaction failure. Observe the app before retrying.")
                activeTarget = next
                result = value
            } catch {
                result = ["error": error.localizedDescription]
            }
            try send(result)
        }
    }

    @MainActor
    private func execute(_ request: Request, bundleID: String?) async throws -> [String: Any] {
        if request.action == "ping" { return ["state": "pong"] }
        guard let bundleID, !bundleID.isEmpty else { throw RunnerFailure.message("This session has no target application.") }
        let app = XCUIApplication(bundleIdentifier: bundleID)
        func requireForeground() throws { try check(app.state == .runningForeground, "The selected app must already be in the foreground.") }
        if request.action == "activate" || request.action == "retarget" {
            app.activate()
            try requireForeground()
            return ["state": "foreground"]
        }
        try requireForeground()
        if request.action == "describe" {
            var buffer = DescribeBuffer()
            func visit(_ item: XCUIElementSnapshot, depth: Int) {
                let value = (item.value as? String).flatMap { item.elementType == .staticText || !$0.isEmpty ? $0 : nil }
                guard buffer.append(depth: depth, type: Int(item.elementType.rawValue), identifier: item.identifier,
                                    label: item.label, value: value, enabled: item.isEnabled) else { return }
                for child in item.children {
                    if buffer.isFull { buffer.markTruncated(); break }
                    visit(child, depth: depth + 1)
                }
            }
            visit(try app.snapshot(), depth: 0)
            try requireForeground()
            return ["elements": buffer.rows, "truncated": buffer.truncated]
        }
        if request.action == "picture" {
            let picture = try AppPicture.jpeg(of: app)
            try requireForeground()
            return ["picture": picture.base64EncodedString()]
        }
        if request.action == "swipe" || request.x != nil || request.y != nil || request.x2 != nil || request.y2 != nil {
            try check(request.target == nil && request.label == nil, "Coordinates cannot accompany an element selector.")
            let offset = try request.point(request.x, request.y)
            let frame = app.frame
            try check(!frame.isEmpty && frame.width.isFinite && frame.height.isFinite, "The target app has no usable frame.")
            let start = app.coordinate(withNormalizedOffset: offset)
            switch request.action {
            case "tap":
                try check(request.x2 == nil && request.y2 == nil, "Tap needs one point.")
                try requireForeground()
                start.tap()
            case "swipe":
                let destination = try request.point(request.x2, request.y2)
                let seconds = request.seconds ?? 0.05
                try check(offset != destination && (0...10).contains(seconds), "Use distinct points and a press of 0 to 10 seconds.")
                let end = app.coordinate(withNormalizedOffset: destination)
                try requireForeground()
                start.press(forDuration: seconds, thenDragTo: end)
            default: throw RunnerFailure.message("Only tap and swipe take coordinates.")
            }
            return ["frame": ["width": frame.width, "height": frame.height]]
        }
        guard ["wait", "tap", "type"].contains(request.action),
              (request.target == nil) != (request.label == nil), let value = request.target ?? request.label,
              !value.isEmpty, value.utf8.count <= 256 else {
            throw RunnerFailure.message("Pass one exact accessibility identifier or label.")
        }
        let matches = app.descendants(matching: .any)
            .matching(NSPredicate(format: "%K == %@", request.target == nil ? "label" : "identifier", value))
        if request.action == "wait" {
            let seconds = request.seconds ?? 3
            try check(seconds.isFinite && (0...10).contains(seconds), "Wait must be 0 to 10 seconds.")
            let deadline = now + seconds
            while true {
                try requireForeground()
                if matches.count > 0 { return ["found": true] }
                if now >= deadline { return ["found": false] }
                try await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        try check(matches.count == 1, "Input requires exactly one matching element.")
        let element = matches.element
        try check(element.isHittable && element.isEnabled, "The element cannot receive a tap.")
        try requireForeground()
        if request.action == "type" {
            guard [.textField, .textView, .searchField].contains(element.elementType),
                  let text = request.text, !text.isEmpty, text.count <= 200, text.utf8.count <= 2048 else {
                throw RunnerFailure.message("Typing requires a plain text field (never a secure field) and 1 to 200 characters (up to 2048 bytes).")
            }
            element.tap()
            try requireForeground()
            element.typeText(text)
            return ["state": "text dispatched"]
        }
        element.tap()
        return ["state": "tap dispatched"]
    }
}
