import AppKit
import GestureKit

/// `--ui-selftest`로 실행하면, 화면에 보이지 않는 창에 화면 뷰를 하나 만들고
/// 조합키가 들어간 가짜 마우스·키 이벤트를 넣어 직접 조작 규칙(손가락 고정, ⌥ 핀치, ⌘ 추가 손가락 등)을 검증한다.
/// 실제 마우스·키보드 입력은 쓰지 않는다. 판정은 시뮬레이터 안 GestureLab 로그로 한다.
@MainActor
final class InteractionSelfTest {
    private let model: AppModel
    private let window: NSWindow
    private let view: ScreenNSView
    private var lines: [String] = []
    private var failures = 0

    init(model: AppModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 1000),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        view = ScreenNSView(frame: NSRect(x: 0, y: 0, width: 900, height: 1000))
        window.contentView = view
        view.model = model
        view.attach(model.controller)
        view.layoutSubtreeIfNeeded()
        view.updateGeometry()
    }

    static func runIfRequested(model: AppModel) {
        // Vision Pro 조작 검사(--vision-ui-selftest)는 VisionUISelfTest가 맡는다.
        if VisionUISelfTest.runIfRequested(model: model) { return }
        if TapSelfTest.runIfRequested(model: model) { return }
        if WindowClickSelfTest.runIfRequested(model: model) { return }
        if ToolbarSelfTest.runIfRequested(model: model) { return }
        if LocalizationSnapshot.runIfRequested(model: model) { return }
        guard ProcessInfo.processInfo.arguments.contains("--ui-selftest") else { return }
        Task { @MainActor in
            // 기기 연결을 기다린다.
            for _ in 0..<50 where model.controller == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard model.controller != nil else {
                print("UI-SELFTEST 연결된 기기가 없습니다")
                exit(2)
            }
            let test = InteractionSelfTest(model: model)
            let ok = await test.run()
            exit(ok ? 0 : 1)
        }
    }

    // MARK: 이벤트 만들기

    private func point(_ fb: NPoint) -> NSPoint {
        view.convert(view.mapping.viewPoint(framebuffer: fb), to: nil)
    }

    private func mouse(_ type: NSEvent.EventType, _ fb: NPoint, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point(fb), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private func click(_ fb: NPoint, _ flags: NSEvent.ModifierFlags = []) async {
        view.mouseDown(with: mouse(.leftMouseDown, fb, flags))
        await pause(0.05)
        view.mouseUp(with: mouse(.leftMouseUp, fb, flags))
        await pause(0.05)
    }

    private func drag(from a: NPoint, to b: NPoint, _ flags: NSEvent.ModifierFlags = [], steps: Int = 20) async {
        view.mouseDown(with: mouse(.leftMouseDown, a, flags))
        await pause(0.03)
        for i in 1...steps {
            view.mouseDragged(with: mouse(.leftMouseDragged, a.lerp(to: b, Double(i) / Double(steps)), flags))
            await pause(0.017)
        }
        await pause(0.05)
        view.mouseUp(with: mouse(.leftMouseUp, b, flags))
        await pause(0.05)
    }

    private func key(_ keyCode: UInt16, _ chars: String) {
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil, characters: chars,
                                    charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode)!
        let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber, context: nil, characters: chars,
                                  charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode)!
        view.keyDown(with: down)
        view.keyUp(with: up)
    }

    private func waitFor(_ log: GestureLabLog, since offset: Int, seconds: Double = 4, _ predicate: ([String: Any]) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if log.events(since: offset).contains(where: predicate) { return true }
            await pause(0.2)
        }
        return false
    }

    /// GestureLab이 마지막으로 알린 입력 언어(예: ko-KR).
    private func lastInputMode(_ log: GestureLabLog) -> String? {
        log.events(since: 0).last { ($0["kind"] as? String) == "inputMode" }?["language"] as? String
    }

    private func lastText(_ log: GestureLabLog, since offset: Int) -> String {
        log.events(since: offset).last { ($0["kind"] as? String) == "text" }?["value"] as? String ?? ""
    }

    private func runKeyboardChecks(udid: String, log: GestureLabLog) async {
        _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "terminate", udid, LabSuite.bundleID])
        _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, LabSuite.bundleID, "-focusText"])
        await pause(2.5)
        model.refreshKeyboards()
        await pause(1.5)
        func kind(_ k: String) -> ([String: Any]) -> Bool { { ($0["kind"] as? String) == k } }

        var offset = log.size
        model.setHardwareKeyboard(false)
        check("화면 키보드로 입력 → 화면 키보드가 뜸", await waitFor(log, since: offset, kind("keyboardShown")))
        offset = log.size
        model.setHardwareKeyboard(true)
        check("Mac 키보드로 입력 → 화면 키보드가 숨음", await waitFor(log, since: offset, kind("keyboardHidden")))
        offset = log.size
        model.toggleSoftwareKeyboard()
        check("화면 키보드 보이기(⌘K)", await waitFor(log, since: offset, kind("keyboardShown")))
        offset = log.size
        model.toggleSoftwareKeyboard()
        check("화면 키보드 숨기기(⌘K)", await waitFor(log, since: offset, kind("keyboardHidden")))

        guard let en = model.deviceKeyboards.first(where: { $0.language == "en" }),
              let ko = model.deviceKeyboards.first(where: { $0.language == "ko" }) else {
            check("기기에 영어·한국어 키보드가 있음", false, model.deviceKeyboards.map(\.mode).joined(separator: ","))
            return
        }
        offset = log.size
        model.setInputLanguage(en)
        while model.keyboardBusy { await pause(0.2) }
        // 앱(GestureLab)이 실제로 받은 입력 언어로 확인한다.
        let enApplied = await waitFor(log, since: offset) { ($0["kind"] as? String) == "inputMode" && ($0["language"] as? String)?.hasPrefix("en") == true }
        check("입력 언어 → 영어", enApplied || lastInputMode(log)?.hasPrefix("en") == true, lastInputMode(log) ?? "-")
        offset = log.size
        key(0, "a")
        check("Mac 키 a 전달 → a", await waitFor(log, since: offset) { ($0["value"] as? String)?.hasSuffix("a") == true }, lastText(log, since: offset))

        offset = log.size
        model.setInputLanguage(ko)
        while model.keyboardBusy { await pause(0.2) }
        let koApplied = await waitFor(log, since: offset) { ($0["kind"] as? String) == "inputMode" && ($0["language"] as? String)?.hasPrefix("ko") == true }
        check("입력 언어 → 한국어", koApplied || lastInputMode(log)?.hasPrefix("ko") == true, lastInputMode(log) ?? "-")
        offset = log.size
        key(15, "r"); await pause(0.1); key(40, "k")
        check("Mac 키 r k 전달 → 가", await waitFor(log, since: offset) { ($0["value"] as? String)?.hasSuffix("가") == true }, lastText(log, since: offset))

        offset = log.size
        model.run(.text(" Hi 안녕"))
        let typed = await waitFor(log, since: offset, seconds: 20) { ($0["value"] as? String)?.hasSuffix(" Hi 안녕") == true }
        while model.isRunning { await pause(0.2) }
        check("텍스트 보내기 \" Hi 안녕\"(언어 자동 전환)", typed, lastText(log, since: offset))
        // 되돌리기는 끝에 보내고 기다리지 않으므로 반영될 때까지 잠깐 본다.
        _ = await waitFor(log, since: offset) { ($0["kind"] as? String) == "inputMode" && ($0["language"] as? String)?.hasPrefix("ko") == true }
        check("텍스트 보낸 뒤 원래 입력 언어(한국어)로 복귀", lastInputMode(log)?.hasPrefix("ko") == true, lastInputMode(log) ?? "-")
    }

    private func pressEscape() {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                     charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        view.keyDown(with: event)
    }

    // MARK: 판정

    private func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        if !condition { failures += 1 }
        let line = "\(condition ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")"
        lines.append(line)
        print("UI-SELFTEST \(line)")
    }

    private func expectLab(_ name: String, log: GestureLabLog, since offset: Int, _ expectations: [LabExpectation]) async {
        await pause(0.7)
        let events = log.events(since: offset)
        let missing = expectations.filter { e in !events.contains(where: e.matches) }
        let observed = events.map(GestureLabLog.describe).filter { !$0.hasPrefix("touchesBegan") }.joined(separator: " | ")
        check(name, missing.isEmpty, missing.isEmpty ? "" : "없음: \(missing.map(\.description).joined(separator: ", ")) / 관찰: \(observed)")
    }

    // MARK: 시나리오

    func run() async -> Bool {
        guard let udid = model.selectedUDID, let log = try? GestureLabLog(udid: udid) else {
            print("UI-SELFTEST GestureLab이 설치되어 있지 않습니다")
            return false
        }
        await Task.detached { log.relaunchAndWait(udid: udid) }.value
        model.pointerMode = .touch
        model.clearPins()
        model.directFingers = 1

        let a = NPoint(0.35, 0.55), b = NPoint(0.5, 0.5), c = NPoint(0.65, 0.55)

        // 1. ⇧클릭으로 손가락 3개 고정
        await click(a, .shift); await click(b, .shift); await click(c, .shift)
        check("⇧클릭 3번 → 고정 손가락 3개", model.pins.count == 3, "pins=\(model.pins.count)")

        // 2. 드래그하면 고정 손가락 3개가 함께 이동
        var offset = log.size
        await drag(from: NPoint(0.5, 0.7), to: NPoint(0.5, 0.4))
        await expectLab("드래그 → 3손가락 팬", log: log, since: offset, [LabExpectation(kind: "pan", maxTouches: 3), .touches(3)])
        check("드래그 뒤에도 고정 손가락 유지", model.pins.count == 3)

        // 3. ⌥드래그: 중심 기준 핀치(바깥으로 → 벌어짐)
        offset = log.size
        await drag(from: NPoint(0.55, 0.55), to: NPoint(0.85, 0.7), .option)
        await expectLab("⌥드래그 → 고정 손가락 핀치(벌리기)", log: log, since: offset,
                        [LabExpectation(kind: "touchesEnded", simultaneous: 3, spreadAbove: 1.8)])

        // 4. ⌘드래그: 고정 3개 + 커서 1개 = 동시 4손가락
        offset = log.size
        await drag(from: NPoint(0.5, 0.8), to: NPoint(0.8, 0.8), .command)
        await expectLab("⌘드래그 → 고정 3 + 커서 1 = 4손가락", log: log, since: offset, [.touches(4)])

        // 5. 클릭만 하면 고정 손가락 수만큼 탭
        offset = log.size
        await click(NPoint(0.5, 0.8))
        await expectLab("클릭 → 3손가락 탭", log: log, since: offset, [LabExpectation(kind: "tap", fingers: 3, taps: 1)])

        // 6. 고정 손가락을 ⇧클릭하면 빠진다
        await click(b, .shift)
        check("고정 손가락 ⇧클릭 → 빼기", model.pins.count == 2, "pins=\(model.pins.count)")

        // 7. ⇧드래그로 고정 손가락 옮기기
        let before = model.pins.first ?? a
        await drag(from: before, to: NPoint(0.3, 0.35), .shift, steps: 8)
        let moved = model.pins.first.map { abs($0.x - 0.3) < 0.02 && abs($0.y - 0.35) < 0.02 } ?? false
        check("⇧드래그 → 고정 손가락 옮기기", moved, model.pins.first.map { "\($0)" } ?? "-")

        // 8. Esc로 모두 지우기
        pressEscape()
        check("Esc → 고정 손가락 모두 지우기", model.pins.isEmpty, "pins=\(model.pins.count)")

        // 9. 고정 손가락이 없을 때 ⌥드래그: 화면 중심 기준 2손가락 핀치
        offset = log.size
        await drag(from: NPoint(0.58, 0.55), to: NPoint(0.85, 0.7), .option)
        await expectLab("⌥드래그(고정 없음) → 2손가락 핀치", log: log, since: offset,
                        [LabExpectation(kind: "pinch", scaleAbove: 1.5), .touches(2)])

        // 10. ⌥⇧드래그: 2손가락 평행 이동
        offset = log.size
        await drag(from: NPoint(0.5, 0.75), to: NPoint(0.5, 0.45), [.option, .shift])
        await expectLab("⌥⇧드래그 → 2손가락 팬", log: log, since: offset, [LabExpectation(kind: "pan", maxTouches: 2)])

        // 11. 손가락 수 4로 드래그
        model.directFingers = 4
        offset = log.size
        await drag(from: NPoint(0.5, 0.75), to: NPoint(0.5, 0.45))
        await expectLab("손가락 4개 설정 후 드래그 → 4손가락 팬", log: log, since: offset, [LabExpectation(kind: "pan", maxTouches: 4)])
        model.directFingers = 1

        // 12. 손가락 배치 도구: 클릭으로 놓고, 다시 클릭하면 빠짐
        model.pointerMode = .pin
        await click(a); await click(c)
        check("배치 도구 클릭 2번 → 2개", model.pins.count == 2, "pins=\(model.pins.count)")
        await click(c)
        check("배치 도구로 놓인 손가락 클릭 → 빼기", model.pins.count == 1, "pins=\(model.pins.count)")
        model.pointerMode = .touch
        model.clearPins()

        // 13. 에이전트가 기기를 빌리면 화면 조작이 막히고, 가져오면 다시 된다.
        if let udid = model.selectedUDID {
            await pause(21) // 사람 임대가 풀리기를 기다린다(조작이 20초 멈추면 풀림).
            model.refreshLeasesNow()
            let agent = try? LeaseStore.shared.acquire(.init(udid: udid, owner: "selftest-agent", purpose: "UI 자체 시험", ttl: 60))
            check("사람이 멈춘 뒤 에이전트가 기기를 빌림", agent != nil)
            model.refreshLeasesNow()
            check("에이전트 사용 중 표시", model.agentLease?.owner == "selftest-agent")
            offset = log.size
            await click(NPoint(0.5, 0.8))
            await pause(0.5)
            let blocked = !log.events(since: offset).contains { ($0["kind"] as? String) == "tap" }
            check("에이전트 사용 중 클릭 → 기기로 보내지 않음", blocked)
            model.takeOver()
            check("가져오기 → 에이전트 임대 해제", LeaseStore.shared.lease(for: udid)?.owner == AppModel.humanOwner)
            offset = log.size
            await click(NPoint(0.5, 0.8))
            await expectLab("가져온 뒤 클릭 → 탭", log: log, since: offset, [LabExpectation(kind: "tap", fingers: 1, taps: 1)])
            if let agent { _ = try? LeaseStore.shared.release(token: agent.token) }
        }

        // 14. 키보드: 입력 방식, 화면 키보드 토글, 입력 언어, Mac 키 전달, 텍스트 보내기
        if let udid = model.selectedUDID {
            await runKeyboardChecks(udid: udid, log: log)
        }

        let passed = lines.count - failures
        print("UI-SELFTEST 결과: \(passed)/\(lines.count) 통과")
        return failures == 0
    }
}
