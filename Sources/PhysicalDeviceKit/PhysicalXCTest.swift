import CryptoKit
import Darwin
import Foundation
import GestureCore

// 실기기 XCTest 러너(PhysicalRunner/)와 주고받는 암호화 채널과 세션.
// 프레임 형식은 PhysicalRunner/Runner/Runner.swift의 RunnerFrame과 바이트 단위로 같아야 한다.

// MARK: - Encrypted frame

public enum RunnerFrameDirection: String, CaseIterable, Sendable {
    /// Mac → 러너 요청.
    case clientToServer = "c2s"
    /// 러너 → Mac 응답.
    case serverToClient = "s2c"

    /// 요청은 1부터, 응답은 0(준비 완료)부터 센다. request-N의 응답은 reply-N이다.
    public var firstSequence: UInt64 { self == .clientToServer ? 1 : 0 }
    public var plaintextLimit: Int { self == .clientToServer ? 16_384 : 1_048_576 }
    public var opposite: RunnerFrameDirection { self == .clientToServer ? .serverToClient : .clientToServer }
}

public enum RunnerFrameError: LocalizedError, Equatable, Sendable {
    case invalidKey, tooLarge, truncated, malformed
    case sequenceMismatch(expected: UInt64, received: UInt64)
    case authenticationFailed

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "The runner key must be 256 bits."
        case .tooLarge: return "The runner frame is too large."
        case .truncated: return "The runner frame is incomplete."
        case .malformed: return "The runner frame is malformed."
        case .sequenceMismatch(let e, let r): return "Runner frame sequence \(r) refused; expected \(e) (replay or reordering)."
        case .authenticationFailed: return "The runner frame failed authentication (wrong key, direction, session or sequence)."
        }
    }
}

/// AES-256-GCM 프레임.
///
/// `[UInt32 BE 길이][UInt64 BE 순번][nonce 12 | 암호문 | tag 16]`. 길이는 순번부터 끝까지의 바이트 수다.
/// AAD는 `방향("c2s"/"s2c") | 세션 UUID 16바이트 | 순번 8바이트`이므로, 방향·세션·순번을 바꾼 프레임은 열리지 않는다.
/// 받는 쪽은 순번이 정확히 다음 값일 때만 열고, 연 뒤에 하나 올린다(재전송 거부).
public struct EncryptedRunnerFrame: Sendable {
    public static let keyByteCount = 32
    public static let lengthByteCount = 4
    public static let sequenceByteCount = 8
    public static let sealOverhead = 28

    public let session: UUID
    public let sendDirection: RunnerFrameDirection
    public var receiveDirection: RunnerFrameDirection { sendDirection.opposite }
    public private(set) var nextSendSequence: UInt64
    public private(set) var nextReceiveSequence: UInt64
    private let key: SymmetricKey

    public init(key: SymmetricKey, session: UUID, sending: RunnerFrameDirection) throws {
        guard key.bitCount == 256 else { throw RunnerFrameError.invalidKey }
        self.key = key
        self.session = session
        self.sendDirection = sending
        self.nextSendSequence = sending.firstSequence
        self.nextReceiveSequence = sending.opposite.firstSequence
    }

    public static func makeKey() -> SymmetricKey { SymmetricKey(size: .bits256) }

    public mutating func seal(_ plaintext: Data) throws -> Data {
        let frame = try Self.seal(plaintext, direction: sendDirection, sequence: nextSendSequence, session: session, key: key)
        nextSendSequence += 1
        return frame
    }

    public mutating func open(_ frame: Data) throws -> Data {
        let plain = try Self.open(frame, direction: receiveDirection, expectedSequence: nextReceiveSequence, session: session, key: key)
        nextReceiveSequence += 1
        return plain
    }

