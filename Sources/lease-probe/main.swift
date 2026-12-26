// One server process, many clients over a UNIX socket. The server hosts one real GestureMCPServer per connection.
import Foundation
import GestureAutomationServer
import SimulatorCoordination

setvbuf(stdout, nil, _IOLBF, 0)
alarm(180)
signal(SIGPIPE, SIG_IGN)
let argv = CommandLine.arguments

func address<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array(path.utf8.prefix($0.count - 1))) }
    return withUnsafePointer(to: &a) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}
final class Lines {
    let fd: Int32
    var buf = Data()
    init(_ fd: Int32) { self.fd = fd }
    func next() -> Data? {
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            if let nl = buf.firstIndex(of: 10) {
                let l = Data(buf[buf.startIndex..<nl])
                buf.removeSubrange(buf.startIndex...nl)
                return l
            }
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return nil }
            buf.append(contentsOf: chunk[0..<n])
        }
    }
}
func json(_ o: [String: Any]) -> Data {
    try! JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes])
}
func put(_ fd: Int32, _ d: Data) {
    let d = d + Data([10])
    d.withUnsafeBytes { p in
        var o = 0
        while o < p.count {
            let n = write(fd, p.baseAddress! + o, p.count - o)
            if n <= 0 { return }
            o += n
        }
    }
}

func serve(_ sock: String, _ dir: String) -> Never {
    let store = LeaseStore(directory: URL(fileURLWithPath: dir))
    unlink(sock)
    let s = socket(AF_UNIX, SOCK_STREAM, 0)
    guard address(sock, { bind(s, $0, $1) }) == 0, listen(s, 16) == 0 else {
        print("bind failed")
        exit(1)
    }
    print("ready")
    while true {
        let c = accept(s, nil, nil)
        if c < 0 { continue }
        var pid: pid_t = 0
        var n = socklen_t(MemoryLayout<pid_t>.size)
        getsockopt(c, SOL_LOCAL, LOCAL_PEERPID, &pid, &n)
        // Worst case on purpose: every client reports the same agent identity and owner.
        let who = AgentIdentity(
            agentName: "Claude Code", provider: "Anthropic", project: "demo", sessionID: "same-session")
        let adapter = Adapter(store: store, pid: pid, identity: who)
        let work = DispatchQueue(label: "conn")
        Thread.detachNewThread {
            let r = Lines(c)
            while let line = r.next() {
                guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                work.async { if let out = adapter.handle(m) { put(c, json(out)) } }
            }
            adapter.end()
            work.sync {}
            close(c)
        }
    }
}
/// A separate client process: stdio <-> socket, like `gesturectl mcp` will be.
func bridge(_ sock: String) -> Never {
    let s = socket(AF_UNIX, SOCK_STREAM, 0)
    guard address(sock, { connect(s, $0, $1) }) == 0 else { exit(2) }
    Thread.detachNewThread {
        let r = Lines(s)
        while let l = r.next() { put(1, l) }
        exit(3)
    }
    let r = Lines(0)
    while let l = r.next() { put(s, l) }
    exit(0)
}
if argv.count > 3, argv[1] == "serve" { serve(argv[2], argv[3]) }
if argv.count > 2, argv[1] == "bridge" { bridge(argv[2]) }

