import Foundation
import CoreGraphics

/// 하드웨어 버튼 HID 이벤트를 시뮬레이터 안 도우미(`GestureHubSimHelper hidserve`)로 backboardd에 직접 넣는다.
///
/// iOS 27 시뮬레이터의 SimulatorHID는 dtuhidd(DeviceHub가 쓰는 CoreDevice HID)가 켜지면 내장 버튼·키보드 서비스를
/// IOHIDEventSystem에서 뗐다가, 호스트 Indigo 이벤트가 오면 같은 서비스 객체를 다시 붙인다. 이때 늦게 처리된 제거가
/// 다시 붙인 서비스까지 지워서(backboardd 로그 "Service added" 바로 뒤 "Service removed") 기기를 재부팅할 때까지
/// Indigo 버튼이 backboardd에 닿지 않는다. 도우미는 dtuhidd처럼 event-dispatch 권한으로 이벤트를 넣어 이 서비스를 거치지 않는다.
///
/// 도우미를 한 번 띄우는 데 1초 안팎이 걸려, 기기마다 하나를 띄워 두고 표준 입력으로 한 줄씩 보낸다.
final class SimHIDDispatcher: @unchecked Sendable {
    private static let registryLock = NSLock()
    private static var registry: [String: SimHIDDispatcher] = [:]

    static func shared(udid: String) -> SimHIDDispatcher {
        registryLock.lock()
        defer { registryLock.unlock() }
        if let existing = registry[udid] { return existing }
        let made = SimHIDDispatcher(udid: udid)
        registry[udid] = made
        return made
    }

    let udid: String
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private let lines = LineQueue()

    private init(udid: String) {
        self.udid = udid
        // 도우미가 먼저 끝난 뒤 파이프에 쓰면 SIGPIPE로 앱이 죽는다. 쓰기 오류로 받는다.
        signal(SIGPIPE, SIG_IGN)
    }

    deinit { stop() }

    /// SimulatorHID 서비스 식별자(backboardd 레지스트리 ID).
    static let mainScreenButtonsID: UInt64 = 0x0ACE_FADE_0000_0001
    static let externalKeyboardID: UInt64 = 0x0ACE_FADE_0000_0002

    /// 버튼·키를 누르거나(down) 뗀다. sender를 주면 그 서비스에서 온 이벤트로 넣는다(기본은 내장 버튼).
    /// 도우미를 띄우지 못하거나 답이 없으면 오류를 던진다(호출한 쪽이 Indigo로 보낸다).
    func send(page: UInt32, usage: UInt32, down: Bool, sender: UInt64? = nil) throws {
        var line = String(format: "0x%X 0x%X %d", page, usage, down ? 1 : 0)
        if let sender { line += String(format: " 0x%llX", sender) }
        let reply = try request(line)
        guard reply == "ok" else { throw GestureHubError(String(localized: "HID 도우미: \(reply)")) }
    }

    /// 그 화면에 손가락들을 넣는다. 좌표는 화면 대비 0~1 비율, mask는 Indigo 디지타이저 이벤트 마스크(엣지 플래그 포함).
    func touch(displayUUID: String, mask: UInt32, touching: Bool, points: [CGPoint]) throws {
        var line = String(format: "touch %@ 0x%X %d %d", displayUUID, mask, touching ? 1 : 0, points.count)
        for p in points { line += String(format: " %.6f %.6f", p.x, p.y) }
        let reply = try request(line)
        guard reply == "ok" else { throw GestureHubError(String(localized: "HID 도우미: \(reply)")) }
    }

    /// 조회 결과를 모두 버린다(하드웨어 키보드를 붙이거나 떼서 서비스가 바뀌었을 때). 다음 조회는 새로 묻는다.
    func invalidateQueries() {
        cacheLock.lock()
        queryCache.removeAll()
        cacheLock.unlock()
    }

    /// 버튼·키보드 서비스가 빠졌는지 지금 물어 캐시를 채운다(기다리지 않는 Mac 키 입력이 처음부터 맞는 경로로 가게).
    func refreshServiceStatus() {
        for id in [Self.mainScreenButtonsID, Self.externalKeyboardID] {
            refresh(String(format: "has 0x%llX", id))
            // 빠져 있으면 고장으로 기억한다(isServiceMissing이 기록한다).
            _ = isServiceMissing(id, wait: true)
        }
    }

    /// 아직 키보드 서비스 고장을 모르는 동안 주기적으로(백그라운드에서) 상태를 다시 확인한다.
    /// GestureHub가 먼저 붙은 뒤 DeviceHub(dtuhidd)가 나중에 켜져도 키를 누르기 전에 곧바로 우회 경로로 바꾼다.
    func refreshServiceStatusIfNeeded() {
        cacheLock.lock()
        let alreadyKnown = brokenServices.contains(Self.externalKeyboardID)
        let detached = keyboardDetached
        cacheLock.unlock()
        guard !alreadyKnown, !detached else { return }
        _ = isServiceMissing(Self.externalKeyboardID, wait: false)
        _ = isServiceMissing(Self.mainScreenButtonsID, wait: false)
    }

