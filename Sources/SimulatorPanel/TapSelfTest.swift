import AppKit
import GestureKit

/// `--tap-selftest`: 사람이 누르는 속도로 한 손가락 클릭을 여러 번 보내, 탭이 빠짐없이 앱까지 가는지 센다.
/// 화면 안쪽과 가장자리 띠(시스템 엣지 제스처로 보낼 수 있는 곳)를 모두 누른다.
/// 실제 마우스 입력은 쓰지 않고, 보이지 않는 창의 화면 뷰에 가짜 이벤트를 넣는다. 판정은 GestureLab 로그로 한다.
@MainActor
final class TapSelfTest {
    private let model: AppModel
    private let window: NSWindow
    private let view: ScreenNSView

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

    /// 요청됐으면 시험을 돌리고 true를 돌려준다.
    static func runIfRequested(model: AppModel) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--tap-selftest") else { return false }
        let rounds = args.firstIndex(of: "--tap-rounds").flatMap { i in i + 1 < args.count ? Int(args[i + 1]) : nil } ?? 2
        Task { @MainActor in
            for _ in 0..<50 where model.controller == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard model.controller != nil else {
                print("TAP-SELFTEST 연결된 기기가 없습니다")
                exit(2)
            }
            let ok = await TapSelfTest(model: model).run(rounds: rounds)
            exit(ok ? 0 : 1)
        }
        return true
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private func event(_ type: NSEvent.EventType, _ fb: NPoint) -> NSEvent {
        let location = view.convert(view.mapping.viewPoint(framebuffer: fb), to: nil)
        return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// 사람이 트랙패드·마우스로 누르는 시간(약 70~140ms)으로 한 번 클릭한다.
    private func click(_ fb: NPoint, hold: Double) async {
        view.mouseDown(with: event(.leftMouseDown, fb))
        await pause(hold)
        view.mouseUp(with: event(.leftMouseUp, fb))
    }

    /// 화면 뷰에 스크롤 이벤트를 넣는다. phase: 0 단계 없음(마우스 휠), 1 시작, 2 변화, 4 끝(트랙패드).
    /// 단계 있는 스크롤은 픽셀 단위 연속 델타, 마우스 휠은 줄 단위다.
    private func scroll(_ fb: NPoint, dy: Double, phase: Int64) {
        // 창에 붙지 않은 이벤트는 화면 좌표를 그대로 창 좌표로 쓴다. 그래서 창 안 좌표를 화면 좌표 자리에 넣는다.
        let inWindow = view.convert(view.mapping.viewPoint(framebuffer: fb), to: nil)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: phase == 0 ? .line : .pixel, wheelCount: 1,
                               wheel1: Int32(dy), wheel2: 0, wheel3: 0) else { return }
        cg.location = CGPoint(x: inWindow.x, y: primaryHeight - inWindow.y)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: phase == 0 ? 0 : 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        guard let event = NSEvent(cgEvent: cg) else { return }
        view.scrollWheel(with: event)
    }

    private static func count(_ events: [[String: Any]], _ kind: String) -> Int {
        events.filter { ($0["kind"] as? String) == kind }.count
    }

