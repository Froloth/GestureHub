import Foundation
import CoreGraphics
import GestureCore

/// 하드웨어 버튼 HID 이벤트를 시뮬레이터 안 도우미(`GestureHubSimHelper hidserve`)로 backboardd에 직접 넣는다.
///
/// iOS 27 시뮬레이터의 SimulatorHID는 dtuhidd(DeviceHub가 쓰는 CoreDevice HID)가 켜지면 내장 버튼·키보드 서비스를
/// IOHIDEventSystem에서 뗐다가, 호스트 Indigo 이벤트가 오면 같은 서비스 객체를 다시 붙인다. 이때 늦게 처리된 제거가
/// 다시 붙인 서비스까지 지워서(backboardd 로그 "Service added" 바로 뒤 "Service removed") 기기를 재부팅할 때까지
/// Indigo 버튼이 backboardd에 닿지 않는다. 도우미는 dtuhidd처럼 event-dispatch 권한으로 이벤트를 넣어 이 서비스를 거치지 않는다.
///
/// 도우미를 한 번 띄우는 데 1초 안팎이 걸려, 기기마다 하나를 띄워 두고 표준 입력으로 한 줄씩 보낸다.
///
/// 도우미와 조회 캐시는 한 기기의 컨트롤러가 모두 함께 쓰고, 처음 필요할 때 만든다. 이 객체는 한 컨트롤러의 gate로 그것을
/// 쓰는 창구다. 그 컨트롤러가 닫히면 도우미를 새로 띄우지 않는다(이미 떠 있으면 계속 쓴다).
final class SimHIDDispatcher: @unchecked Sendable {
    private final class Helper: @unchecked Sendable {
        // 도우미가 먼저 끝난 뒤 파이프에 쓰면 SIGPIPE로 앱이 죽는다. 쓰기 오류로 받는다.
        init() { signal(SIGPIPE, SIG_IGN) }

        let lock = NSLock()
        var process: Process?
        var input: FileHandle?
        var lines = LineQueue()
        var didWrite: ((String) -> Void)?
        var lastStartFailure: Date?

        /// 조회 결과 캐시는 도우미 요청과 다른 잠금을 쓴다(도우미를 띄우는 동안 메인 스레드가 기다리지 않게).
        let cacheLock = NSLock()
        var queryCache: [String: (at: Date, reply: String)] = [:]
        var refreshing: Set<String> = []
        /// 빠진 것을 본 서비스(재부팅 전까지 낫지 않는다).
        var brokenServices: Set<UInt64> = []
        /// 하드웨어 키보드를 뗀 상태인지(그동안 키보드 서비스가 없는 건 정상).
        var keyboardDetached = false
    }

    private static let registryLock = NSLock()
    private static var registry: [String: Helper] = [:]

    let udid: String
    private let gate: SpawnGate
    private let helper: Helper

    init(udid: String, gate: SpawnGate) {
        self.udid = udid
        self.gate = gate
        helper = Self.registryLock.withLock {
            if let known = Self.registry[udid] { return known }
            let made = Helper()
            Self.registry[udid] = made
            return made
        }
    }

    /// 이 기기의 도우미 자리가 벌써 만들어졌는지. 만들 때 이 프로세스의 SIGPIPE 처리가 바뀐다.
    static func isKnown(udid: String) -> Bool { registryLock.withLock { registry[udid] != nil } }

    /// SimulatorHID 서비스 식별자(backboardd 레지스트리 ID).
    static let mainScreenButtonsID: UInt64 = 0x0ACE_FADE_0000_0001
    static let externalKeyboardID: UInt64 = 0x0ACE_FADE_0000_0002

    /// 버튼·키를 누르거나(down) 뗀다. sender를 주면 그 서비스에서 온 이벤트로 넣는다(기본은 내장 버튼).
    /// 답이 없는 누름은 이미 도착했을 수 있으므로 다시 보내지 않는다.
    func send(page: UInt32, usage: UInt32, down: Bool, sender: UInt64? = nil) throws {
        var line = String(format: "0x%X 0x%X %d", page, usage, down ? 1 : 0)
        if let sender { line += String(format: " 0x%llX", sender) }
        let reply = try request(line, repeatsUnanswered: !down)
        guard reply == "ok" else { throw GestureHubError(String(localized: "HID 도우미: \(reply)")) }
    }