    /// 도우미가 떠 있으면 가상 키보드 서비스를 뗀다(하드웨어 키보드 연결을 끌 때). 떠 있지 않으면 아무것도 하지 않는다.
    func releaseKeyboard() {
        lock.lock()
        let running = process?.isRunning == true
        lock.unlock()
        if running { _ = try? request("keyboard off") }
    }

    /// 도우미가 떠 있으면 가상 키보드에 눌린 채 남아 있는 일반 키·수정 키(Shift 등)를 모두 뗀다.
    func resetKeyboardKeys() {
        lock.lock()
        let running = process?.isRunning == true
        lock.unlock()
        if running { _ = try? request("keyboard reset") }
    }

    /// 도우미가 명령을 받았지만 기기가 거절했다(다시 보내도 같다).
    struct Rejected: Error { let message: String }

    /// 접는 기기의 힌지를 position(0~1)까지 움직이고, SpringBoard가 끝났다고 답할 때까지 기다린다.
    /// 도우미와 주고받지 못하면 일반 오류를, SpringBoard가 거절하면 `Rejected`를 던진다.
    func hinge(position: Double, duration: Double) throws {
        let reply = try request(String(format: "hinge %.4f %.3f", position, duration), timeout: 20)
        guard reply == "ok" else { throw Rejected(message: reply.replacingOccurrences(of: "error ", with: "")) }
    }

    /// SimulatorHID 서비스(0xACEFADE…)가 backboardd에서 빠졌는지. 알 수 없으면 false.
    /// wait가 false면 기다리지 않고 지난 결과를 돌려준다(메인 스레드의 키 입력처럼 막히면 안 되는 곳).
    /// 서비스 목록 전체(services)를 받지 않고 그 서비스 하나만 찾는다(backboardd 부담이 적다).
    ///
    /// 한 번 빠진 것을 보면 도우미가 다시 뜰 때(기기 재부팅 등)까지 빠진 것으로 둔다. 망가진 서비스는 재부팅 전까지
    /// 낫지 않는데, Indigo 이벤트가 올 때마다 잠깐 다시 붙었다 지워져서 그 순간 조회하면 "있음"으로 보인다.
    /// 그 결과로 다시 Indigo로 보내면 또 붙어 보이는 일이 되풀이됐다(키보드가 영문으로만 들어감).
    /// 하드웨어 키보드를 일부러 뗀 동안에는 키보드 서비스가 없는 게 정상이라 세지 않는다.
    func isServiceMissing(_ id: UInt64, wait: Bool = true) -> Bool {
        cacheLock.lock()
        let known = brokenServices.contains(id)
        let ignore = id == Self.externalKeyboardID && keyboardDetached
        cacheLock.unlock()
        if known { return true }
        guard cachedQuery(String(format: "has 0x%llX", id), wait: wait) == "has no", !ignore else { return false }
        cacheLock.lock()
        let stillAttached = !(id == Self.externalKeyboardID && keyboardDetached)
        if stillAttached { brokenServices.insert(id) }
        cacheLock.unlock()
        return stillAttached
    }

    /// 빠진 것을 본 서비스(재부팅 전까지 낫지 않는다).
    private var brokenServices: Set<UInt64> = []
    /// 하드웨어 키보드를 뗀 상태인지(그동안 키보드 서비스가 없는 건 정상).
    private var keyboardDetached = false

    func setKeyboardDetached(_ detached: Bool) {
        cacheLock.lock()
        keyboardDetached = detached
        cacheLock.unlock()
    }

    /// 그 화면의 내장 터치 서비스가 backboardd에서 빠졌는지. 알 수 없으면 false.
    func isDigitizerMissing(displayUUID: String) -> Bool {
        cachedQuery("digitizer \(displayUUID)", wait: true) == "digitizer no"
    }

    /// 조회 결과 캐시는 도우미 요청과 다른 잠금을 쓴다(도우미를 띄우는 동안 메인 스레드가 기다리지 않게).
    private let cacheLock = NSLock()
    private var queryCache: [String: (at: Date, reply: String)] = [:]
    private var refreshing: Set<String> = []