    public static func additionalData(direction: RunnerFrameDirection, session: UUID, sequence: UInt64) -> Data {
        var data = Data(direction.rawValue.utf8)
        withUnsafeBytes(of: session.uuid) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: sequence.bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    public static func seal(_ plaintext: Data, direction: RunnerFrameDirection, sequence: UInt64,
                            session: UUID, key: SymmetricKey) throws -> Data {
        guard key.bitCount == 256 else { throw RunnerFrameError.invalidKey }
        guard plaintext.count <= direction.plaintextLimit else { throw RunnerFrameError.tooLarge }
        let aad = additionalData(direction: direction, session: session, sequence: sequence)
        guard let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad).combined else { throw RunnerFrameError.malformed }
        var out = Data()
        withUnsafeBytes(of: UInt32(sequenceByteCount + sealed.count).bigEndian) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: sequence.bigEndian) { out.append(contentsOf: $0) }
        out.append(sealed)
        return out
    }

    /// 네 바이트 머리에서 뒤따르는 바이트 수를 읽는다.
    public static func bodyLength(header: Data, direction: RunnerFrameDirection) throws -> Int {
        guard header.count >= lengthByteCount else { throw RunnerFrameError.truncated }
        let length = Int(header.prefix(lengthByteCount).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard (sequenceByteCount + sealOverhead...sequenceByteCount + sealOverhead + direction.plaintextLimit).contains(length) else {
            throw RunnerFrameError.malformed
        }
        return length
    }

    public static func sequence(of frame: Data) throws -> UInt64 {
        guard frame.count >= lengthByteCount + sequenceByteCount else { throw RunnerFrameError.truncated }
        return frame.dropFirst(lengthByteCount).prefix(sequenceByteCount).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    public static func open(_ frame: Data, direction: RunnerFrameDirection, expectedSequence: UInt64,
                            session: UUID, key: SymmetricKey) throws -> Data {
        let frame = Data(frame)  // 0부터 시작하는 인덱스로 맞춘다.
        let length = try bodyLength(header: frame, direction: direction)
        guard frame.count >= lengthByteCount + length else { throw RunnerFrameError.truncated }
        guard frame.count == lengthByteCount + length else { throw RunnerFrameError.malformed }
        let sequence = try sequence(of: frame)
        guard sequence == expectedSequence else { throw RunnerFrameError.sequenceMismatch(expected: expectedSequence, received: sequence) }
        let aad = additionalData(direction: direction, session: session, sequence: sequence)
        do {
            let box = try AES.GCM.SealedBox(combined: frame.dropFirst(lengthByteCount + sequenceByteCount))
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw RunnerFrameError.authenticationFailed
        }
    }
}

// MARK: - Transport

public enum PhysicalXCTestTransportKind: String, Codable, Sendable {
    /// USB: usbmuxd로 러너의 루프백 TCP 포트에 붙는다.
    case usbLoopback
    /// 네트워크 iPhone·iPad와 Apple Watch: 러너 앱 컨테이너의 Library/Caches/gesturehub-<session>/ 파일을 주고받는다.
    case containerFiles

    package var keepAliveInterval: TimeInterval { self == .usbLoopback ? 20 : 120 }

    public static func select(for device: PhysicalDeviceInfo) -> PhysicalXCTestTransportKind {
        device.isAppleWatch || !device.isWired ? .containerFiles : .usbLoopback
    }
}

/// 시각은 모두 `ProcessInfo.systemUptime` 초.
public protocol PhysicalXCTestTransport: AnyObject {
    var kind: PhysicalXCTestTransportKind { get }
    /// 러너가 받을 준비가 됐으면 true. 아직이면 false.
    func connectIfReady() throws -> Bool
    func send(_ frame: Data, sequence: UInt64, deadline: Double) throws
    /// 순번 `sequence`의 응답 프레임. 시한까지 오지 않으면 nil.
    func receive(sequence: UInt64, deadline: Double) throws -> Data?
    func close()
}

enum PhysicalClock { static var now: Double { ProcessInfo.processInfo.systemUptime } }

public enum PhysicalXCTestError: LocalizedError, Equatable, Sendable {
    case refused(String), transport(String), runner(String), unconfirmed(String), ended(String)
    /// This connection has not called `xctest_start` for its device and app.
    case noSession(String)
    /// Only an existing runner was wanted, and there is none.
    case noRunner(String)

    /// The name of the error in the contract for programs (docs/INTEGRATION.md). Never rename one.
    package var code: String {
        switch self {
        case .refused: "refused"
        case .transport: "runner_lost"
        case .runner: "runner_error"
        case .unconfirmed: "unconfirmed"
        case .ended: "runner_ended"
        case .noSession: "no_session"
        case .noRunner: "no_runner"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .refused(let m), .transport(let m), .runner(let m), .ended(let m), .noSession(let m), .noRunner(let m): return m
        case .unconfirmed(let m): return "Unconfirmed XCTest delivery. Do not repeat input. Start a new session. \(m)"
        }
    }
}

/// 파일 디스크립터 하나를 poll로 시한을 지키며 읽고 쓴다.
final class PhysicalSocket {
    private(set) var fd: Int32
    init(fd: Int32) {
        self.fd = fd
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one)))
    }
    deinit { close() }
    func close() { if fd >= 0 { Darwin.close(fd); fd = -1 } }

    static func unix(_ path: String) throws -> PhysicalSocket {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PhysicalXCTestError.transport("Cannot create a socket for \(path).") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { Darwin.close(fd); throw PhysicalXCTestError.transport("Socket path too long.") }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in for (i, b) in bytes.enumerated() { buf[i] = b } }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { Darwin.close(fd); throw PhysicalXCTestError.transport("Cannot connect to \(path) (errno \(errno)).") }
        return PhysicalSocket(fd: fd)
    }

    private func wait(_ events: Int16, deadline: Double) throws -> Bool {
        var pfd = pollfd(fd: fd, events: events, revents: 0)
        while PhysicalClock.now < deadline {
            let rc = poll(&pfd, 1, Int32(min(250, ceil(max(0, deadline - PhysicalClock.now) * 1000))))
            if rc > 0 {
                guard pfd.revents & events != 0 else { throw PhysicalXCTestError.transport("The runner connection closed.") }
                return true
            }
            if rc < 0 && errno != EINTR { throw PhysicalXCTestError.transport("The runner connection failed (errno \(errno)).") }
        }
        return false
    }

    /// 시한 안에 한 바이트도 오지 않으면 nil. 일부만 오면 오류.
    func read(_ count: Int, deadline: Double) throws -> Data? {
        var data = Data(count: count), off = 0
        while off < count {
            guard try wait(Int16(POLLIN), deadline: deadline) else {
                if off == 0 { return nil }
                throw PhysicalXCTestError.transport("The runner connection stalled mid-frame.")
            }
            let n = data.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + off, count - off, MSG_DONTWAIT) }
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw PhysicalXCTestError.transport("The runner connection closed.") }
            off += n
        }
        return data
    }

    func write(_ data: Data, deadline: Double) throws {
        var off = 0
        while off < data.count {
            guard try wait(Int16(POLLOUT), deadline: deadline) else { throw PhysicalXCTestError.transport("The runner connection timed out.") }
            let n = data.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + off, data.count - off, MSG_DONTWAIT) }
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw PhysicalXCTestError.transport("The runner connection closed.") }
            off += n
        }
    }
}

/// `/var/run/usbmuxd` plist 프로토콜 중 ListDevices·Connect만 쓴다.
enum PhysicalUsbmux {
    static let socketPath = "/var/run/usbmuxd"
    struct Device: Hashable { let id: Int, serial: String, isUSB: Bool }

