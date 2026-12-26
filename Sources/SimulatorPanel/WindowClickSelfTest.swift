import AppKit
import GestureKit

/// `--window-click-selftest`: 실제 앱 창(SwiftUI 전체 화면 구성)에 클릭 이벤트를 창 경로(`NSWindow.sendEvent`)로 넣어,
/// 사람이 누른 클릭처럼 히트 테스트를 거쳐 화면 뷰까지 가고 기기 앱에서 탭이 되는지 본다.
/// `--tap-selftest`는 화면 뷰에 이벤트를 직접 넣어 창 위에 덮인 뷰나 히트 테스트 문제를 잡지 못한다.
/// 실제 마우스는 쓰지 않는다. 창은 화면 밖으로 옮긴다.
@MainActor
enum WindowClickSelfTest {
    static func runIfRequested(model: AppModel) -> Bool {
        let kbTest = ProcessInfo.processInfo.arguments.contains("--keyboard-window-selftest")
        guard kbTest || ProcessInfo.processInfo.arguments.contains("--window-click-selftest") else { return false }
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
            let ok = kbTest
                ? await runKeyboard(model: model, udid: udid, window: window, screen: screen)
                : await run(model: model, udid: udid, window: window, screen: screen)
            exit(ok ? 0 : 1)
        }
        return true
    }

    private static func runKeyboard(model: AppModel, udid: String, window: NSWindow, screen: ScreenNSView) async -> Bool {
        guard let log = try? GestureLabLog(udid: udid), let controller = model.controller else {
            print("WINDOW-KB GestureLab이 설치되어 있지 않습니다")
            return false
        }
        _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "terminate", udid, LabSuite.bundleID])
        _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, LabSuite.bundleID, "-focusText"])
        try? await Task.sleep(for: .seconds(2))
        print("WINDOW-KB 초기 상태: forwardKeyboard=\(model.forwardKeyboard) hardwareKeyboard=\(model.hardwareKeyboard) needsHelperNow=\(controller.keyboardNeedsHelperNow) needsHelper=\(controller.keyboardNeedsHelper) firstResponder=\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")")
        if ProcessInfo.processInfo.arguments.contains("--live-takeover") {
            print("WINDOW-KB [live-takeover] dtuhidd.active=1 + backboardd 재시작으로 0xACEFADE00000001/2 제거 중...")
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "notifyutil", "-s", "com.apple.coredevice.dtuhidd.active", "1"])
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "launchctl", "kickstart", "-k", "user/foreground/com.apple.backboardd"])
            try? await Task.sleep(for: .seconds(3))
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "terminate", udid, LabSuite.bundleID])
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, LabSuite.bundleID, "-focusText"])
            try? await Task.sleep(for: .seconds(2))
            print("WINDOW-KB [live-takeover] 제거 직후: needsHelperNow=\(controller.keyboardNeedsHelperNow) needsHelper=\(controller.keyboardNeedsHelper)")
        }
        var failures = 0
        func waitEvent(_ desc: String, since offset: Int, seconds: Double = 3, _ pred: ([String: Any]) -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if log.events(since: offset).contains(where: pred) { return true }
                try? await Task.sleep(for: .milliseconds(150))
            }
            let seen = log.events(since: offset).map(GestureLabLog.describe).joined(separator: " | ")
            print("WINDOW-KB FAIL \(desc) (관찰: \(seen.isEmpty ? "없음" : seen))")
            failures += 1
            return false
        }

        // 1. 앱 시작 직후(setHardwareKeyboard 호출 전) 하단 키보드 버튼 2회 클릭
        var offset = log.size
        model.toggleSoftwareKeyboard()
        let t1 = await waitEvent("하단 키보드 버튼 #1 (초기 상태)", since: offset) {
            let k = $0["kind"] as? String; return k == "keyboardShown" || k == "keyboardHidden"
        }
        if t1 { print("WINDOW-KB PASS 하단 키보드 버튼 #1 → \(log.events(since: offset).map(GestureLabLog.describe).joined(separator: " | "))") }
        try? await Task.sleep(for: .milliseconds(500))

        offset = log.size
        model.toggleSoftwareKeyboard()
        let t2 = await waitEvent("하단 키보드 버튼 #2", since: offset) {
            let k = $0["kind"] as? String; return k == "keyboardShown" || k == "keyboardHidden"
        }
        if t2 { print("WINDOW-KB PASS 하단 키보드 버튼 #2 → \(log.events(since: offset).map(GestureLabLog.describe).joined(separator: " | "))") }
        try? await Task.sleep(for: .milliseconds(500))

        // 2. 실제 창 경로로 화면 클릭 → firstResponder 확인 → NSWindow.sendEvent로 Mac 키 입력
        let fb = screen.mapping.toFramebuffer(display: NPoint(0.5, 0.25))
        let inWindow = screen.convert(screen.mapping.viewPoint(framebuffer: fb), to: nil)
        let hit = window.contentView?.superview?.hitTest(inWindow) ?? window.contentView?.hitTest(inWindow)
        let md = NSEvent.mouseEvent(with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let mu = NSEvent.mouseEvent(with: .leftMouseUp, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        window.sendEvent(md)
        try? await Task.sleep(for: .milliseconds(80))
        window.sendEvent(mu)
        try? await Task.sleep(for: .milliseconds(300))
        print("WINDOW-KB 클릭 후: hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil") firstResponder=\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil") focus=\(model.screenHasKeyboardFocus)")

        // 영어로 맞춰 두고 window.sendEvent로 'a' 입력
        if let en = model.deviceKeyboards.first(where: { $0.language == "en" }) {
            model.setInputLanguage(en)
            while model.keyboardBusy { try? await Task.sleep(for: .milliseconds(100)) }
        }
        offset = log.size
        let kd = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber, context: nil, characters: "a",
                                  charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        let ku = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber, context: nil, characters: "a",
                                  charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        window.sendEvent(kd)
        try? await Task.sleep(for: .milliseconds(40))
        window.sendEvent(ku)
        let typedA = await waitEvent("실제 창 window.sendEvent('a')", since: offset) {
            ($0["kind"] as? String) == "text" && ($0["value"] as? String)?.hasSuffix("a") == true
        }
        if typedA { print("WINDOW-KB PASS 실제 창 window.sendEvent('a') → \(log.events(since: offset).map(GestureLabLog.describe).joined(separator: " | "))") }

        print("WINDOW-KB 결과: failures=\(failures)")
        return failures == 0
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
