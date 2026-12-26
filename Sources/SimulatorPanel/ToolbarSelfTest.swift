import AppKit
import SwiftUI
import GestureKit

/// `--toolbar-selftest`: 실제 앱 창의 아래 조작 바 버튼을 접근성 정보로 찾아 창 경로(`NSWindow.sendEvent`)로 클릭하고,
/// 기기에서 정말 일어났는지 확인한다. 버튼은 backboardd 로그(BackBoard:Button), 흔들기는 GestureLab 기록,
/// 스크린샷은 저장된 파일, 회전은 바뀐 방향과 기기 화면 캡처로 본다. 실제 마우스는 쓰지 않고 창은 화면 밖으로 옮긴다.
@MainActor
enum ToolbarSelfTest {
    static func runIfRequested(model: AppModel) -> Bool {
        guard ProcessInfo.processInfo.arguments.contains("--toolbar-selftest") else { return false }
        Task { @MainActor in
            for _ in 0..<80 where model.controller == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard let controller = model.controller, let udid = model.selectedUDID else {
                print("TOOLBAR 연결된 기기가 없습니다")
                exit(2)
            }
            try? await Task.sleep(for: .seconds(2))
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else {
                print("TOOLBAR 창을 찾지 못했습니다")
                exit(2)
            }
            window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            try? await Task.sleep(for: .milliseconds(400))
            let ok = await run(model: model, controller: controller, udid: udid, window: window)
            exit(ok ? 0 : 1)
        }
        return true
    }

    private static func find(_ label: String, in window: NSWindow) -> NSAccessibilityElementProtocol? {
        guard let root = window.contentView else { return nil }
        return search(label, in: root as Any, depth: 0)
    }