    private static func request(_ message: [String: Any]) throws -> (PhysicalSocket, [String: Any]) {
        let s = try PhysicalSocket.unix(socketPath)
        let body = try PropertyListSerialization.data(
            fromPropertyList: message.merging(["ClientVersionString": "gesturehub", "ProgName": "gesturehub"]) { $1 },
            format: .xml, options: 0)
        var header = Data()
        for v in [UInt32(16 + body.count), 1, 8, 1] { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        let deadline = PhysicalClock.now + 5
        try s.write(header + body, deadline: deadline)
        guard let head = try s.read(16, deadline: deadline) else { throw PhysicalXCTestError.transport("usbmuxd did not answer.") }
        let length = Int(head.prefix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard (16...16_777_216).contains(length), let reply = try s.read(length - 16, deadline: deadline),
              let dict = try PropertyListSerialization.propertyList(from: reply, format: nil) as? [String: Any] else {
            throw PhysicalXCTestError.transport("Invalid usbmuxd reply.")
        }
        return (s, dict)
    }

    static func devices() throws -> [Device] {
        var bySerial: [String: Device] = [:]
        for d in (try request(["MessageType": "ListDevices"]).1["DeviceList"] as? [[String: Any]]) ?? [] {
            guard let p = d["Properties"] as? [String: Any], let id = p["DeviceID"] as? Int, let serial = p["SerialNumber"] as? String else { continue }
            let dev = Device(id: id, serial: serial, isUSB: p["ConnectionType"] as? String == "USB")
            if bySerial[serial] == nil || dev.isUSB { bySerial[serial] = dev }
        }
        return Array(bySerial.values)
    }

    /// 러너가 아직 듣지 않으면 nil(usbmuxd 결과 3).
    static func connectIfListening(_ device: Device, port: UInt16) throws -> PhysicalSocket? {
        let (s, r) = try request(["MessageType": "Connect", "DeviceID": device.id, "PortNumber": Int(port.byteSwapped)])
        let code = r["Number"] as? Int
        if code == 3 { return nil }
        guard code == 0 else { throw PhysicalXCTestError.transport("The device refused port \(port) (usbmuxd code \(code.map(String.init) ?? "?")).") }
        return s
    }
}

public final class USBMuxLoopbackTransport: PhysicalXCTestTransport {
    public let kind = PhysicalXCTestTransportKind.usbLoopback
    public let hardwareUDID: String
    public let port: UInt16
    private var socket: PhysicalSocket?
    private var monitor: DispatchSourceRead?

    public init(hardwareUDID: String, port: UInt16) {
        self.hardwareUDID = hardwareUDID
        self.port = port
    }

    public func connectIfReady() throws -> Bool {
        if socket != nil { return true }
        guard let device = try PhysicalUsbmux.devices().first(where: {
            $0.isUSB && $0.serial.caseInsensitiveCompare(hardwareUDID) == .orderedSame
        }) else { throw PhysicalXCTestError.transport("The selected USB device disconnected. Call physical allow again after a change between cable and network, then xctest_start.") }
        socket = try PhysicalUsbmux.connectIfListening(device, port: port)
        return socket != nil
    }

    public func send(_ frame: Data, sequence: UInt64, deadline: Double) throws {
        guard let socket else { throw PhysicalXCTestError.transport("The USB runner connection is not open.") }
        try socket.write(frame, deadline: deadline)
    }

    public func receive(sequence: UInt64, deadline: Double) throws -> Data? {
        guard let socket else { throw PhysicalXCTestError.transport("The USB runner connection is not open.") }
        guard let header = try socket.read(EncryptedRunnerFrame.lengthByteCount, deadline: deadline) else { return nil }
        let length = try EncryptedRunnerFrame.bodyLength(header: header, direction: .serverToClient)
        guard let body = try socket.read(length, deadline: deadline) else { throw PhysicalXCTestError.transport("The runner frame stalled.") }
        return header + body
    }

    /// Observe EOF while idle without polling or consuming a reply. The session
    /// checks the socket under the same lock that serializes frame exchanges.
    fileprivate func monitorIdle(_ check: @escaping () -> Void) {
        guard let socket, monitor == nil else { return }
        let fd = fcntl(socket.fd, F_DUPFD_CLOEXEC, 0)
        guard fd >= 0 else { return } // The bounded ping remains a fallback.
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .utility))
        source.setEventHandler(handler: check)
        source.setCancelHandler { Darwin.close(fd) }
        monitor = source
        source.activate()
    }

    fileprivate var idleLinkFailed: Bool {
        guard let socket else { return true }
        var byte: UInt8 = 0
        let count = recv(socket.fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        // No unsolicited frames are valid between commands.
        return count >= 0 || (errno != EINTR && errno != EAGAIN)
    }

    public func close() {
        monitor?.cancel()
        monitor = nil
        socket?.close()
        socket = nil
    }

    init(connected: PhysicalSocket) {
        hardwareUDID = ""
        port = 0
        socket = connected
    }
}

/// devicectl `appDataContainer` 파일 교환. 러너가 request-N을 읽고 reply-N을 쓴다.
public final class ContainerFileTransport: PhysicalXCTestTransport {
    public let kind = PhysicalXCTestTransportKind.containerFiles
    public let deviceID: UUID
    public let bundleID: String
    public let remoteDirectory: String
    private let work: URL
    private let devicectl: PhysicalDeviceManager.DeviceCtl
    private let pollInterval: Double

    public init(deviceID: UUID, bundleID: String, session: UUID, workDirectory: URL,
                devicectl: @escaping PhysicalDeviceManager.DeviceCtl = PhysicalDeviceManager.runDevicectl, pollInterval: Double = 0.3) {
        self.deviceID = deviceID
        self.bundleID = bundleID
        self.remoteDirectory = Self.remoteDirectory(session: session)
        self.work = workDirectory
        self.devicectl = devicectl
        self.pollInterval = pollInterval
    }

    public static func remoteDirectory(session: UUID) -> String { "Library/Caches/gesturehub-\(session.uuidString)" }

    private func domain() -> [String] {
        ["--device", deviceID.uuidString, "--domain-type", "appDataContainer", "--domain-identifier", bundleID]
    }
    private func seconds(until deadline: Double) -> Int { max(1, Int((deadline - PhysicalClock.now).rounded(.up))) }

    public func connectIfReady() throws -> Bool { true }

    public func send(_ frame: Data, sequence: UInt64, deadline: Double) throws {
        let local = work.appendingPathComponent("request-\(sequence)")
        defer { try? FileManager.default.removeItem(at: local) }
        try frame.write(to: local, options: .atomic)
        _ = try devicectl(["device", "copy", "to"] + domain()
            + ["--source", local.path, "--destination", "\(remoteDirectory)/request-\(sequence)"], seconds(until: deadline))
    }

    public func receive(sequence: UInt64, deadline: Double) throws -> Data? {
        let local = work.appendingPathComponent("reply-\(sequence)-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: local) }
        var unreachable: PhysicalDeviceError?
        repeat {
            // 러너가 아직 쓰지 않았으면 devicectl이 실패한다. 시한까지 다시 묻는다.
            // devicectl이 돌지 못했으면(인자 오류) 바로 알리고, 기기에 닿지 못했으면 시한까지 다시 물은 뒤 그 오류를 알린다.
            do {
                _ = try devicectl(["device", "copy", "from"] + domain()
                    + ["--source", "\(remoteDirectory)/reply-\(sequence)", "--destination", local.path], seconds(until: deadline))
                if let data = try? Data(contentsOf: local), !data.isEmpty { return data }
                unreachable = nil
            } catch let error as PhysicalDeviceError {
                switch error {
                case .invocationFailed: throw error
                case .unreachable: unreachable = error
                default: unreachable = nil
                }
            } catch { unreachable = nil }
            Thread.sleep(forTimeInterval: pollInterval)
        } while PhysicalClock.now < deadline
        if let unreachable { throw unreachable }
        return nil
    }

    public func close() {}
}

// MARK: - Runner protocol

public enum PhysicalXCTestSelector: Hashable, Sendable {
    /// 정확한 accessibilityIdentifier.
    case identifier(String)
    /// 정확한 accessibilityLabel.
    case label(String)
}

public struct PhysicalXCTestElement: Codable, Hashable, Sendable {
    public var depth: Int
    /// XCUIElement.ElementType rawValue.
    public var type: Int
    public var identifier: String
    public var label: String
    public var value: String?
    public var enabled: Bool

