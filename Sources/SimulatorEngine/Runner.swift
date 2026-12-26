import CoreGraphics
import Foundation
import GestureCore
import ImageIO

// MARK: - 화면 비교

public struct ImageComparison: Sendable {
    /// 다른 픽셀 비율(0~1).
    public var differenceRatio: Double
    public var diffImage: CGImage?

    public init(differenceRatio: Double, diffImage: CGImage? = nil) {
        self.differenceRatio = differenceRatio
        self.diffImage = diffImage
    }
}

/// 두 화면을 작게 줄여 비교한다. 렌더링 잡음(안티앨리어싱 등)은 채널 차이 문턱값으로 걸러낸다.
public enum ScreenComparator {
    public static func compare(_ a: CGImage, _ b: CGImage, ignoreTopFraction: Double = SimulatorDefault.compareIgnoredTop,
                               channelThreshold: Int = SimulatorDefault.compareThreshold, width: Int = SimulatorDefault.compareWidth) -> ImageComparison {
        let aspect = Double(a.height) / Double(max(1, a.width))
        let height = max(1, Int(Double(width) * aspect))
        guard let pa = pixels(a, width, height), let pb = pixels(b, width, height) else {
            return ImageComparison(differenceRatio: 1, diffImage: nil)
        }
        let startRow = Int(Double(height) * ignoreTopFraction)
        var diff = [UInt8](repeating: 0, count: width * height * 4)
        var changed = 0
        var counted = 0
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let ignored = y < startRow
                let d = max(abs(Int(pa[i]) - Int(pb[i])), abs(Int(pa[i + 1]) - Int(pb[i + 1])), abs(Int(pa[i + 2]) - Int(pb[i + 2])))
                let gray = UInt8((Int(pa[i]) + Int(pa[i + 1]) + Int(pa[i + 2])) / 6)
                if ignored {
                    diff[i] = gray; diff[i + 1] = gray; diff[i + 2] = gray + 40; diff[i + 3] = 255
                    continue
                }
                counted += 1
                if d > channelThreshold {
                    changed += 1
                    diff[i] = 255; diff[i + 1] = 40; diff[i + 2] = 60; diff[i + 3] = 255
                } else {
                    diff[i] = gray; diff[i + 1] = gray; diff[i + 2] = gray; diff[i + 3] = 255
                }
            }
        }
        let image = diff.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
        return ImageComparison(differenceRatio: counted == 0 ? 0 : Double(changed) / Double(counted), diffImage: image)
    }

    private static func pixels(_ image: CGImage, _ width: Int, _ height: Int) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let ok = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? data : nil
    }

    public static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func save(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SurfaceImage.png(image).write(to: url, options: .atomic)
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
        // Generated taps can join several bounded strokes. Check the entire sequence before even warming the route.
        guard sequence.samples.allSatisfy({ $0.t.isFinite && $0.t >= 0 && $0.t * 1e9 < Double(UInt64.max / 2) }) else {
            throw GestureHubError("Touch timestamp is outside the clock range")
        }
        controller.warmUpTouchRoute(cancel: cancel)
        if cancel?.isCancelled == true { return }
        let start = DispatchTime.now().uptimeNanoseconds
        // 앞서 닿아 있던 손가락(pointer down)은 이 시퀀스가 새로 누르기 전까지 남의 것이다. 중간에 끝나도 떼지 않는다.
        let touchedBefore = controller.isHolding(.fingers)
        var lastPoints: [NPoint] = []
        var pressed = false
        func lift() {
            guard pressed else { return }
            controller.releaseIfNeeded(at: lastPoints)
            onTouches?([])
        }
        do {
            for sample in sequence.samples {
                if cancel?.isCancelled == true { break }
                let deadline = start + UInt64(sample.t * 1_000_000_000)
                Self.sleep(until: deadline, cancel: cancel)
                if cancel?.isCancelled == true { break }
                do { try controller.send(sample, cancel: cancel) }
                catch is CancellationError where cancel?.isCancelled == true { break }
                lastPoints = sample.points
                pressed = sample.phase == .began || (sample.phase == .moved && (pressed || !touchedBefore))
                onTouches?(sample.phase == .ended ? [] : sample.points)
            }
        } catch {
            lift()
            throw error
        }
        if cancel?.isCancelled == true { lift() }
    }

    public func run(_ action: StepAction, cancel: CancellationFlag? = nil) throws {
        if cancel?.isCancelled == true { return }
        try SpawnGate.$step.withValue(cancel?.deadline == nil ? nil : cancel) {
            try perform(action, cancel: cancel)
        }
    }

    private func perform(_ action: StepAction, cancel: CancellationFlag?) throws {
        switch action {
        case .gesture(let spec):
            for seconds in [spec.tapInterval, spec.pressDuration, spec.holdBefore, spec.duration, spec.holdAfter] {
                try SimulatorDefault.checkInputDuration(seconds)
            }
            try play(spec.plan(geometry: controller.geometry), cancel: cancel)
        case .touches(let sequence):
            try play(sequence, cancel: cancel)
        case .wait(let seconds):
            Self.sleep(for: seconds, cancel: cancel)
        case .button(let button, let hold):
            try controller.press(button, hold: hold, cancel: cancel)
        case .text(let text):
            try controller.type(text, cancel: cancel)
        case .orientation(let orientation):
            try controller.setOrientation(orientation, cancel: cancel)
        case .shake:
            try controller.shake()
        case .appearance(let dark):
            try controller.setAppearance(dark: dark)
        case .openURL(let url):
            try controller.openURL(url)
        case .launchApp(let bundleID):
            try launchAndWaitUntilReady(bundleID: bundleID, cancel: cancel)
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
            try controller.apply(control, cancel: cancel)
        case .vision(let action):
            try controller.apply(action, cancel: cancel)
        case .expectScreen, .captureScreenshot:
            // 테스트 실행(GestureRunner.test)에서 판정한다. 그냥 실행할 때는 화면이 멈추기를 기다리기만 한다.
            _ = try? stableScreen(timeout: 1.5, cancel: cancel)
        }
    }

    /// 앱을 띄우고 열리는 애니메이션이 끝날 때까지 기다린다. 애니메이션 동안 보낸 터치는 iOS가 무시한다.
    /// 1) 실행 전 화면에서 바뀔 때까지(최대 4초) 2) 다시 멈출 때까지 3) 0.5초 더.
    public func launchAndWaitUntilReady(bundleID: String, cancel: CancellationFlag? = nil) throws {
        if cancel?.isCancelled == true { return }
        let before = controller.copySurface().flatMap(SurfaceImage.cgImage(from:))
        try controller.launch(bundleID: bundleID)
        if let before {
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline {
                Self.sleep(for: 0.1, cancel: cancel)
                if cancel?.isCancelled == true { return }
                guard let now = controller.copySurface().flatMap(SurfaceImage.cgImage(from:)) else { break }
                if ScreenComparator.compare(before, now, ignoreTopFraction: 0.06, width: 120).differenceRatio > 0.02 { break }
            }
        }
        _ = try? stableScreen(timeout: 4, cancel: cancel)
        Self.sleep(for: 0.5, cancel: cancel)
    }

    /// 시나리오를 처음부터 끝까지 실행한다. progress는 실행을 시작하는 단계의 번호로 호출된다.
    public func run(_ scenario: Scenario, cancel: CancellationFlag? = nil, progress: ((Int) -> Void)? = nil) throws {
        for (index, step) in scenario.steps.enumerated() where step.enabled {
            if cancel?.isCancelled == true { return }
            progress?(index)
            do {
                try run(step.action, cancel: cancel)
                if step.pauseAfter > 0 {
                    try run(.wait(step.pauseAfter), cancel: cancel)
                }
            } catch where cancel?.isCancelled == true {
                return
            }
        }
    }

    /// 0.25초 간격으로 두 번 같은 화면이 나올 때까지(최대 3초) 기다린 뒤 화면을 돌려준다.
    public func stableScreen(timeout: Double = 3, cancel: CancellationFlag? = nil) throws -> CGImage {
        try cancel?.check()
        guard var last = controller.copySurface().flatMap(SurfaceImage.cgImage(from:)) else {
            throw GestureHubError(String(localized: "화면을 읽지 못했습니다"))
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Self.sleep(for: 0.25, cancel: cancel)
            try cancel?.check()
            guard let next = controller.copySurface().flatMap(SurfaceImage.cgImage(from:)) else { break }
            if ScreenComparator.compare(last, next, ignoreTopFraction: 0.06, width: 180).differenceRatio < 0.0005 {
                last = next
                break
            }
            last = next
        }
        try cancel?.check()
        return last
    }

    /// seconds초를 쉰다. 취소되면 곧바로 돌아온다.
    package static func sleep(for seconds: Double, cancel: CancellationFlag?) {
        let nanoseconds = UInt64(min(max(0, seconds), 1_000_000_000) * 1_000_000_000)
        sleep(until: DispatchTime.now().uptimeNanoseconds + nanoseconds, cancel: cancel)
    }

    package static func sleep(until deadline: UInt64, cancel: CancellationFlag?) {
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