    /// 2초 동안 결과를 재사용한다. 2초가 지났을 때 wait가 true면 지금 새로 묻고,
    /// wait가 false면(메인 스레드의 Mac 키 입력처럼 막히면 안 되는 곳) 지난 결과를 돌려주고 뒤에서 새로 고친다.
    private func cachedQuery(_ line: String, wait: Bool) -> String? {
        cacheLock.lock()
        let cached = queryCache[line]
        let fresh = cached.map { Date().timeIntervalSince($0.at) < 2 } ?? false
        let blocking = !fresh && wait
        let startRefresh = !fresh && !blocking && !refreshing.contains(line)
        if startRefresh { refreshing.insert(line) }
        cacheLock.unlock()
        if fresh { return cached?.reply }
        if blocking { return refresh(line) }
        if startRefresh {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                refresh(line)
                cacheLock.lock(); refreshing.remove(line); cacheLock.unlock()
            }
        }
        return cached?.reply
    }

    @discardableResult
    private func refresh(_ line: String) -> String? {
        guard let reply = try? request(line) else { return nil }
        cacheLock.lock()
        queryCache[line] = (Date(), reply)
        // 백그라운드 갱신에서 버튼·키보드 서비스 이탈을 발견하면 바로 brokenServices에 반영해
        // 다음 Mac 키 입력(wait: false)부터 즉시 도우미 경로로 보낸다.
        if reply == "has no" {
            for id in [Self.mainScreenButtonsID, Self.externalKeyboardID] {
                if line == String(format: "has 0x%llX", id),
                   !(id == Self.externalKeyboardID && keyboardDetached) {
                    brokenServices.insert(id)
                }
            }
        }
        cacheLock.unlock()
        return reply
    }

    private func request(_ line: String, timeout: TimeInterval = 3) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        for attempt in 0..<2 {
            do {
                try startIfNeeded()
                lines.drain()
                guard let input else { throw GestureHubError(String(localized: "HID 도우미 입력이 없습니다")) }
                try input.write(contentsOf: Data((line + "\n").utf8))
                guard let reply = lines.next(timeout: timeout) else { throw GestureHubError(String(localized: "HID 도우미가 답하지 않습니다")) }
                return reply
            } catch {
                // 기기가 재부팅됐거나 도우미가 끝났으면 한 번만 다시 띄운다.
                stopLocked()
                if attempt == 1 { throw error }
            }
        }
        throw GestureHubError(String(localized: "HID 도우미가 답하지 않습니다"))
    }

    /// 도우미를 미리 띄워 두고 서비스 상태를 물어 둔다(처음 누를 때 기다리지 않게).
    func prepare() {
        lock.lock()
        var ready = true
        do { try startIfNeeded() } catch { stopLocked(); ready = false }
        lock.unlock()
        if ready { refreshServiceStatus() }
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopLocked()
    }

    private func stopLocked() {
        try? input?.close()
        input = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
    }

    private var lastStartFailure: Date?

    private func startIfNeeded() throws {
        if let process, process.isRunning, input != nil { return }
        stopLocked()
        // 띄우지 못했으면 잠시 다시 시도하지 않는다(누를 때마다 몇 초씩 기다리지 않게).
        if let failed = lastStartFailure, Date().timeIntervalSince(failed) < 3 {
            throw GestureHubError(String(localized: "HID 도우미를 띄우지 못했습니다"))
        }
        do {
            try launch()
            lastStartFailure = nil
        } catch {
            lastStartFailure = Date()
            throw error
        }
    }

    private func launch() throws {
        guard let helper = SimHelper.path else {
            throw GestureHubError(String(localized: "GestureHubSimHelper를 찾지 못했습니다"))
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Shell.simctl)
        task.arguments = ["spawn", udid, helper, "hidserve"]
        let stdin = Pipe(), stdout = Pipe()
        task.standardInput = stdin
        task.standardOutput = stdout
        task.standardError = FileHandle.nullDevice
        let queue = lines
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                queue.close()
            } else {
                queue.append(data)
            }
        }
        lines.reset()
        // 새로 띄우는 것은 처음이거나 기기가 재부팅된 뒤다. 재부팅하면 망가진 서비스가 돌아오므로 다시 본다.
        cacheLock.lock()
        brokenServices.removeAll()
        queryCache.removeAll()
        cacheLock.unlock()
        try task.run()
        process = task
        input = stdin.fileHandleForWriting
        // 시뮬레이터에서 도우미가 뜨기까지 기다린다(Mac이 바쁘면 몇 초).
        guard let first = lines.next(timeout: 10) else { throw GestureHubError(String(localized: "HID 도우미가 시작되지 않았습니다")) }
        guard first == "ready" else { throw GestureHubError(String(localized: "HID 도우미: \(first)")) }
    }
}

/// 도우미 표준 출력을 줄 단위로 넘겨준다.
private final class LineQueue: @unchecked Sendable {
    private let condition = NSCondition()
    private var buffer = Data()
    private var pending: [String] = []
    private var closed = false

    func reset() {
        condition.lock()
        buffer.removeAll()
        pending.removeAll()
        closed = false
        condition.unlock()
    }

    func drain() {
        condition.lock()
        pending.removeAll()
        condition.unlock()
    }

    func append(_ data: Data) {
        condition.lock()
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            pending.append(line.trimmingCharacters(in: .whitespaces))
        }
        condition.broadcast()
        condition.unlock()
    }

    func close() {
        condition.lock()
        closed = true
        condition.broadcast()
        condition.unlock()
    }

    func next(timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while pending.isEmpty {
            if closed || !condition.wait(until: deadline) { return nil }
        }
        return pending.removeFirst()
    }
}