    /// 그 화면에 손가락들을 넣는다. 좌표는 화면 대비 0~1 비율, mask는 Indigo 디지타이저 이벤트 마스크(엣지 플래그 포함).
    func touch(displayUUID: String, mask: UInt32, touching: Bool, points: [CGPoint]) throws {
        var line = String(format: "touch %@ 0x%X %d %d", displayUUID, mask, touching ? 1 : 0, points.count)
        for p in points { line += String(format: " %.6f %.6f", p.x, p.y) }
        let reply = try request(line, repeatsUnanswered: false)
        guard reply == "ok" else { throw GestureHubError(String(localized: "HID 도우미: \(reply)")) }
    }

    /// 조회 결과를 모두 버린다(하드웨어 키보드를 붙이거나 떼서 서비스가 바뀌었을 때). 다음 조회는 새로 묻는다.
    func invalidateQueries() {
        helper.cacheLock.lock()
        helper.queryCache.removeAll()
        helper.cacheLock.unlock()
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
        helper.cacheLock.lock()
        let alreadyKnown = helper.brokenServices.contains(Self.externalKeyboardID)
        let detached = helper.keyboardDetached
        helper.cacheLock.unlock()
        guard !alreadyKnown, !detached else { return }
        _ = isServiceMissing(Self.externalKeyboardID, wait: false)
        _ = isServiceMissing(Self.mainScreenButtonsID, wait: false)
    }

    /// 도우미가 떠 있으면 가상 키보드 서비스를 뗀다(하드웨어 키보드 연결을 끌 때). 떠 있지 않으면 아무것도 하지 않는다.
    func releaseKeyboard() {
        helper.lock.lock()
        let running = helper.process?.isRunning == true
        helper.lock.unlock()
        if running { _ = try? request("keyboard off") }
    }

    /// 도우미가 떠 있으면 가상 키보드에 눌린 채 남아 있는 일반 키·수정 키(Shift 등)를 모두 뗀다.
    func resetKeyboardKeys() {
        helper.lock.lock()
        let running = helper.process?.isRunning == true
        helper.lock.unlock()
        if running { _ = try? request("keyboard reset") }
    }

    /// 도우미가 명령을 받았지만 기기가 거절했다(다시 보내도 같다).
    struct Rejected: Error { let message: String }

    /// 도우미가 명령을 받은 뒤 시한 안에 답하지 않았다. 기기가 그것을 했는지 알 수 없으므로 다시 보내지 않는다.
    struct Unanswered: LocalizedError {
        let seconds: TimeInterval
        var errorDescription: String? { "unverifiable: the device did not answer within \(Int(seconds.rounded(.up))) s" }
    }

    /// 움직임이 끝난 뒤 SpringBoard의 답을 기다리는 시간(초). 실측으로는 움직임보다 0.6초 안쪽으로 늦다.
    /// 부르는 쪽이 입력 잠금을 잡고 있으므로 길면 안 된다.
    static let hingeAnswer: TimeInterval = 5

    /// 접는 기기의 힌지를 position(0~1)까지 움직이고, SpringBoard가 끝났다고 답할 때까지 기다린다.
    /// 도우미를 띄우지 못하면 일반 오류를, SpringBoard가 거절하면 `Rejected`를, 답이 없으면 `Unanswered`를 던진다.
    func hinge(position: Double, duration: Double) throws {
        let reply = try request(String(format: "hinge %.4f %.3f", position, duration), timeout: duration + Self.hingeAnswer,
                                repeatsUnanswered: false)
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
        helper.cacheLock.lock()
        let known = helper.brokenServices.contains(id)
        let ignore = id == Self.externalKeyboardID && helper.keyboardDetached
        helper.cacheLock.unlock()
        if known { return true }
        guard cachedQuery(String(format: "has 0x%llX", id), wait: wait) == "has no", !ignore else { return false }
        helper.cacheLock.lock()
        let stillAttached = !(id == Self.externalKeyboardID && helper.keyboardDetached)
        if stillAttached { helper.brokenServices.insert(id) }
        helper.cacheLock.unlock()
        return stillAttached
    }

    func setKeyboardDetached(_ detached: Bool) {
        helper.cacheLock.lock()
        helper.keyboardDetached = detached
        helper.cacheLock.unlock()
    }

    /// 그 화면의 내장 터치 서비스가 backboardd에서 빠졌는지. 알 수 없으면 false.
    func isDigitizerMissing(displayUUID: String) -> Bool {
        cachedQuery("digitizer \(displayUUID)", wait: true) == "digitizer no"
    }