    public init(depth: Int, type: Int, identifier: String, label: String, value: String? = nil, enabled: Bool = true) {
        self.depth = depth
        self.type = type
        self.identifier = identifier
        self.label = label
        self.value = value
        self.enabled = enabled
    }
}

public struct PhysicalXCTestSnapshot: Hashable, Sendable {
    public var elements: [PhysicalXCTestElement]
    public var truncated: Bool
}

struct RunnerRequest: Codable, Equatable {
    var action: String
    var target: String?
    var label: String?
    var seconds: Double?
    var text: String?
    var x, y, x2, y2: Double?
    var hold: Double?
}

struct RunnerReply: Codable, Equatable {
    var state: String?
    var error: String?
    var found: Bool?
    var elements: [PhysicalXCTestElement]?
    var truncated: Bool?
    var frame: PhysicalAppFrame?
    /// How long a swipe stayed on its end. A runner of an earlier version does not say it.
    var hold: Double?
    var picture: Data?
}

public struct PhysicalAppFrame: Codable, Equatable, Sendable {
    public let width, height: Double
}

// MARK: - Policy

public enum PhysicalXCTestPolicy {
    public static let maxDescribeNodes = 200
    public static let maxDescribeDepth = 32
    public static let maxSelectorBytes = 256
    /// Runner `describe` rows cut identifier, label and value to this many UTF-8 bytes (DescribeBuffer.maxFieldBytes in Runner.swift).
    public static let maxFieldBytes = 512
    public static let maxTypeCharacters = 200
    public static let maxTypeBytes = 2048
    public static let maxWaitSeconds = 10.0
    public static let defaultPressSeconds = 0.05
    public static let pressSeconds = 0.0...10.0

    static func checkPoint(_ x: Double, _ y: Double) throws {
        guard (0...1).contains(x), (0...1).contains(y) else {
            throw PhysicalXCTestError.refused("Use normalized x and y from 0 to 1 in the foreground app frame.")
        }
    }

    public static func checkSwipe(x: Double, y: Double, x2: Double, y2: Double, seconds: Double, hold: Double = 0) throws {
        try checkPoint(x, y)
        try checkPoint(x2, y2)
        guard x != x2 || y != y2 else { throw PhysicalXCTestError.refused("Swipe endpoints must differ.") }
        guard pressSeconds.contains(seconds) else { throw PhysicalXCTestError.refused("Press for 0 to 10 seconds before dragging.") }
        guard hold >= 0, pressSeconds.contains(seconds + hold) else {
            throw PhysicalXCTestError.refused("Press and hold together last 0 to 10 seconds.")
        }
    }

    /// 승인·인증·설치·결제·설정 화면을 띄우는 시스템 앱. XCTest로 대상 지정하지 않는다.
    public static let protectedBundleIDs: Set<String> = [
        "com.apple.springboard", "com.apple.carousel", "com.apple.purplebuddy",
        "com.apple.preferences", "com.apple.nanosettings", "com.apple.bridge",
        "com.apple.coreauthui", "com.apple.authkituiservice", "com.apple.accountauthenticationdialog",
        "com.apple.authenticationservicesui", "com.apple.sharingviewservice", "com.apple.credentialsharinguiviewservice",
        "com.apple.ios.storekituiservice", "com.apple.appstore", "com.apple.testflight",
        "com.apple.passbookuiservice", "com.apple.passbook",
    ]

    public static func isValidBundleID(_ id: String) -> Bool {
        id.utf8.count <= 255 && id.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
    }

    public static func checkTarget(_ bundleID: String?, additionalProtected: Set<String> = []) throws {
        guard let bundleID else { return }
        guard isValidBundleID(bundleID) else { throw PhysicalXCTestError.refused("bundle_id must be a bundle identifier.") }
        let lowered = bundleID.lowercased()
        if protectedBundleIDs.contains(lowered) || additionalProtected.contains(where: { $0.lowercased() == lowered }) {
            throw PhysicalXCTestError.refused("“\(bundleID)” shows system approval, settings or installer prompts and cannot be automated by device XCTest.")
        }
    }

    static func checkSelector(_ s: PhysicalXCTestSelector) throws {
        let v: String
        switch s { case .identifier(let x), .label(let x): v = x }
        guard !v.isEmpty, v.utf8.count <= maxSelectorBytes else {
            throw PhysicalXCTestError.refused("Pass one exact identifier or label, up to \(maxSelectorBytes) UTF-8 bytes.")
        }
    }

    /// `text`를 유니코드 스칼라 경계에서 UTF-8 `maxBytes` 이하로 자른다.
    public static func boundedUTF8(_ text: String, maxBytes: Int = maxFieldBytes) -> String {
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

    /// 러너가 보낸 목록도 노드 200개·깊이 32로 다시 자르고, 필드는 UTF-8 512바이트로 다시 자른다.
    public static func capped(_ elements: [PhysicalXCTestElement], truncated: Bool) -> PhysicalXCTestSnapshot {
        let kept = elements.filter { (0...maxDescribeDepth).contains($0.depth) }
        let bounded = kept.prefix(maxDescribeNodes).map { element -> PhysicalXCTestElement in
            var e = element
            e.identifier = boundedUTF8(e.identifier)
            e.label = boundedUTF8(e.label)
            e.value = e.value.map { boundedUTF8($0) }
            return e
        }
        return PhysicalXCTestSnapshot(elements: bounded,
                                      truncated: truncated || kept.count != elements.count || kept.count > maxDescribeNodes)
    }
}

// MARK: - Runner registration

/// prepare.py가 남긴 등록 정보. `~/Library/Application Support/GestureHub/physical-runner-<platform>.json`.
public struct PhysicalRunnerRegistration: Codable, Hashable, Sendable {
    public static let runnerTarget = "GestureHubRunner"
    package static let executionAllowance = 86_400
    static let timeoutArguments = [
        "-test-timeouts-enabled", "YES",
        "-default-test-execution-time-allowance", String(executionAllowance),
        "-maximum-test-execution-time-allowance", String(executionAllowance)
    ]
    public var configuration: String
    public var platform: String
    public var runner: String?

    public init(configuration: String, platform: String, runner: String? = nil) {
        self.configuration = configuration
        self.platform = platform
        self.runner = runner
    }

    public static func defaultURL(watch: Bool) -> URL {
        let filename = "physical-runner-\(watch ? "watchos" : "ios").json"
        return EngineEnvironment.shared.stateDirectory.appendingPathComponent(filename)
    }

    private static func legacyFallbackURL(watch: Bool) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GestureHub/physical-runner-\(watch ? "watchos" : "ios").json")
    }

    static func preparationPath(bundle: URL = Bundle.main.bundleURL, executable: URL? = Bundle.main.executableURL) -> String {
        let enclosing = executable?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = bundle.pathExtension == "app" ? bundle : enclosing
        guard let app, app.pathExtension == "app" else { return "<GestureHub.app>/Contents/Resources/PhysicalRunner/prepare.py" }
        return app.appendingPathComponent("Contents/Resources/PhysicalRunner/prepare.py").path
    }