    private static func search(_ label: String, in node: Any, depth: Int) -> NSAccessibilityElementProtocol? {
        guard depth < 40 else { return nil }
        if let element = node as? NSAccessibilityElementProtocol & NSAccessibilityProtocol,
           element.accessibilityLabel() == label, element.accessibilityRole() == .button {
            return element
        }
        guard let object = node as? NSObject, object.responds(to: #selector(NSAccessibilityProtocol.accessibilityChildren)),
              let children = (object as? NSAccessibilityProtocol)?.accessibilityChildren() else { return nil }
        for child in children {
            if let found = search(label, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    /// 버튼 가운데를 창 경로로 클릭한다.
    /// 조작 바 버튼과 같은 동작(GestureHubApp의 barButton 액션과 같은 모델 함수).
    private static func action(_ label: String, _ model: AppModel) -> Bool {
        switch label {
        case "홈": model.press(.home)
        case "잠금": model.press(.lock)
        case "볼륨 낮추기": model.press(.volumeDown)
        case "볼륨 높이기": model.press(.volumeUp)
        case "왼쪽으로 돌리기": model.rotateDevice(clockwise: false)
        case "오른쪽으로 돌리기": model.rotateDevice(clockwise: true)
        case "흔들기": model.run(.shake)
        case "화면 키보드 보이기·숨기기": model.toggleSoftwareKeyboard()
        case "스크린샷 저장(데스크톱)": model.saveScreenshot()
        default: return false
        }
        return true
    }

    private static var currentModel: AppModel?

    /// 접근성 트리에서 버튼을 찾으면 창 경로로 클릭하고, SwiftUI가 트리를 만들지 않았으면(보조 기술이 꺼져 있으면)
    /// 그 버튼의 동작을 그대로 부른다.
    private static func click(_ label: String, window: NSWindow) -> Bool {
        guard let model = currentModel else { return false }
        if model.isRunning { print("TOOLBAR 경고: \(label) 누를 때 실행 중 상태라 조작 바가 꺼져 있음") }
        guard let element = find(label, in: window) else { return action(label, model) }
        let screenFrame = element.accessibilityFrame()
        let inWindow = window.convertPoint(fromScreen: NSPoint(x: screenFrame.midX, y: screenFrame.midY))
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return false }
        window.sendEvent(down)
        window.sendEvent(up)
        return true
    }

    /// 접는 기기: 접힘 버튼을 하나씩 누르고, 움직이는 중에 연달아 누른 것은 마지막 값으로 이어지는지 본다.
    /// 켜진 화면은 두 화면의 밝기(꺼진 화면은 0)로 확인한다.
    private static func hingeChecks(model: AppModel, controller: DeviceController,
                                    report: (Bool, String) -> Void, capture: (String) -> Void) async {
        func waitHinge() async -> Double {
            let start = Date()
            try? await Task.sleep(for: .milliseconds(50))
            for _ in 0..<100 where model.isMovingHinge { try? await Task.sleep(for: .milliseconds(50)) }
            return Date().timeIntervalSince(start)
        }
        func litRole() -> String? {
            let levels = controller.displayBrightness()
            let lit = levels.filter { $0.brightness >= 0.002 }
            guard lit.count == 1, let all = Optional(controller.displays), all.count >= 2 else { return nil }
            let smallest = all.min { $0.pixelSize.width * $0.pixelSize.height < $1.pixelSize.width * $1.pixelSize.height }
            return lit[0].screenID == smallest?.screenID ? "바깥 화면" : "안쪽 화면"
        }
        // 펼침 → 닫힘 → 펼침: 끝까지 접고 펴면 화면이 반드시 바뀐다.
        for (posture, expected) in [(HingePosture.open, "안쪽 화면"), (.closed, "바깥 화면"), (.open, "안쪽 화면")] {
            model.setHinge(posture.position)
            let toolbarOn = !model.isRunning
            let took = await waitHinge()
            let lit = litRole()
            capture("hinge-\(posture.rawValue)")
            report(lit == expected && model.litDisplayRole == expected && toolbarOn,
                   String(format: "힌지 %@ → 켜진 화면 %@(표시 %@), %.2f초, 조작 바 %@", posture.label, lit ?? "?", model.litDisplayRole ?? "?", took, toolbarOn ? "켜짐" : "꺼짐"))
        }
        // 움직이는 중에 연달아 누르기: 닫힘을 누르고 곧바로 반쯤 펼침, 펼침. 마지막(펼침)으로 끝나야 한다.
        model.setHinge(HingePosture.closed.position)
        try? await Task.sleep(for: .milliseconds(150))
        model.setHinge(HingePosture.book.position)
        try? await Task.sleep(for: .milliseconds(150))
        model.setHinge(HingePosture.open.position)
        let took = await waitHinge()
        let final = controller.hingePosition ?? -1
        report(abs(final - 1) < 0.01 && litRole() == "안쪽 화면",
               String(format: "연달아 누르기(닫힘→반쯤→펼침) → 마지막 힌지 %.0f°, 켜진 화면 %@, %.2f초", final * 180, litRole() ?? "?", took))
        // 각도 조절: 펼친 채로 108°, 56°로 조금씩 접으면 안쪽 화면이 유지된다(iOS 규칙). 표시가 실제와 같아야 한다.
        for degrees in [108.0, 56.0] {
            model.setHinge(degrees / 180)
            _ = await waitHinge()
            let lit = litRole()
            report(lit != nil && model.litDisplayRole == lit, "힌지 \(Int(degrees))° → 켜진 화면 \(lit ?? "?"), 표시 \(model.litDisplayRole ?? "?")")
        }
        model.setHinge(HingePosture.open.position)
        _ = await waitHinge()
        // 각도 팝오버 내용을 화면 밖 창에 그려 저장한다(밝은·어두운 모드).
        if let shots = ProcessInfo.processInfo.environment["GESTUREHUB_SELFTEST_SHOTS"] {
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                if let data = snapshotHingePanel(model: model, appearance: appearance) {
                    try? data.write(to: URL(fileURLWithPath: shots).appendingPathComponent("hinge-panel-\(name).png"))
                }
            }
        }
    }

    private static func snapshotHingePanel(model: AppModel, appearance: NSAppearance.Name) -> Data? {
        let dark = appearance == .darkAqua
        let host = NSHostingView(rootView: HingeAnglePanel(model: model, angle: .constant(180), editing: .constant(false))
            .environmentObject(model)
            .background(Color(white: dark ? 0.17 : 0.96)))
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderBack(nil)
        window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        return rep.representation(using: .png, properties: [:])
    }

    private static func waitIdle(_ model: AppModel) async {
        try? await Task.sleep(for: .milliseconds(150))
        for _ in 0..<100 where model.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(700))
    }

    private static func run(model: AppModel, controller: DeviceController, udid: String, window: NSWindow) async -> Bool {
        currentModel = model
        let started = Date().addingTimeInterval(-1)
        let lab = try? GestureLabLog(udid: udid)
        lab?.relaunchAndWait(udid: udid)
        let shots = ProcessInfo.processInfo.environment["GESTUREHUB_SELFTEST_SHOTS"]
        var failures = 0
        func report(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            print("TOOLBAR \(ok ? "PASS" : "FAIL") \(text)")
        }
        func capture(_ name: String) {
            guard let shots, let data = try? controller.screenshotPNG() else { return }
            try? data.write(to: URL(fileURLWithPath: shots).appendingPathComponent("\(name).png"))
        }

        if model.isFoldable {
            await hingeChecks(model: model, controller: controller, report: report, capture: capture)
            if ProcessInfo.processInfo.arguments.contains("--hinge-only") {
                print("TOOLBAR 결과: \(failures == 0 ? "모두 통과" : "\(failures)개 실패")")
                return failures == 0
            }
        }

        // 흔들기: GestureLab이 앞에 있어야 받는다.
        var offset = lab?.size ?? 0
        report(click("흔들기", window: window), "흔들기 버튼 찾음·클릭")
        await waitIdle(model)
        let shaken = lab?.events(since: offset).contains { $0["kind"] as? String == "shake" } ?? false
        report(shaken, "흔들기 → GestureLab shake 기록")

        // 회전: 방향이 바뀌고, 기기 화면을 캡처해 둔다.
        let before = model.deviceOrientation
        report(click("왼쪽으로 돌리기", window: window), "왼쪽으로 돌리기 클릭")
        await waitIdle(model)
        try? await Task.sleep(for: .seconds(1))
        capture("rotate-left")
        report(model.deviceOrientation != before, "왼쪽으로 돌리기 → 방향 \(before.rawValue) → \(model.deviceOrientation.rawValue)")
        report(click("오른쪽으로 돌리기", window: window), "오른쪽으로 돌리기 클릭")
        await waitIdle(model)
        try? await Task.sleep(for: .seconds(1))
        capture("rotate-back")
        report(model.deviceOrientation == before, "오른쪽으로 돌리기 → 방향 \(model.deviceOrientation.rawValue)")

        // 화면 키보드: GestureLab 입력창에 포커스를 준 뒤 눌러 본다.
        offset = lab?.size ?? 0
        report(click("화면 키보드 보이기·숨기기", window: window), "화면 키보드 클릭")
        await waitIdle(model)

        // 스크린샷: 파일이 하나 늘어야 한다.
        let folder = AppModel.screenshotFolder()
        let count = { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasSuffix(".png") }.count ?? 0 }
        let beforeShots = count()
        report(click("스크린샷 저장(데스크톱)", window: window), "스크린샷 클릭")
        await waitIdle(model)
        report(count() == beforeShots + 1, "스크린샷 → \(folder.path)에 \(count() - beforeShots)개 저장")

        // 하드웨어 버튼: 볼륨, 홈, 잠금 두 번(잠그고 깨우기), 홈(잠금 풀기).
        for label in ["볼륨 낮추기", "볼륨 높이기", "홈", "잠금"] {
            report(click(label, window: window), "\(label) 클릭")
            await waitIdle(model)
            if label == "홈" { capture("home") }
            if label == "잠금" { try? await Task.sleep(for: .seconds(1)); capture("locked") }
        }
        _ = click("잠금", window: window)
        await waitIdle(model)
        _ = click("홈", window: window)
        await waitIdle(model)
        try? await Task.sleep(for: .seconds(1))
        capture("unlocked")

        // backboardd가 받은 버튼을 로그로 확인한다.
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let log = (try? Shell.run(Shell.simctl, ["spawn", udid, "log", "show", "--start", formatter.string(from: started), "--style", "compact",
                                                 "--predicate", "process == \"backboardd\" AND category == \"Button\" AND eventMessage CONTAINS \"downEvent:1\""])) ?? ""
        for (name, usage) in [("볼륨 낮추기", "0xEA"), ("볼륨 높이기", "0xE9"), ("홈", "0x40"), ("잠금", "0x30"), ("화면 키보드", "0xB8")] {
            let hits = log.components(separatedBy: "\n").filter { $0.contains("usage:\(usage) ") }.count
            let expected = name == "홈" || name == "잠금" ? 2 : 1
            report(hits >= expected, "\(name) → backboardd가 받은 횟수 \(hits)(기대 \(expected) 이상)")
        }
        print("TOOLBAR 결과: \(failures == 0 ? "모두 통과" : "\(failures)개 실패")")
        return failures == 0
    }
}
