import CryptoKit
import Darwin
import Foundation
import HubCore
import Synchronization
import Testing
@testable import BrowserKit

/// A debugger of this test process on a loopback port, so `DevToolsChrome` adopts it as a Chrome that BrowserHub
/// started. It answers `Target.getTargets` with one page and every other command with nothing. No browser runs.
private final class FakeDebugger: Sendable {
    let port: Int
    let path = "/devtools/browser/" + UUID().uuidString
    let methods = Mutex<[String]>([])
    private let listener: Int32
    /// Runs when a command arrived and before its answer goes out.
    private let arrived: @Sendable (String) -> Void

    init(arrived: @escaping @Sendable (String) -> Void) throws {
        self.arrived = arrived
        let server = socket(AF_INET, SOCK_STREAM, 0)
        listener = server
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bare in
                bind(server, bare, size) == 0 && listen(server, 4) == 0 && getsockname(server, bare, &size) == 0
            }
        }
        try #require(bound)
        port = Int(UInt16(bigEndian: address.sin_port))
        Thread.detachNewThread { [self] in
            while case let client = accept(listener, nil, nil), client >= 0 {
                Thread.detachNewThread { [self] in serve(client) }
            }
        }
    }

    func stop() { close(listener) }

    /// The state files that a later process finds: the same pid, start time, executable and listener.
    func record(in home: BrowserHome) throws {
        try FileManager.default.createDirectory(at: home.devToolsProfile, withIntermediateDirectories: true)
        try "\(port)\n\(path)".write(to: home.devToolsProfile.appendingPathComponent("DevToolsActivePort"),
                                     atomically: true, encoding: .utf8)
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        try #require(proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, size) == size)
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        try #require(proc_pidpath(getpid(), &buffer, UInt32(buffer.count)) > 0)
        let state: [String: Any] = [
            "pid": getpid(), "start": [info.pbi_start_tvsec, info.pbi_start_tvusec], "port": port, "path": path,
            "executable": URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
        ]
        try JSONSerialization.data(withJSONObject: state).write(to: home.devToolsState)
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        func take(_ count: Int) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: count), have = 0
            while have < count {
                let got = bytes.withUnsafeMutableBytes { read(client, $0.baseAddress! + have, count - have) }
                guard got > 0 else { return nil }
                have += got
            }
            return bytes
        }
        func put(_ bytes: [UInt8]) { _ = bytes.withUnsafeBytes { write(client, $0.baseAddress!, bytes.count) } }

        var head: [UInt8] = []
        while !head.suffix(4).elementsEqual(Array("\r\n\r\n".utf8)) {
            guard let next = take(1) else { return }
            head += next
        }
        let key = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix("sec-websocket-key:") }?.split(separator: " ").last ?? ""
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8)))
        put(Array(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: \(accept.base64EncodedString())\r\n\r\n").utf8))

        while let start = take(2) {
            var length = Int(start[1] & 0x7f)
            if length == 126 {
                guard let long = take(2) else { return }
                length = Int(long[0]) << 8 | Int(long[1])
            }
            guard let mask = take(4), let masked = take(length), start[0] & 0x0f == 1 else { return }
            let text = Data(masked.enumerated().map { $1 ^ mask[$0 % 4] })
            guard let command = parseJSONDict(text), let id = command.int("id"), let method = command.str("method")
            else { return }
            methods.withLock { $0.append(method) }
            arrived(method)
            let result: [String: Any] = method == "Target.getTargets"
                ? ["targetInfos": [["type": "page", "targetId": "A", "title": "", "url": "about:blank"]]] : [:]
            guard let reply = try? JSONSerialization.data(withJSONObject: ["id": id, "result": result]) else { return }
            put([0x81] + (reply.count < 126 ? [UInt8(reply.count)] : [126, UInt8(reply.count >> 8), UInt8(reply.count & 0xff)])
                + Array(reply))
        }
    }
}

@Suite struct DevToolsEnd {
    /// The connection ends while the list of pages is on its way. The tab stays open.
    @Test(arguments: [true, false]) func aTabIsNotClosedAfterTheEnd(ends: Bool) async throws {
        let ended = Flag()
        let debugger = try FakeDebugger { method in if ends, method == "Target.getTargets" { ended.set() } }
        defer { debugger.stop() }
        let home = BrowserHome(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: home.folder) }
        try debugger.record(in: home)
        let failure: BrowserError? = await withCheckedContinuation { result in
            Thread.detachNewThread {
                let context = BrowserContext(owner: "connection", list: .new, policy: .permissive,
                                             enter: { _, _ in BrowserGrant(check: {}, release: {}) },
                                             cancelled: { ended.isSet })
                result.resume(returning: BrowserContext.$current.withValue(context) {
                    do {
                        let chrome = try DevToolsChrome.adopt(home: home, attachSelected: false)
                        try #require(chrome).nav("close_tab", "A")
                        return nil
                    } catch { return error as? BrowserError ?? BrowserError(.browser, "\(error)") }
                })
            }
        }
        #expect(failure?.code == (ends ? "interrupted" : nil), "\(failure?.message ?? "")")
        #expect(debugger.methods.withLock { $0 } == ["Target.getTargets"] + (ends ? [] : ["Target.closeTarget"]))
    }
}

private final class Flag: Sendable {
    private let value = Mutex(false)
    var isSet: Bool { value.withLock { $0 } }
    func set() { value.withLock { $0 = true } }
}