    public static func load(for device: PhysicalDeviceInfo, from url: URL? = nil) throws -> PhysicalRunnerRegistration {
        let candidates: [URL]
        if let url {
            candidates = [url]
        } else {
            let primary = defaultURL(watch: device.isAppleWatch)
            let fallback = legacyFallbackURL(watch: device.isAppleWatch)
            candidates = primary.standardizedFileURL == fallback.standardizedFileURL ? [primary] : [primary, fallback]
        }
        for candidate in candidates {
            if let data = try? Data(contentsOf: candidate),
               let reg = try? JSONDecoder().decode(Self.self, from: data) {
                return reg
            }
        }
        throw PhysicalXCTestError.refused("Build the runner first: python3 \"\(preparationPath())\" --platform "
            + "\(device.isAppleWatch ? "watchOS" : "iOS") --team <TEAM_ID> --bundle-prefix <PREFIX> --output <DIR>")
    }

    /// xctestrun(형식 1·2)의 러너 대상에 환경 변수를 넣고, 테스트 호스트 번들 ID를 돌려준다.
    public static func inject(environment: [String: String], into plist: [String: Any],
                              target: String = runnerTarget) throws -> (plist: [String: Any], hostBundleID: String) {
        func patch(_ t: [String: Any]) -> [String: Any] {
            var t = t
            var env = t["EnvironmentVariables"] as? [String: String] ?? [:]
            env.merge(environment) { $1 }
            t["EnvironmentVariables"] = env
            var testEnv = t["TestingEnvironmentVariables"] as? [String: String] ?? [:]
            testEnv.merge(environment) { $1 }
            t["TestingEnvironmentVariables"] = testEnv
            t["SystemAttachmentLifetime"] = "keepNever"
            t["TestTimeoutsEnabled"] = true
            t["DefaultTestExecutionTimeAllowance"] = executionAllowance
            t["MaximumTestExecutionTimeAllowance"] = executionAllowance
            return t
        }
        var plist = plist
        if var t = plist[target] as? [String: Any], let host = t["TestHostBundleIdentifier"] as? String {
            t = patch(t)
            plist[target] = t
            return (plist, host)
        }
        if var configs = plist["TestConfigurations"] as? [[String: Any]] {
            var host: String?
            for c in configs.indices {
                guard var targets = configs[c]["TestTargets"] as? [[String: Any]] else { continue }
                for i in targets.indices where targets[i]["BlueprintName"] as? String == target {
                    targets[i] = patch(targets[i])
                    host = host ?? targets[i]["TestHostBundleIdentifier"] as? String
                }
                configs[c]["TestTargets"] = targets
            }
            if let host {
                plist["TestConfigurations"] = configs
                return (plist, host)
            }
        }
        throw PhysicalXCTestError.refused("The run configuration has no \(target) test target. Rebuild with \(preparationPath()).")
    }
}

// MARK: - Session

public final class PhysicalXCTestSession: @unchecked Sendable {
    public enum State: String, Sendable { case starting, ready, stopped }

    public let device: PhysicalDeviceInfo
    public let sessionID: UUID
    private var target: String?
    public var targetBundleID: String? { lock.withLock { target } }
    public var transportKind: PhysicalXCTestTransportKind { transport.kind }

    private let transport: PhysicalXCTestTransport
    private var codec: EncryptedRunnerFrame
    private let accessCheck: () throws -> Void
    private let allowance: PhysicalDeviceAllowanceStore
    private static let pingWait: TimeInterval = 10
    /// Whether the caller of a command may still use the device. The lock of the session and the check of the device can take long.
    @TaskLocal package static var checkCaller: (@Sendable () throws -> Void)?
    private let process: Process?
    private let work: URL?
    private let configuration: URL?
    private let runners: PhysicalRunnerProcesses
    private let startupLimit: Double
    private let commandWait: Double
    private let started = PhysicalClock.now
    private let lock = NSLock()
    private var ready = false, finished = false, cleaned = false
    private var failure: PhysicalXCTestError?
    private var recordedExit = false
    private let keepAlive: DispatchSourceTimer
    private let keepAliveInterval: TimeInterval
    private var nextPing = DispatchTime.distantFuture

    init(device: PhysicalDeviceInfo, sessionID: UUID, key: SymmetricKey, target: String?, transport: PhysicalXCTestTransport,
         accessCheck: @escaping () throws -> Void, process: Process? = nil, work: URL? = nil, configuration: URL? = nil,
         startupLimit: Double = 90, commandWait: Double = 20, runners: PhysicalRunnerProcesses = .shared,
         allowance: PhysicalDeviceAllowanceStore = PhysicalDeviceAllowanceStore(), keepAliveInterval: TimeInterval? = nil,
         keepAlive: DispatchSourceTimer? = nil) throws {
        self.device = device
        self.sessionID = sessionID
        self.target = target
        self.transport = transport
        self.codec = try EncryptedRunnerFrame(key: key, session: sessionID, sending: .clientToServer)
        self.accessCheck = accessCheck
        self.process = process
        self.work = work
        self.configuration = configuration
        self.startupLimit = startupLimit
        self.commandWait = commandWait
        self.runners = runners
        self.allowance = allowance
        self.keepAliveInterval = keepAliveInterval ?? transport.kind.keepAliveInterval
        // Its own queue. The global one starts no thread for a ping while the others are all busy.
        self.keepAlive = keepAlive ?? DispatchSource.makeTimerSource(queue: DispatchQueue(label: "gesturehub.runner-ping", qos: .utility))
        self.keepAlive.setEventHandler { [weak self] in self?.pingIfIdle() }
        self.keepAlive.activate()
        // A client can detach between launch and the first status poll.
        self.keepAlive.schedule(deadline: .now() + startupLimit)
        process?.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { self.recordExitIfNeeded() }
        }
    }

    deinit {
        _ = stop()
    }