final class Client {
    let p = Process(), i = Pipe(), o = Pipe()
    var id = 0
    let lines: Lines
    private let ended = DispatchSemaphore(value: 0)
    init(_ root: URL) {
        p.currentDirectoryURL = root
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = ["bridge", "probe.sock"]
        p.standardInput = i
        p.standardOutput = o
        p.terminationHandler = { [ended] _ in ended.signal() }
        try! p.run()
        lines = Lines(o.fileHandleForReading.fileDescriptor)
        send("initialize", [:])
        _ = reply()
    }
    func send(_ m: String, _ params: [String: Any]) {
        id += 1
        put(i.fileHandleForWriting.fileDescriptor, json(["jsonrpc": "2.0", "id": id, "method": m, "params": params]))
    }
    func reply() -> [String: Any] {
        (lines.next().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["result"]
            as? [String: Any] ?? [:]
    }
    func start(_ a: [String: Any]) { send("tools/call", ["name": "device", "arguments": a]) }
    func device(_ a: [String: Any]) -> (Bool, [String: Any], String) {
        start(a)
        return result()
    }
    func result() -> (Bool, [String: Any], String) {
        let r = reply()
        let t = ((r["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        return (r["isError"] as? Bool != true && !r.isEmpty, (r["structuredContent"] as? [String: Any]) ?? [:], t)
    }
    // A reply before the ticket appears is evidence of a missed wait.
    func waiting(_ store: LeaseStore, position: Int) -> Bool {
        var reply = pollfd(fd: lines.fd, events: Int16(POLLIN), revents: 0)
        return until { store.waiting(for: "SIM-2") == position || poll(&reply, 1, 0) > 0 }
            && store.waiting(for: "SIM-2") == position
    }
    func kill9() {
        kill(p.processIdentifier, SIGKILL)
        if ended.wait(timeout: .now() + 60) == .timedOut { exit(2) }
    }
}
func acquire(_ u: String, wait: Int = 0) -> [String: Any] {
    ["action": "acquire", "udid": u, "boot": false, "wait_seconds": wait]
}
var failed = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failed += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  [\(detail)]")")
}
func until(_ s: Double = 20, _ f: () -> Bool) -> Bool {
    let e = Date().addingTimeInterval(s)
    while Date() < e {
        if f() { return true }
        usleep(20_000)
    }
    return f()
}

func run() throws -> Bool {
    print(Adapter.mode)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.path
    let sock = "probe.sock"
    let store = LeaseStore(directory: root)
    let server = Process()
    let ready = Pipe()
    server.currentDirectoryURL = root
    server.executableURL = URL(fileURLWithPath: argv[0])
    server.arguments = ["serve", sock, dir]
    server.standardOutput = ready
    let ended = DispatchSemaphore(value: 0)
    server.terminationHandler = { _ in ended.signal() }
    try server.run()
    defer {
        if server.isRunning { server.terminate() }
        if ended.wait(timeout: .now() + 60) == .timedOut { exit(2) }
    }
    guard Lines(ready.fileHandleForReading.fileDescriptor).next() == Data("ready".utf8) else { return false }
    let a = Client(root)
    let b = Client(root)
    let c = Client(root)
    let d = Client(root)
    defer { for client in [a, b, c, d] where client.p.isRunning { client.kill9() } }
    print("server pid \(server.processIdentifier), clients \([a, b, c, d].map { $0.p.processIdentifier })")
    let ra = a.device(acquire("SIM-1"))
    let rb = b.device(acquire("SIM-2"))
    check("two clients hold two devices", ra.0 && rb.0 && store.leases().count == 2, rb.2.prefix(90).description)
    guard let tb = rb.1["token"] as? String else { return false }
    let shared = c.device(acquire("SIM-2"))
    check("a third client with the same owner cannot share SIM-2", !shared.0, shared.2.prefix(80).description)
    let steal = c.device(["action": "release", "token": tb])
    check("another client cannot release B's token", !steal.0 && store.lease(for: "SIM-2")?.token == tb)
    c.start(acquire("SIM-2", wait: 120))
    let queued = c.waiting(store, position: 1)
    d.start(acquire("SIM-2", wait: 120))
    let two = d.waiting(store, position: 2)
    check("C and D wait in order for SIM-2", queued && two, "waiting \(store.waiting(for: "SIM-2"))")
    let response = a.device(["action": "sessions"])
    check("A's call is not delayed by waiting clients", response.0 && (!two || store.waiting(for: "SIM-2") == 2))
    a.kill9()
    check("A killed: SIM-1 is released", until { store.lease(for: "SIM-1") == nil })
    check(
        "A killed: B keeps the same lease", store.lease(for: "SIM-2")?.token == tb,
        store.lease(for: "SIM-2").map { "holder token \($0.token.prefix(8))" } ?? "lease gone")
    c.kill9()
    check(
        "C killed while waiting: its ticket goes, D's stays", d.waiting(store, position: 1),
        "waiting \(store.waiting(for: "SIM-2"))")
    let rel = b.device(["action": "release", "token": tb])
    check("B can still use its token", rel.0 && rel.1["released"] as? Bool == true, rel.2.prefix(80).description)
    if rel.0 && rel.1["released"] as? Bool == true && until(20, { (store.lease(for: "SIM-2")?.token ?? tb) != tb }) {
        let rd = d.result()
        check("D receives SIM-2 next", rd.0)
    } else {
        check("D receives SIM-2 next", false)
    }
    d.kill9()
    b.kill9()
    check("all gone: registry is empty", until { store.leases().isEmpty && store.allQueues().isEmpty })
    print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
    return failed == 0
}

exit(try run() ? 0 : 1)
