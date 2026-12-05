import AppKit
import GestureKit

/// `--window-click-selftest`: 실제 앱 창(SwiftUI 전체 화면 구성)에 클릭 이벤트를 창 경로(`NSWindow.sendEvent`)로 넣어,
/// 사람이 누른 클릭처럼 히트 테스트를 거쳐 화면 뷰까지 가고 기기 앱에서 탭이 되는지 본다.
/// `--tap-selftest`는 화면 뷰에 이벤트를 직접 넣어 창 위에 덮인 뷰나 히트 테스트 문제를 잡지 못한다.
/// 실제 마우스는 쓰지 않는다. 창은 화면 밖으로 옮긴다.
@MainActor
enum WindowClickSelfTest {
    static func runIfRequested(model: AppModel) -> Bool {
        guard ProcessInfo.processInfo.arguments.contains("--window-click-selftest") else { return false }
        Task { @MainActor in
            for _ in 0..<80 where model.controller == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard model.controller != nil, let udid = model.selectedUDID else {
                print("WINDOW-CLICK 연결된 기기가 없습니다")
                exit(2)
            }
            try? await Task.sleep(for: .seconds(1.5))
            // 시험용: 다른 프로세스가 같은 기기에 붙은 뒤에도 이 앱의 연결이 살아 있는지 보려고 기다린다.
            if let wait = ProcessInfo.processInfo.environment["GESTUREHUB_CLICK_DELAY"].flatMap(Double.init) {
                print("WINDOW-CLICK 연결됨, \(wait)초 기다림")
                try? await Task.sleep(for: .seconds(wait))
            }
            guard let window = NSApp.windows.first(where: { findScreenView(in: $0.contentView) != nil }),
                  let screen = findScreenView(in: window.contentView) else {
                print("WINDOW-CLICK 화면 뷰가 있는 창을 찾지 못했습니다")
                exit(2)
            }
            window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            try? await Task.sleep(for: .milliseconds(300))
            screen.layoutSubtreeIfNeeded()
            let ok = await run(model: model, udid: udid, window: window, screen: screen)
            exit(ok ? 0 : 1)
        }
        return true
    }

    private static func findScreenView(in view: NSView?) -> ScreenNSView? {
        guard let view else { return nil }
        if let screen = view as? ScreenNSView { return screen }
        for sub in view.subviews { if let found = findScreenView(in: sub) { return found } }
        return nil
    }

    private static func run(model: AppModel, udid: String, window: NSWindow, screen: ScreenNSView) async -> Bool {
        guard let log = try? GestureLabLog(udid: udid) else {
            print("WINDOW-CLICK GestureLab이 설치되어 있지 않습니다")
            return false
        }
        print("WINDOW-CLICK 상태: 모드 \(model.pointerMode) · 실행 중 \(model.isRunning) · 손가락 \(model.directFingers) · 고정 \(model.pins.count)")
        var failures = 0
        let points = [NPoint(0.3, 0.3), NPoint(0.7, 0.45), NPoint(0.3, 0.6), NPoint(0.7, 0.75)]
        for (i, shown) in points.enumerated() {
            let fb = screen.mapping.toFramebuffer(display: shown)
            let inWindow = screen.convert(screen.mapping.viewPoint(framebuffer: fb), to: nil)
            let hit = window.contentView?.superview?.hitTest(inWindow) ?? window.contentView?.hitTest(inWindow)
            let hitName = hit.map { String(describing: type(of: $0)) } ?? "없음"
            let offset = log.size
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: i, clickCount: 1, pressure: 1)!
            }
            window.sendEvent(event(.leftMouseDown))
            try? await Task.sleep(for: .milliseconds(90))
            window.sendEvent(event(.leftMouseUp))
            try? await Task.sleep(for: .milliseconds(700))
            let events = log.events(since: offset)
            let tapped = events.contains { ($0["kind"] as? String) == "tap" }
            if !tapped { failures += 1 }
            let seen = events.map(GestureLabLog.describe).joined(separator: " | ")
            print(String(format: "WINDOW-CLICK %@ (%.2f, %.2f) 받은 뷰 %@ → %@", tapped ? "PASS" : "FAIL", shown.x, shown.y, hitName,
                         seen.isEmpty ? "아무것도 안 옴" : seen))
        }
        // 스크린샷 바로 저장: 두 번 연달아 찍어도 덮어쓰지 않고 두 파일이 생겨야 한다.
        let folder = AppModel.screenshotFolder()
        let before = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasSuffix(".png") }.count ?? 0
        model.saveScreenshot()
        model.saveScreenshot()
        let after = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasSuffix(".png") } ?? []
        let saved = after.count - before
        if saved != 2 { failures += 1 }
        print("WINDOW-CLICK \(saved == 2 ? "PASS" : "FAIL") 스크린샷 바로 저장 \(saved)개 → \(folder.path): \(after.sorted().suffix(2).joined(separator: ", "))")
        print("WINDOW-CLICK 결과: \(points.count + 1 - failures)/\(points.count + 1) 통과")
        return failures == 0
    }
}