    private static func writePrivateFile(_ data: Data, to url: URL) throws {
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            throw PhysicalXCTestError.refused("Cannot write the private XCTest configuration.")
        }
        defer { Darwin.close(fd) }
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, base + off, raw.count - off)
                if n > 0 { off += n }
                else if n < 0 && errno == EINTR { continue }
                else { throw PhysicalXCTestError.refused("Cannot write the private XCTest configuration.") }
            }
        }
    }

    static func checkForegroundAccess(_ id: UUID, manager: PhysicalDeviceManager, watch: PhysicalUnlockWatch? = nil) throws {
        let current = try manager.allowance.requireAllowed(id)
        guard current.isWired || current.pairingState == "paired" else {
            throw PhysicalXCTestError.refused("Select a paired Apple Watch, or an iPhone or iPad over USB or paired on the network, for XCTest.")
        }
        if let watch { try watch.requireUnlocked() }
        else if try manager.isPasscodeRequired(id) { throw PhysicalDeviceError.locked }
        try manager.allowance.requireAllowed(id)
    }

    /// Everything that is known before `start` launches something. It changes nothing.
    /// `gesturectl` asks this before it lets the app approve a device.
    @discardableResult
    package static func checkStart(device: PhysicalDeviceInfo, manager: PhysicalDeviceManager, target: String?,
                                   registration: PhysicalRunnerRegistration? = nil, additionalProtectedBundleIDs: Set<String> = [])
        throws -> (device: PhysicalDeviceInfo, udid: String, registration: PhysicalRunnerRegistration, configuration: [String: Any]) {
        try PhysicalXCTestPolicy.checkTarget(target, additionalProtected: additionalProtectedBundleIDs)
        let allowed = try manager.allowance.requireAllowed(device.identifier)
        try checkForegroundAccess(allowed.identifier, manager: manager)
        guard let udid = allowed.hardwareUDID, !udid.isEmpty,
              udid.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil else {
            throw PhysicalXCTestError.refused("Missing or invalid hardware UDID for the selected device.")
        }
        let reg = try registration ?? PhysicalRunnerRegistration.load(for: allowed)
        guard let base = NSDictionary(contentsOfFile: reg.configuration) as? [String: Any] else {
            throw PhysicalXCTestError.refused("Cannot read the run configuration at \(reg.configuration). Rebuild the runner.")
        }
        // It needs a test target with a host. Without one `start` would fail after the approval.
        _ = try PhysicalRunnerRegistration.inject(environment: [:], into: base)
        return (allowed, udid, reg, base)
    }

    /// 허용된 기기에서 러너를 띄운다. 기기가 잠겨 있으면 거부한다.
    public static func start(device: PhysicalDeviceInfo, manager: PhysicalDeviceManager, target: String?,
                             registration: PhysicalRunnerRegistration? = nil,
                             additionalProtectedBundleIDs: Set<String> = [],
                             runners: PhysicalRunnerProcesses = .shared) throws -> PhysicalXCTestSession {
        let (allowed, udid, reg, base) = try checkStart(device: device, manager: manager, target: target, registration: registration,
                                                        additionalProtectedBundleIDs: additionalProtectedBundleIDs)
        let watch = PhysicalUnlockWatch { try manager.isPasscodeRequired(allowed.identifier) }
        let access = { try checkForegroundAccess(allowed.identifier, manager: manager, watch: watch) }
        let kind = PhysicalXCTestTransportKind.select(for: allowed)
        let session = UUID(), key = EncryptedRunnerFrame.makeKey(), port = UInt16.random(in: 49152...65535)
        var env = ["GESTUREHUB_SESSION": session.uuidString, "GESTUREHUB_PORT": "\(port)",
                   "GESTUREHUB_KEY": key.withUnsafeBytes { Data($0).base64EncodedString() },
                   "GESTUREHUB_TRANSPORT": kind == .usbLoopback ? "usb" : "files"]
        env["GESTUREHUB_TARGET"] = target
        let (plist, host) = try PhysicalRunnerRegistration.inject(environment: env, into: base)

        let fm = FileManager.default
        let dir = URL(fileURLWithPath: reg.configuration).deletingLastPathComponent()
        let work = dir.appendingPathComponent("GestureHub-\(session.uuidString)")
        let config = work.appendingPathExtension("xctestrun")
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var launchedProcess: Process?
        do {
            let bytes = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try writePrivateFile(bytes, to: config)
            let transport: PhysicalXCTestTransport = kind == .usbLoopback
                ? USBMuxLoopbackTransport(hardwareUDID: udid, port: port)
                : ContainerFileTransport(deviceID: allowed.identifier, bundleID: host, session: session, workDirectory: work,
                                         devicectl: manager.devicectl)
            let logURL = work.appendingPathComponent("xcodebuild.log")
            guard fm.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw PhysicalXCTestError.refused("Cannot create the runner log.")
            }
            let log = try FileHandle(forWritingTo: logURL)
            defer { try? log.close() }
            let files = kind == .containerFiles
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xcodebuild")
            process.arguments = [
                "test-without-building", "-xctestrun", config.path, "-destination", "id=\(udid)",
                "-parallel-testing-enabled", "NO", "-destination-timeout", files ? "120" : "30",
                "-resultBundlePath", work.appendingPathComponent("test.xcresult").path,
            ] + PhysicalRunnerRegistration.timeoutArguments
            (process.standardOutput, process.standardError, process.standardInput) = (log, log, FileHandle.nullDevice)
            try process.runTool()
            launchedProcess = process
            runners.add(process)
            return try PhysicalXCTestSession(device: allowed, sessionID: session, key: key, target: target, transport: transport,
                                             accessCheck: access, process: process, work: work, configuration: config,
                                             startupLimit: files ? 240 : 90, commandWait: files ? 45 : 20, runners: runners,
                                             allowance: manager.allowance)
        } catch {
            if let launchedProcess {
                Shell.terminate(launchedProcess, grace: 2)
                runners.remove(launchedProcess)
            }
            try? fm.removeItem(at: work)
            try? fm.removeItem(at: config)
            throw error
        }
    }

    public var state: State {
        lock.withLock {
            recordExitIfNeeded()
            return finished ? .stopped : ready ? .ready : .starting
        }
    }

    /// As `state`, but without waiting for a command. A runner that answers one is there.
    package var isLive: Bool {
        guard lock.try() else { return true }
        defer { lock.unlock() }
        recordExitIfNeeded()
        return !finished
    }

    // Called under the request lock, including from the process termination callback.
    private func recordExitIfNeeded() {
        guard !cleaned, !recordedExit, let process, !process.isRunning else { return }
        recordedExit = true
        let log = PhysicalRunnerExit.tail(in: work)
        // Drop session secrets before observers receive the timer cancellation.
        cleanup()
        let status = process.terminationStatus
        // EOF may arrive before xcodebuild writes its tunnel diagnosis. Never replace the
        // original error with a generic SIGTERM from our own abort.
        guard !finished || status == 65 || PhysicalRunnerExit.hasTunnelDiagnosis(log) else { return }
        let detail = PhysicalRunnerExit.description(status: status, log: log)
        if case .unconfirmed = failure { failure = .unconfirmed(detail) }
        else { failure = .ended(detail) }
        if !finished { interrupt() }
    }

    private func checkAlive() throws {
        recordExitIfNeeded()
        if let failure { throw failure }
        guard !finished else { throw PhysicalXCTestError.ended("The XCTest session has stopped. Start a new session.") }
    }

    private func abort(_ error: PhysicalXCTestError) -> PhysicalXCTestError {
        recordExitIfNeeded()
        if let failure { return failure }
        failure = error
        interrupt(allowExitReport: ready)
        if let configuration { try? FileManager.default.removeItem(at: configuration) }
        // Bound cleanup even if xcodebuild ignores SIGTERM. Give exit 65 time to flush.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.stop()
        }
        return error
    }

    /// 아직 준비 전이면 핸드셰이크(reply-0 "ready")를 한 번 시도한다.
    public func status() throws -> State {
        try lock.withLock {
            try checkAlive()
            if !ready { try handshake() }
            if !ready && PhysicalClock.now - started > startupLimit {
                throw abort(.ended("XCTest did not report ready within \(Int(startupLimit)) seconds."))
            }
            return ready ? .ready : .starting
        }
    }

    private func handshake() throws {
        do {
            guard try transport.connectIfReady(),
                  let frame = try transport.receive(sequence: codec.nextReceiveSequence, deadline: PhysicalClock.now + 4) else { return }
            let reply = try JSONDecoder().decode(RunnerReply.self, from: codec.open(frame))
            guard reply.state == "ready" else { throw RunnerFrameError.malformed }
            ready = true
            if let usb = transport as? USBMuxLoopbackTransport {
                usb.monitorIdle { [weak self, weak usb] in
                    guard let self, let usb else { return }
                    self.lock.withLock {
                        guard !self.finished, usb.idleLinkFailed else { return }
                        _ = self.abort(.ended("The USB runner disconnected. " + PhysicalRunnerExit.reconnect + "."))
                    }
                }
            }
            schedulePing()
        } catch let e as PhysicalXCTestError {
            throw abort(e)
        } catch {
            throw abort(.runner("The runner handshake failed (\(error.localizedDescription)). Rebuild the runner with \(PhysicalRunnerRegistration.preparationPath())."))
        }
    }

    // One shot after each completed exchange. Status polling must not postpone the ping.
    private func schedulePing() {
        nextPing = .now() + keepAliveInterval
        keepAlive.schedule(deadline: nextPing)
    }

    private func pingIfIdle() {
        lock.withLock {
            guard !finished else { return }
            guard ready else {
                _ = abort(.ended("XCTest did not report ready within \(Int(startupLimit)) seconds."))
                return
            }
            // A foreground request may have reset the deadline while this callback waited for the lock.
            guard DispatchTime.now() >= nextPing else {
                keepAlive.schedule(deadline: nextPing)
                return
            }
            // Runner ping never touches the app. Check revocation without spawning a lockState process.
            do {
                try checkAlive()
                try allowance.requireAllowed(device.identifier)
            } catch {
                keepAlive.cancel()
                return
            }
            let deadline = PhysicalClock.now + Self.pingWait
            PhysicalDeviceManager.$devicectlDeadline.withValue(deadline) {
                _ = try? exchangeLocked(RunnerRequest(action: "ping"), deadline: deadline)
            }
        }
    }

    private func verifyAccess() throws {
        do { try accessCheck() }
        catch let error as PhysicalDeviceError {
            switch error {
            case .unreachable, .unavailable, .noSuchDevice:
                _ = abort(.ended(error.localizedDescription + " " + PhysicalRunnerExit.reconnect + "."))
            default: break
            }
            throw error
        }
    }

    private func command(_ request: RunnerRequest) throws -> RunnerReply {
        try lock.withLock {
            try checkAlive()
            guard ready else { throw PhysicalXCTestError.refused("Poll physical xctest_status until ready.") }
            try verifyAccess()
            try Self.checkCaller?()
            return try exchangeLocked(request, deadline: PhysicalClock.now + commandWait)
        }
    }

    private func exchangeLocked(_ request: RunnerRequest, deadline: Double) throws -> RunnerReply {
        defer { if !finished { schedulePing() } }
        let reply: RunnerReply
        do {
            let sequence = codec.nextSendSequence
            let frame = try codec.seal(JSONEncoder().encode(request))
            try transport.send(frame, sequence: sequence, deadline: deadline)
            guard PhysicalClock.now < deadline, let answer = try transport.receive(sequence: sequence, deadline: deadline) else {
                throw PhysicalXCTestError.transport("No runner reply in time.")
            }
            reply = try JSONDecoder().decode(RunnerReply.self, from: codec.open(answer))
        } catch {
            let reason = error.localizedDescription + " To resume, " + PhysicalRunnerExit.reconnect + "."
            if request.action == "ping" { throw abort(.ended("XCTest ping failed. " + reason)) }
            let failure = abort(.unconfirmed(reason))
            if case .ended(let exit) = failure { throw PhysicalXCTestError.unconfirmed(exit) }
            throw failure
        }
        if let message = reply.error { throw PhysicalXCTestError.runner(message) }
        return reply
    }

    /// A repeated start never replaces a live process. Commit a new target only
    /// after the runner confirms foreground activation on the authenticated channel.
    package func resume(target requested: String) throws {
        try PhysicalXCTestPolicy.checkTarget(requested)
        try lock.withLock {
            try checkAlive()
            try verifyAccess()
            guard ready else {
                guard requested == target else { throw PhysicalXCTestError.refused("Poll xctest_status until ready before changing apps.") }
                return
            }
            let changed = requested != target
            let request = changed ? RunnerRequest(action: "retarget", target: requested) : RunnerRequest(action: "activate")
            try Self.checkCaller?()
            let reply = try exchangeLocked(request, deadline: PhysicalClock.now + commandWait)
            guard reply.state == "foreground" else {
                throw PhysicalXCTestError.runner("Target activation unconfirmed. Rebuild the runner with PhysicalRunner/prepare.py.")
            }
            target = requested
        }
    }

    public func ping() throws -> String {
        try command(RunnerRequest(action: "ping")).state ?? "pong"
    }

    public func activate() throws {
        _ = try command(RunnerRequest(action: "activate"))
    }

    public func describe() throws -> PhysicalXCTestSnapshot {
        let r = try command(RunnerRequest(action: "describe"))
        return PhysicalXCTestPolicy.capped(r.elements ?? [], truncated: r.truncated ?? false)
    }

    private static func request(_ action: String, _ selector: PhysicalXCTestSelector) -> RunnerRequest {
        switch selector {
        case .identifier(let v): return RunnerRequest(action: action, target: v)
        case .label(let v): return RunnerRequest(action: action, label: v)
        }
    }

    public func wait(for selector: PhysicalXCTestSelector, seconds: Double = 3) throws -> Bool {
        try PhysicalXCTestPolicy.checkSelector(selector)
        guard seconds.isFinite, (0...PhysicalXCTestPolicy.maxWaitSeconds).contains(seconds) else {
            throw PhysicalXCTestError.refused("Wait must be 0 to 10 seconds.")
        }
        var r = Self.request("wait", selector)
        r.seconds = seconds
        return try command(r).found ?? false
    }

    public func tap(_ selector: PhysicalXCTestSelector) throws {
        try PhysicalXCTestPolicy.checkSelector(selector)
        _ = try command(Self.request("tap", selector))
    }

    public func tap(x: Double, y: Double) throws -> PhysicalAppFrame {
        try PhysicalXCTestPolicy.checkPoint(x, y)
        return try coordinateCommand(RunnerRequest(action: "tap", x: x, y: y))
    }

    public func swipe(x: Double, y: Double, x2: Double, y2: Double,
                      seconds: Double = PhysicalXCTestPolicy.defaultPressSeconds, hold: Double = 0) throws -> PhysicalAppFrame {
        try PhysicalXCTestPolicy.checkSwipe(x: x, y: y, x2: x2, y2: y2, seconds: seconds, hold: hold)
        return try coordinateCommand(RunnerRequest(action: "swipe", seconds: seconds, x: x, y: y, x2: x2, y2: y2, hold: hold > 0 ? hold : nil))
    }

    private static let rebuild = "Rebuild the runner with PhysicalRunner/prepare.py."

    private func coordinateCommand(_ request: RunnerRequest) throws -> PhysicalAppFrame {
        let reply = try newerCommand(request)
        guard let frame = reply.frame, frame.width > 0, frame.height > 0 else {
            throw PhysicalXCTestError.runner("Missing app frame. \(Self.rebuild)")
        }
        guard request.hold == nil || reply.hold == request.hold else {
            throw PhysicalXCTestError.runner("The swipe went out, but the runner did not confirm hold. Look at the screen before you repeat it. \(Self.rebuild)")
        }
        return frame
    }

    /// A runner of an earlier version takes a request that it does not know for a wrong selector.
    private func newerCommand(_ request: RunnerRequest) throws -> RunnerReply {
        do {
            return try command(request)
        } catch PhysicalXCTestError.runner(let message) where message.contains("accessibility identifier or label") {
            throw PhysicalXCTestError.runner("\(message) \(Self.rebuild)")
        }
    }

    /// A JPEG of the app, upright and cut to its frame, so a fraction of the picture is the same fraction for `tap(x:y:)`.
    public func picture() throws -> Data {
        guard let picture = try newerCommand(RunnerRequest(action: "picture")).picture, !picture.isEmpty else {
            throw PhysicalXCTestError.runner("Missing app picture. \(Self.rebuild)")
        }
        return picture
    }

    public func type(_ text: String, into selector: PhysicalXCTestSelector) throws {
        try PhysicalXCTestPolicy.checkSelector(selector)
        guard !text.isEmpty, text.count <= PhysicalXCTestPolicy.maxTypeCharacters, text.utf8.count <= PhysicalXCTestPolicy.maxTypeBytes else {
            throw PhysicalXCTestError.refused("Pass 1 to 200 characters, up to 2048 UTF-8 bytes.")
        }
        var r = Self.request("type", selector)
        r.text = text
        _ = try command(r)
    }

    private func interrupt(allowExitReport: Bool = false) {
        finished = true
        keepAlive.cancel()
        transport.close()
        guard let process, process.isRunning else { return }
        if !allowExitReport { process.terminate() }
    }

    private func waitForExit(_ seconds: Double) {
        guard let process else { return }
        let end = PhysicalClock.now + seconds
        while process.isRunning && PhysicalClock.now < end { Thread.sleep(forTimeInterval: 0.05) }
    }

    private func cleanup() {
        cleaned = true
        if let process { runners.remove(process) }
        if let configuration { try? FileManager.default.removeItem(at: configuration) }
        if let work { try? FileManager.default.removeItem(at: work) }
    }

    /// 러너에 stop을 보내고 끝날 때까지 기다린 뒤 임시 파일을 지운다. 깨끗이 끝났으면 true.
    @discardableResult
    public func stop() -> Bool { lock.withLock(stopLocked) }

    /// The stop that a call asks for. It can wait for a ping, so it looks at its caller again. When that refuses, the runner goes on.
    package func stopForCaller() throws -> Bool {
        try lock.withLock {
            try Self.checkCaller?()
            return stopLocked()
        }
    }

    private func stopLocked() -> Bool {
        guard !cleaned else { return false }
        keepAlive.cancel()
        let files = transport.kind == .containerFiles
        if ready, !finished, process?.isRunning ?? true {
            let sequence = codec.nextSendSequence
            if let frame = try? codec.seal(JSONEncoder().encode(RunnerRequest(action: "stop"))) {
                try? transport.send(frame, sequence: sequence, deadline: PhysicalClock.now + (files ? 8 : 2))
            }
            waitForExit(files ? 30 : 10)
        }
        var clean = true
        if let process {
            clean = !process.isRunning && process.terminationReason == .exit && process.terminationStatus == 0
        }
        interrupt()
        // waitUntilExit()는 기기에 닿지 못해 멈춘 xcodebuild를 끝없이 기다릴 수 있다. 시한을 둔다.
        if let process { Shell.terminate(process, grace: 2) }
        cleanup()
        return clean
    }
}