    func run(rounds: Int) async -> Bool {
        guard let udid = model.selectedUDID, let log = try? GestureLabLog(udid: udid) else {
            print("TAP-SELFTEST GestureLab이 설치되어 있지 않습니다")
            return false
        }
        if !ProcessInfo.processInfo.arguments.contains("--no-relaunch") {
            // Duo처럼 앱이 늦게 뜨는 기기가 있어, 시작 기록이 실제로 남을 때까지 최대 20초 기다린 뒤 화면이 자리 잡게 1.5초 더 쉰다.
            let before = log.size
            await Task.detached { log.relaunchAndWait(udid: udid) }.value
            for _ in 0..<200 where !log.events(since: before).contains(where: { ($0["kind"] as? String) == "launch" }) {
                await pause(0.1)
            }
            await pause(1.5)
        }
        model.pointerMode = .touch
        model.clearPins()
        model.directFingers = 1
        let current = model.controller?.displays.first(where: \.isCurrent)
        print("TAP-SELFTEST 기기 \(model.controller?.name ?? "-") · 화면 \(current?.name ?? "-") · 회전 \(model.displayRotation)° · 터치 대상 0x\(String(model.controller?.session.touchTarget() ?? 0, radix: 16)) · 로그 크기 \(log.size)")

        // 안쪽 격자 12곳과 가장자리 띠 8곳. 같은 자리를 이어 누르면 두 번 탭으로 합쳐지므로 자리를 바꿔 가며 누른다.
        var inner: [NPoint] = []
        for y in [0.3, 0.45, 0.6, 0.75] { for x in [0.25, 0.5, 0.75] { inner.append(NPoint(x, y)) } }
        // 가장자리 점은 보이는 화면 기준(왼쪽·오른쪽·아래)으로 정한다. 위쪽은 상태 막대라 실제 기기에서도 앱이 탭을 받지 않는다.
        let edge = [NPoint(0.012, 0.45), NPoint(0.988, 0.55), NPoint(0.012, 0.7), NPoint(0.988, 0.4),
                    NPoint(0.35, 0.985), NPoint(0.65, 0.985), NPoint(0.5, 0.985), NPoint(0.2, 0.985)]
            .map { view.mapping.toFramebuffer(display: $0) }

        var lines: [String] = []
        var failures = 0
        func measure(_ name: String, _ points: [NPoint]) async {
            var delivered = 0, recognized = 0, total = 0
            var missed: [String] = []
            for round in 0..<rounds {
                for (i, p) in points.enumerated() {
                    let offset = log.size
                    let hold = [0.07, 0.1, 0.14][(i + round) % 3]
                    await click(p, hold: hold)
                    // 한 번 탭이 두 번 탭 인식기를 기다렸다가 확정되는 시간까지 본다.
                    await pause(0.55)
                    let events = log.events(since: offset)
                    total += 1
                    let ended = Self.count(events, "touchesEnded") > 0
                    let tapped = events.contains { ($0["kind"] as? String) == "tap" && ($0["fingers"] as? Int) == 1 }
                    if ended { delivered += 1 }
                    if tapped { recognized += 1 }
                    if !tapped {
                        let seen = events.map(GestureLabLog.describe).joined(separator: " | ")
                        missed.append(String(format: "(%.3f, %.3f) %.0fms: %@", p.x, p.y, hold * 1000, seen.isEmpty ? "아무것도 안 옴" : seen))
                    }
                }
            }
            let ok = recognized == total
            if !ok { failures += 1 }
            let line = "\(ok ? "PASS" : "FAIL")  \(name): 앱에 닿음 \(delivered)/\(total), 탭 인식 \(recognized)/\(total)"
            lines.append(line)
            print("TAP-SELFTEST \(line)")
            for m in missed.prefix(8) { print("TAP-SELFTEST   놓침 \(m)") }
        }

        let scrollOnly = ProcessInfo.processInfo.arguments.contains("--scroll-only")
        if !scrollOnly {
            await measure("화면 안쪽 클릭", inner)
            await measure("가장자리 띠 클릭", edge)
        }

        // 가장자리에서 안쪽으로 끌면 여전히 시스템 엣지 제스처여야 한다(GestureLab의 화면 가장자리 팬).
        // 점은 보이는 화면 기준으로 정하고 프레임버퍼 좌표로 바꾼다(Duo 안쪽 화면처럼 UI가 돌아간 화면 대비).
        for (name, shownFrom, shownTo, edgeName) in scrollOnly ? [] : [("오른쪽 가장자리에서 끌기", NPoint(0.99, 0.5), NPoint(0.7, 0.5), "right"),
                                                     ("왼쪽 가장자리에서 끌기", NPoint(0.01, 0.5), NPoint(0.3, 0.5), "left")] {
            let from = view.mapping.toFramebuffer(display: shownFrom), to = view.mapping.toFramebuffer(display: shownTo)
            let offset = log.size
            view.mouseDown(with: event(.leftMouseDown, from))
            await pause(0.03)
            for i in 1...20 {
                view.mouseDragged(with: event(.leftMouseDragged, from.lerp(to: to, Double(i) / 20)))
                await pause(0.017)
            }
            view.mouseUp(with: event(.leftMouseUp, to))
            await pause(0.8)
            let events = log.events(since: offset)
            let ok = events.contains { ($0["kind"] as? String) == "edgePan" && ($0["edge"] as? String) == edgeName }
            if !ok { failures += 1 }
            let seen = events.map(GestureLabLog.describe).joined(separator: " | ")
            let line = "\(ok ? "PASS" : "FAIL")  \(name) → 엣지 제스처\(ok ? "" : "  (관찰: \(seen))")"
            lines.append(line)
            print("TAP-SELFTEST \(line)")
        }

        // 트랙패드 두 손가락 스크롤(단계 있음)과 마우스 휠(단계 없음). 화면 뷰는 둘 다 한 손가락 끌기로 바꿔 보낸다.
        // 기기 앱에서 팬이 같은 방향으로 끝나야 통과(손가락 방향 = 스크롤 델타 방향).
        let scrollCases: [(String, NPoint, Double, Bool)] = [
            ("트랙패드 스크롤 아래로", NPoint(0.5, 0.35), 15, true),
            ("트랙패드 스크롤 위로", NPoint(0.5, 0.65), -15, true),
            ("마우스 휠 아래로 3칸", NPoint(0.5, 0.35), 3, false),
            ("마우스 휠 위로 1칸", NPoint(0.5, 0.65), -8, false),
        ]
        for (name, shown, step, phased) in scrollCases {
            let at = view.mapping.toFramebuffer(display: shown)
            let offset = log.size
            if phased {
                scroll(at, dy: 0, phase: 1)
                for _ in 0..<12 {
                    await pause(0.016)
                    scroll(at, dy: step, phase: 2)
                }
                await pause(0.016)
                scroll(at, dy: 0, phase: 4)
            } else {
                // 휠 칸 수: 3칸이면 30ms 간격으로 3번, 1칸이면 1번.
                let ticks = abs(step) < 5 ? 3 : 1
                for i in 0..<ticks {
                    if i > 0 { await pause(0.03) }
                    scroll(at, dy: step, phase: 0)
                }
            }
            await pause(0.8)
            let events = log.events(since: offset)
            let pans = events.filter { ($0["kind"] as? String) == "pan" }
            let moved = pans.compactMap { $0["dy"] as? Double }.reduce(0, +)
            let ok = !pans.isEmpty && moved * step > 0 && abs(moved) > 0.02
            if !ok { failures += 1 }
            let seen = events.map(GestureLabLog.describe).joined(separator: " | ")
            let line = String(format: "%@  %@ → 팬 dy %.3f%@", ok ? "PASS" : "FAIL", name, moved, ok ? "" : "  (관찰: \(seen.isEmpty ? "아무것도 안 옴" : seen))")
            lines.append(line)
            print("TAP-SELFTEST \(line)")
        }

        print("TAP-SELFTEST 결과: \(lines.count - failures)/\(lines.count) 통과")
        return failures == 0
    }
}
