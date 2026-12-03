import Foundation

/// 실행 중단 신호. 여러 스레드에서 읽고 쓴다.
public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

/// 터치 시퀀스와 시나리오를 시각에 맞춰 시뮬레이터로 보낸다. 호출한 스레드를 막으므로 백그라운드에서 부른다.
public final class GestureRunner: @unchecked Sendable {
    public let controller: DeviceController
    /// 손가락 위치가 바뀔 때마다 호출된다(빈 배열이면 모두 뗀 상태). 호출 스레드는 실행 스레드다.
    public var onTouches: (([NPoint]) -> Void)?

    public init(controller: DeviceController) {
        self.controller = controller
    }

    public func play(_ sequence: TouchSequence, cancel: CancellationFlag? = nil) throws {
        let start = DispatchTime.now().uptimeNanoseconds
        var lastPoints: [NPoint] = []
        defer {
            if cancel?.isCancelled == true {
                controller.releaseIfNeeded(at: lastPoints)
                onTouches?([])
            }
        }
        for sample in sequence.samples {
            if cancel?.isCancelled == true { return }
            let deadline = start + UInt64(max(0, sample.t) * 1_000_000_000)
            Self.sleep(until: deadline, cancel: cancel)
            if cancel?.isCancelled == true { return }
            try controller.send(sample)
            lastPoints = sample.points
            onTouches?(sample.phase == .ended ? [] : sample.points)
        }
    }

    public func run(_ action: StepAction, cancel: CancellationFlag? = nil) throws {
        switch action {
        case .gesture(let spec):
            try play(spec.plan(geometry: controller.geometry), cancel: cancel)
        case .touches(let sequence):
            try play(sequence, cancel: cancel)
        case .wait(let seconds):
            Self.sleep(until: DispatchTime.now().uptimeNanoseconds + UInt64(max(0, seconds) * 1_000_000_000), cancel: cancel)
        case .button(let button, let hold):
            try controller.press(button, hold: hold)
        case .text(let text):
            try controller.type(text)
        case .orientation(let orientation):
            try controller.setOrientation(orientation)
        case .shake:
            try controller.shake()
        case .appearance(let dark):
            try controller.setAppearance(dark: dark)
        case .openURL(let url):
            try controller.openURL(url)
        case .launchApp(let bundleID):
            try launchAndWaitUntilReady(bundleID: bundleID)
        case .terminateApp(let bundleID):
            try controller.terminate(bundleID: bundleID)
        case .location(let lat, let lon):
            try controller.setLocation(latitude: lat, longitude: lon)
        case .push(let bundleID, let payload):
            try controller.push(bundleID: bundleID, payload: payload)
        case .privacy(let grant, let service, let bundleID):
            try controller.privacy(grant: grant, service: service, bundleID: bundleID)
        case .statusBarOverride(let on):
            try controller.overrideStatusBar(on)
        case .contentSize(let size):
            try controller.setContentSize(size)
        case .increaseContrast(let on):
            try controller.setIncreaseContrast(on)
        case .control(let control):
            try controller.apply(control)
        case .vision(let action):
            try controller.apply(action)
        case .expectScreen, .captureScreenshot:
            // 테스트 실행(GestureRunner.test)에서 판정한다. 그냥 실행할 때는 화면이 멈추기를 기다리기만 한다.
            _ = try? stableScreen(timeout: 1.5)
        }
    }

    /// 앱을 띄우고 열리는 애니메이션이 끝날 때까지 기다린다. 애니메이션 동안 보낸 터치는 iOS가 무시한다.
    /// 1) 실행 전 화면에서 바뀔 때까지(최대 4초) 2) 다시 멈출 때까지 3) 0.5초 더.
    public func launchAndWaitUntilReady(bundleID: String) throws {
        let before = controller.copySurface().flatMap(SurfaceImage.cgImage(from:))
        try controller.launch(bundleID: bundleID)
        if let before {
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
                guard let now = controller.copySurface().flatMap(SurfaceImage.cgImage(from:)) else { break }
                if ScreenComparator.compare(before, now, ignoreTopFraction: 0.06, width: 120).differenceRatio > 0.02 { break }
            }
        }
        _ = try? stableScreen(timeout: 4)
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// 시나리오를 처음부터 끝까지 실행한다. progress는 실행을 시작하는 단계의 번호로 호출된다.
    public func run(_ scenario: Scenario, cancel: CancellationFlag? = nil, progress: ((Int) -> Void)? = nil) throws {
        for (index, step) in scenario.steps.enumerated() where step.enabled {
            if cancel?.isCancelled == true { return }
            progress?(index)
            try run(step.action, cancel: cancel)
            if step.pauseAfter > 0 {
                try run(.wait(step.pauseAfter), cancel: cancel)
            }
        }
    }

    static func sleep(until deadline: UInt64, cancel: CancellationFlag?) {
        while true {
            if cancel?.isCancelled == true { return }
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= deadline { return }
            let remaining = deadline - now
            // 마지막 2ms는 짧게 쪼개서 기다려 타이밍 오차를 줄인다.
            let chunk = remaining > 20_000_000 ? 10_000_000 : (remaining > 2_000_000 ? remaining - 1_000_000 : 200_000)
            usleep(useconds_t(chunk / 1000))
        }
    }
}