/// GestureHub가 띄운 xcodebuild 러너 프로세스. 세션 정리가 멈췄을 때 이것만 끝낸다.
public final class PhysicalRunnerProcesses: @unchecked Sendable {
    public init() {}
    public static let shared = PhysicalRunnerProcesses()
    private let lock = NSLock()
    private var processes: [ObjectIdentifier: Process] = [:]

    private var closed = false

    package func add(_ process: Process) {
        let refused = lock.withLock {
            guard !closed else { return true }
            processes[ObjectIdentifier(process)] = process
            return false
        }
        if refused { Shell.terminate(process, grace: 2) }
    }

    package func close() {
        lock.withLock { closed = true }
    }
    package func remove(_ process: Process) { _ = lock.withLock { processes.removeValue(forKey: ObjectIdentifier(process)) } }
    package var running: [Process] { lock.withLock { processes.values.filter(\.isRunning) } }

    /// 아직 실행 중인 러너를 모두 끝낸다. 끝낸 프로세스 ID를 돌려준다.
    @discardableResult
    package func terminateAll(grace: Double = 2) -> [Int32] {
        let list = lock.withLock { () -> [Process] in defer { processes.removeAll() }; return Array(processes.values) }
        return list.filter(\.isRunning).map { p in
            let pid = p.processIdentifier
            Shell.terminate(p, grace: grace)
            return pid
        }
    }
}