    /// 2초 동안 결과를 재사용한다. 2초가 지났을 때 wait가 true면 지금 새로 묻고,
    /// wait가 false면(메인 스레드의 Mac 키 입력처럼 막히면 안 되는 곳) 지난 결과를 돌려주고 뒤에서 새로 고친다.
    private func cachedQuery(_ line: String, wait: Bool) -> String? {
        helper.cacheLock.lock()
        let cached = helper.queryCache[line]
        let fresh = cached.map { Date().timeIntervalSince($0.at) < 2 } ?? false
        let blocking = !fresh && wait
        let startRefresh = !fresh && !blocking && !helper.refreshing.contains(line)
        if startRefresh { helper.refreshing.insert(line) }
        helper.cacheLock.unlock()
        if fresh { return cached?.reply }
        if blocking { return refresh(line) }
        if startRefresh {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                refresh(line)
                helper.cacheLock.lock(); helper.refreshing.remove(line); helper.cacheLock.unlock()
            }
        }
        return cached?.reply
    }

    @discardableResult
    private func refresh(_ line: String) -> String? {
        guard let reply = try? request(line) else { return nil }
        helper.cacheLock.lock()
        helper.queryCache[line] = (Date(), reply)
        // 백그라운드 갱신에서 버튼·키보드 서비스 이탈을 발견하면 바로 brokenServices에 반영해
        // 다음 Mac 키 입력(wait: false)부터 즉시 도우미 경로로 보낸다.
        if reply == "has no" {
            for id in [Self.mainScreenButtonsID, Self.externalKeyboardID] {
                if line == String(format: "has 0x%llX", id),
                   !(id == Self.externalKeyboardID && helper.keyboardDetached) {
                    helper.brokenServices.insert(id)
                }
            }
        }
        helper.cacheLock.unlock()
        return reply
    }

    /// 이벤트를 보내기 전에 도우미를 띄우고 갈 길을 물어 둔다. 도우미가 뜨는 데 몇 초가 걸릴 수 있는데, 이벤트를 보내는
    /// 동안에는 입력 잠금을 잡고 있어 취소를 보지 못한다. 여기서는 잠금 없이 기다리고 취소되면 곧바로 돌아온다.
    func warmUp(digitizer uuid: String? = nil, service id: UInt64? = nil, cancel: CancellationFlag?) {
        guard cancel?.isCancelled != true else { return }
        InputDeadline.limited(10, cancel: cancel) { warmRoute(uuid, id, cancel) }
    }

    private func warmRoute(_ uuid: String?, _ id: UInt64?, _ cancel: CancellationFlag?) {
        let started = { [self] () -> Bool in
            do { try InputDeadline.lock(helper.lock) } catch { return false }
            defer { helper.lock.unlock() }
            do {
                try startIfNeeded(cancel: cancel)
                return true
            } catch {
                stopLocked()
                return false
            }
        }()
        guard started, cancel?.isCancelled != true else { return }
        if let uuid { _ = isDigitizerMissing(displayUUID: uuid) }
        if let id { _ = isServiceMissing(id) }
    }

    /// `repeatsUnanswered`가 false면, 도우미가 살아 있는데 답만 없을 때 같은 명령을 다시 보내지 않고 `Unanswered`를 던진다.
    private func request(_ line: String, timeout: TimeInterval = 3, repeatsUnanswered: Bool = true) throws -> String {
        try InputDeadline.lock(helper.lock)
        defer { helper.lock.unlock() }
        for attempt in 0..<2 {
            var attemptedWrite = false
            do {
                try InputDeadline.active?.check()
                try startIfNeeded(cancel: InputDeadline.active?.cancel)
                helper.lines.drain()
                guard let input = helper.input else { throw GestureHubError(String(localized: "HID 도우미 입력이 없습니다")) }
                try InputDeadline.active?.check()
                attemptedWrite = true
                try input.write(contentsOf: Data((line + "\n").utf8))
                // A cancelled reader must not kill the helper or lose an acknowledged movement.
                helper.didWrite?(line)
                guard let reply = helper.lines.next(timeout: timeout, cancel: nil) else {
                    if !repeatsUnanswered { throw Unanswered(seconds: timeout) }
                    throw GestureHubError(String(localized: "HID 도우미가 답하지 않습니다"))
                }
                return reply
            } catch let unanswered as Unanswered {
                stopLocked()
                throw unanswered
            } catch {
                // 기기가 재부팅됐거나 도우미가 끝났으면 한 번만 다시 띄운다.
                stopLocked()
                if attemptedWrite && !repeatsUnanswered { throw Unanswered(seconds: timeout) }
                try InputDeadline.active?.check()
                if attempt == 1 || !repeatsUnanswered { throw error }
            }
        }
        throw GestureHubError(String(localized: "HID 도우미가 답하지 않습니다"))
    }

    var isRunning: Bool { helper.lock.withLock { helper.process?.isRunning == true } }

    /// 도우미를 미리 띄워 두고 서비스 상태를 물어 둔다(처음 누를 때 기다리지 않게).
    func prepare() {
        helper.lock.lock()
        var ready = true
        do { try startIfNeeded() } catch { stopLocked(); ready = false }
        helper.lock.unlock()
        if ready { refreshServiceStatus() }
    }

    private func stopLocked() {
        try? helper.input?.close()
        helper.input = nil
        if let process = helper.process, process.isRunning {
            if InputDeadline.active != nil { kill(process.processIdentifier, SIGKILL) }
            else { process.terminate() }
        }
        helper.process = nil
    }

    private func startIfNeeded(cancel: CancellationFlag? = nil) throws {
        if let process = helper.process, process.isRunning, helper.input != nil { return }
        stopLocked()
        // 닫힌 컨트롤러가 못 띄운 것은 기기의 고장이 아니므로 lastStartFailure에 남기지 않는다.
        try gate.check()
        // 띄우지 못했으면 잠시 다시 시도하지 않는다(누를 때마다 몇 초씩 기다리지 않게).
        if let failed = helper.lastStartFailure, Date().timeIntervalSince(failed) < 3 {
            throw GestureHubError(String(localized: "HID 도우미를 띄우지 못했습니다"))
        }
        do {
            try launch(cancel: cancel)
            helper.lastStartFailure = nil
        } catch {
            // 취소도 기기의 고장이 아니다.
            if !gate.isClosed, cancel?.isCancelled != true { helper.lastStartFailure = Date() }
            throw error
        }
    }

    private func launch(cancel: CancellationFlag?) throws {
        guard let program = try? SimHelper.resolve(gate: gate) else {
            throw GestureHubError(String(localized: "GestureHubSimHelper를 찾지 못했습니다"))
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        task.arguments = ["simctl", "spawn", udid, program.path, "hidserve"]
        try attach(task, cancel: cancel)
    }

    /// task를 띄워 이 기기의 도우미로 쓴다.
    func attach(_ task: Process, cancel: CancellationFlag? = nil, didWrite: ((String) -> Void)? = nil) throws {
        let stdin = Pipe(), stdout = Pipe()
        task.standardInput = stdin
        task.standardOutput = stdout
        task.standardError = FileHandle.nullDevice
        // EOF and buffered replies from an earlier attachment belong only to that process.
        let queue = LineQueue()
        helper.lines = queue
        helper.didWrite = didWrite
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                queue.close()
            } else {
                queue.append(data)
            }
        }
        // 새로 띄우는 것은 처음이거나 기기가 재부팅된 뒤다. 재부팅하면 망가진 서비스가 돌아오므로 다시 본다.
        helper.cacheLock.lock()
        helper.brokenServices.removeAll()
        helper.queryCache.removeAll()
        helper.cacheLock.unlock()
        do {
            try cancel?.check()
            try gate.start(task)
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            throw error
        }
        helper.process = task
        helper.input = stdin.fileHandleForWriting
        // 시뮬레이터에서 도우미가 뜨기까지 기다린다(Mac이 바쁘면 몇 초).
        guard let first = queue.next(timeout: 10, cancel: cancel ?? InputDeadline.active?.cancel) else {
            throw GestureHubError(String(localized: "HID 도우미가 시작되지 않았습니다"))
        }
        guard first == "ready" else { throw GestureHubError(String(localized: "HID 도우미: \(first)")) }
    }
}

/// 도우미 표준 출력을 줄 단위로 넘겨준다.
private final class LineQueue: @unchecked Sendable {
    private let condition = NSCondition()
    private var buffer = Data()
    private var pending: [String] = []
    private var closed = false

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

    /// 다음 줄. 시한이 지나거나, 도우미가 끝나거나, 취소되면 nil.
    func next(timeout: TimeInterval, cancel flag: CancellationFlag?) -> String? {
        let limit = InputDeadline.active
        guard flag?.isCancelled != true else { return nil }
        let deadline = Date().addingTimeInterval(min(timeout, limit?.remaining ?? timeout))
        condition.lock()
        defer { condition.unlock() }
        while pending.isEmpty {
            if closed || flag?.isCancelled == true || limit?.remaining == 0 || Date() >= deadline { return nil }
            // 취소는 신호를 보내지 않으므로 취소를 볼 수 있을 때만 짧게 끊어 기다린다.
            condition.wait(until: flag == nil && limit == nil ? deadline : min(deadline, Date().addingTimeInterval(0.05)))
        }
        return pending.removeFirst()
    }
}
