import AppKit
import GestureKit

/// `--vision-ui-selftest`로 실행하면 화면에 보이지 않는 창에 화면 뷰를 만들고 가짜 마우스 이벤트로
/// Vision Pro 조작 규칙(클릭 = 보고 집기, 드래그 = 집어서 끌기, ⌥ = 양손 핀치, ⌘ = 시점 궤도 회전)을 검사한다.
/// 실제 마우스·키보드 입력은 쓰지 않는다. 각 단계 뒤 스크린샷을 GESTUREHUB_VISION_OUT 폴더에 남긴다.
///   GESTUREHUB_VISION_TAP="x,y"            클릭할 곳(프레임버퍼 비율, 기본 0.5,0.5)
///   GESTUREHUB_VISION_DRAG="x1,y1,x2,y2"   끌 곳(기본 0.55,0.7,0.55,0.45)
@MainActor
final class VisionUISelfTest {
    private let model: AppModel
    private let window: NSWindow
    private let view: ScreenNSView
    private var failures = 0
    private let outDir: URL?

    init(model: AppModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1200, height: 700),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        view = ScreenNSView(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        window.contentView = view
        view.model = model
        view.attach(model.controller)
        view.layoutSubtreeIfNeeded()
        view.updateGeometry()
        outDir = ProcessInfo.processInfo.environment["GESTUREHUB_VISION_OUT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// 요청됐으면 실행을 예약하고 true.
    static func runIfRequested(model: AppModel) -> Bool {
        guard ProcessInfo.processInfo.arguments.contains("--vision-ui-selftest") else { return false }
        Task { @MainActor in
            for _ in 0..<80 where model.controller == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard model.controller != nil, model.family == .vision else {
                print("VISION-UI-SELFTEST Vision Pro 기기가 연결되지 않았습니다")
                exit(2)
            }
            let test = VisionUISelfTest(model: model)
            let ok = await test.run()
            exit(ok ? 0 : 1)
        }
        return true
    }

    private static func numbers(_ key: String, _ fallback: [Double]) -> [Double] {
        guard let raw = ProcessInfo.processInfo.environment[key] else { return fallback }
        let values = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return values.count == fallback.count ? values : fallback
    }

    private func point(_ fb: NPoint) -> NSPoint {
        view.convert(view.mapping.viewPoint(framebuffer: fb), to: nil)
    }

    private func mouse(_ type: NSEvent.EventType, _ fb: NPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point(fb), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private func hover(_ fb: NPoint) {
        view.mouseMoved(with: mouse(.mouseMoved, fb))
    }

    private func drag(from a: NPoint, to b: NPoint, _ flags: NSEvent.ModifierFlags = [], steps: Int = 30, hold: Double = 0.4) async {
        view.mouseDown(with: mouse(.leftMouseDown, a, flags))
        await pause(hold)
        for i in 1...steps {
            view.mouseDragged(with: mouse(.leftMouseDragged, a.lerp(to: b, Double(i) / Double(steps)), flags))
            await pause(0.02)
        }
        await pause(0.15)
        view.mouseUp(with: mouse(.leftMouseUp, b, flags))
        await pause(0.3)
    }

    private func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        print("VISION-UI-SELFTEST \(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
    }

    private func snapshot(_ name: String) {
        guard let outDir, let controller = model.controller else { return }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let url = outDir.appendingPathComponent("\(name).png")
        do {
            try controller.screenshotPNG().write(to: url)
            print("VISION-UI-SELFTEST 스크린샷 \(url.path)")
        } catch {
            print("VISION-UI-SELFTEST 스크린샷 실패 \(error.localizedDescription)")
        }
    }

    /// 마지막으로 보낸 Vision 메시지의 대상과 오른손 핀치 값.
    private func lastMessage() -> (target: UInt32, pinchRight: UInt8)? {
        guard let data = model.controller?.session.lastVisionMessage, data.count >= 0x42 else { return nil }
        let bytes = [UInt8](data)
        let target = UInt32(bytes[0x30]) | UInt32(bytes[0x31]) << 8 | UInt32(bytes[0x32]) << 16 | UInt32(bytes[0x33]) << 24
        return (target, bytes[0x3F])
    }

    func run() async -> Bool {
        model.pointerMode = .touch
        check("Vision 입력 사용 가능", model.supportsVisionInput)

        model.visionResetCamera()
        await pause(1.5)
        check("시점 처음으로", model.visionCamera == .initial, model.visionCamera.summary)
        snapshot("ui0-start")

        let tap = Self.numbers("GESTUREHUB_VISION_TAP", [0.5, 0.5])
        let tapPoint = NPoint(tap[0], tap[1])
        // 마우스를 올려 시선을 먼저 옮긴다(실제 사용처럼).
        hover(tapPoint)
        await pause(0.5)
        view.mouseDown(with: mouse(.leftMouseDown, tapPoint))
        await pause(0.5)
        check("클릭 중 오른손 핀치", lastMessage().map { $0.target == 302 && $0.pinchRight == 1 } ?? false,
              lastMessage().map { "대상 \($0.target), 핀치 \($0.pinchRight)" } ?? "메시지 없음")
        view.mouseUp(with: mouse(.leftMouseUp, tapPoint))
        await pause(0.4)
        check("클릭 뒤 핀치 놓음", lastMessage().map { $0.target == 302 && $0.pinchRight == 0 } ?? false)
        await pause(2)
        snapshot("ui1-tap")

        let d = Self.numbers("GESTUREHUB_VISION_DRAG", [0.55, 0.7, 0.55, 0.45])
        await drag(from: NPoint(d[0], d[1]), to: NPoint(d[2], d[3]))
        check("드래그 뒤 핀치 놓음", lastMessage().map { $0.pinchRight == 0 } ?? false)
        await pause(1.5)
        snapshot("ui2-drag")

        let before = model.visionCamera
        await drag(from: NPoint(0.4, 0.5), to: NPoint(0.6, 0.5), .command, hold: 0.05)
        await pause(1.0)
        let after = model.visionCamera
        check("⌘ 드래그 → 시점 궤도 회전", abs(after.yaw - before.yaw) > 5, after.summary)
        snapshot("ui3-orbit")

        model.visionResetCamera()
        await pause(1.0)
        check("시점 되돌림", model.visionCamera == .initial)
        snapshot("ui4-reset")

        print("VISION-UI-SELFTEST 결과: \(failures == 0 ? "통과" : "실패 \(failures)개")")
        return failures == 0
    }
}
