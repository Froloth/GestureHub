import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - 실행 환경과 결과

/// 시나리오를 테스트로 실행할 때 쓰는 폴더와 옵션.
public struct ScenarioRunContext: Sendable {
    /// 화면 비교용 기준 이미지 폴더. 보통 시나리오 파일 옆 `<이름>.baselines/`.
    public var baselineDirectory: URL?
    /// 스크린샷·차이 이미지를 남길 폴더.
    public var artifactDirectory: URL?
    /// 기준 이미지가 없으면 지금 화면을 기준으로 저장한다(처음 실행).
    public var recordMissingBaselines = true
    /// 기준 이미지를 모두 지금 화면으로 다시 저장한다.
    public var updateBaselines = false
    /// 실패한 단계가 있어도 끝까지 실행한다.
    public var continueAfterFailure = true
    /// 비교에서 뺄 위쪽 영역(상태바 시계 등), 화면 높이 대비 비율.
    public var ignoreTopFraction = 0.06

    public init(baselineDirectory: URL? = nil, artifactDirectory: URL? = nil) {
        self.baselineDirectory = baselineDirectory
        self.artifactDirectory = artifactDirectory
    }

    /// 시나리오 파일 위치에서 기본 폴더를 정한다.
    public static func beside(scenarioFile: URL) -> ScenarioRunContext {
        let base = scenarioFile.deletingPathExtension()
        return ScenarioRunContext(baselineDirectory: URL(fileURLWithPath: base.path + ".baselines"),
                                  artifactDirectory: URL(fileURLWithPath: base.path + ".results"))
    }
}

public enum StepStatus: String, Codable, Sendable {
    case passed
    case failed
    case skipped
    /// 기준 이미지가 없어 새로 저장했다.
    case recorded
}

public struct StepResult: Identifiable, Hashable, Sendable {
    public var id: Int { index }
    public var index: Int
    public var summary: String
    public var status: StepStatus
    public var message: String?
    public var duration: Double
    /// 관련 파일(스크린샷, 차이 이미지).
    public var artifacts: [URL] = []
}

public struct ScenarioReport: Sendable {
    public var scenario: String
    public var device: String
    public var results: [StepResult]
    public var duration: Double

    public var failures: Int { results.filter { $0.status == .failed }.count }
    public var passed: Bool { failures == 0 }
}

// MARK: - 화면 비교

public struct ImageComparison: Sendable {
    /// 다른 픽셀 비율(0~1).
    public var differenceRatio: Double
    public var diffImage: CGImage?
}

/// 두 화면을 작게 줄여 비교한다. 렌더링 잡음(안티앨리어싱 등)은 채널 차이 문턱값으로 걸러낸다.
public enum ScreenComparator {
    public static func compare(_ a: CGImage, _ b: CGImage, ignoreTopFraction: Double = 0.06,
                               channelThreshold: Int = 24, width: Int = 360) -> ImageComparison {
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

// MARK: - 시나리오를 테스트로 실행

public extension GestureRunner {
    /// 시나리오를 실행하고 단계별 결과를 돌려준다. 화면 확인 단계는 기준 이미지와 비교해 판정한다.
    func test(_ scenario: Scenario, context: ScenarioRunContext, cancel: CancellationFlag? = nil,
              onStep: ((Int) -> Void)? = nil, onResult: ((StepResult) -> Void)? = nil) -> ScenarioReport {
        let started = Date()
        var results: [StepResult] = []
        var failed = false
        for (index, step) in scenario.steps.enumerated() {
            if cancel?.isCancelled == true { break }
            guard step.enabled, !(failed && !context.continueAfterFailure) else {
                let r = StepResult(index: index, summary: step.action.summary, status: .skipped, message: nil, duration: 0)
                results.append(r)
                onResult?(r)
                continue
            }
            onStep?(index)
            let t0 = Date()
            var result = StepResult(index: index, summary: step.action.summary, status: .passed, message: nil, duration: 0)
            do {
                switch step.action {
                case .expectScreen(let name, let tolerance, let region):
                    result = try checkScreen(name: name, tolerance: tolerance, region: region, index: index, context: context)
                case .captureScreenshot(let name):
                    if let dir = context.artifactDirectory {
                        let url = dir.appendingPathComponent("\(Self.fileName(name)).png")
                        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try controller.screenshotPNG().write(to: url)
                        result.artifacts = [url]
                    }
                default:
                    try run(step.action, cancel: cancel)
                }
                if step.pauseAfter > 0 { try run(.wait(step.pauseAfter), cancel: cancel) }
            } catch {
                result.status = .failed
                result.message = error.localizedDescription
            }
            if result.status == .failed {
                failed = true
                // 실패한 순간의 화면을 남긴다.
                if let dir = context.artifactDirectory, let png = try? controller.screenshotPNG() {
                    let url = dir.appendingPathComponent(String(format: "%02d-failure.png", index + 1))
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    if (try? png.write(to: url)) != nil { result.artifacts.append(url) }
                }
            }
            result.index = index
            result.summary = step.action.summary
            result.duration = Date().timeIntervalSince(t0)
            results.append(result)
            onResult?(result)
        }
        return ScenarioReport(scenario: scenario.name, device: controller.name, results: results,
                              duration: Date().timeIntervalSince(started))
    }

    private func checkScreen(name: String, tolerance: Double, region: ScreenRegion?, index: Int,
                             context: ScenarioRunContext) throws -> StepResult {
        var result = StepResult(index: index, summary: "", status: .passed, message: nil, duration: 0)
        guard let baselineDir = context.baselineDirectory else {
            throw GestureHubError(String(localized: "기준 이미지 폴더가 정해지지 않았습니다(시나리오를 먼저 저장하세요)"))
        }
        let file = Self.fileName(name)
        let baselineURL = baselineDir.appendingPathComponent("\(file).png")
        // 애니메이션이 끝날 때까지 화면이 멈추기를 잠깐 기다린다.
        let current = try stableScreen()
        if context.updateBaselines || (context.recordMissingBaselines && !FileManager.default.fileExists(atPath: baselineURL.path)) {
            try ScreenComparator.save(current, to: baselineURL)
            result.status = .recorded
            result.message = String(localized: "기준 이미지를 저장했습니다")
            result.artifacts = [baselineURL]
            return result
        }
        guard let baseline = ScreenComparator.load(baselineURL) else {
            throw GestureHubError(String(localized: "기준 이미지가 없습니다: \(baselineURL.lastPathComponent)"))
        }
        // 영역을 정했으면 두 이미지에서 같은 부분만 잘라 비교한다(기준 이미지는 전체를 저장해 둔다).
        let crop = { (image: CGImage) -> CGImage in
            guard let r = region else { return image }
            let rect = CGRect(x: r.x * Double(image.width), y: r.y * Double(image.height),
                              width: r.width * Double(image.width), height: r.height * Double(image.height)).integral
            return image.cropping(to: rect) ?? image
        }
        let comparison = ScreenComparator.compare(crop(baseline), crop(current),
                                                  ignoreTopFraction: region == nil ? context.ignoreTopFraction : 0)
        let percent = comparison.differenceRatio * 100
        if comparison.differenceRatio > tolerance {
            result.status = .failed
            result.message = String(localized: "화면이 \(percent, format: .number.precision(.fractionLength(2)))% 다릅니다(허용 \(tolerance * 100, format: .number.precision(.fractionLength(2)))%)")
            if let dir = context.artifactDirectory {
                let actualURL = dir.appendingPathComponent("\(file)-actual.png")
                let diffURL = dir.appendingPathComponent("\(file)-diff.png")
                try? ScreenComparator.save(current, to: actualURL)
                if let diff = comparison.diffImage { try? ScreenComparator.save(diff, to: diffURL) }
                result.artifacts = [baselineURL, actualURL, diffURL]
            }
        } else {
            result.message = String(localized: "차이 \(percent, format: .number.precision(.fractionLength(2)))%")
            result.artifacts = [baselineURL]
        }
        return result
    }

    /// 0.25초 간격으로 두 번 같은 화면이 나올 때까지(최대 3초) 기다린 뒤 화면을 돌려준다.
    func stableScreen(timeout: Double = 3) throws -> CGImage {
        guard var last = controller.copySurface().flatMap(SurfaceImage.cgImage(from:)) else {
            throw GestureHubError(String(localized: "화면을 읽지 못했습니다"))
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            guard let next = controller.copySurface().flatMap(SurfaceImage.cgImage(from:)) else { break }
            if ScreenComparator.compare(last, next, ignoreTopFraction: 0.06, width: 180).differenceRatio < 0.0005 { return next }
            last = next
        }
        return last
    }

    static func fileName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = name.unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
        return cleaned.isEmpty ? "screen" : cleaned
    }
}

// MARK: - JUnit 리포트 (CI)

public enum JUnitReport {
    public static func xml(_ reports: [ScenarioReport]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<testsuites>\n"
        for report in reports {
            let tests = report.results.count
            let skipped = report.results.filter { $0.status == .skipped }.count
            out += "  <testsuite name=\"\(esc(report.scenario)) [\(esc(report.device))]\" tests=\"\(tests)\" failures=\"\(report.failures)\" skipped=\"\(skipped)\" time=\"\(String(format: "%.3f", report.duration))\">\n"
            for r in report.results {
                out += "    <testcase classname=\"\(esc(report.scenario))\" name=\"\(String(format: "%02d", r.index + 1)) \(esc(r.summary))\" time=\"\(String(format: "%.3f", r.duration))\">"
                switch r.status {
                case .failed:
                    out += "\n      <failure message=\"\(esc(r.message ?? "실패"))\"/>"
                    if !r.artifacts.isEmpty {
                        out += "\n      <system-out>\(esc(r.artifacts.map(\.path).joined(separator: "\n")))</system-out>"
                    }
                    out += "\n    </testcase>\n"
                case .skipped:
                    out += "\n      <skipped/>\n    </testcase>\n"
                default:
                    out += "</testcase>\n"
                }
            }
            out += "  </testsuite>\n"
        }
        return out + "</testsuites>\n"
    }
}

// MARK: - XCUITest 코드 내보내기

/// 시나리오를 XCUITest(XCTest) Swift 코드로 바꾼다. XCUITest가 표현할 수 없는 동작(3손가락 이상 등)은 주석으로 남긴다.
public enum XCUITestExporter {
    public static func swift(_ scenario: Scenario, bundleID: String?, className: String? = nil) -> String {
        let name = className ?? "\(XCUITestExporter.identifier(scenario.name))UITests"
        var body: [String] = []
        var unsupported = 0
        func coord(_ p: NPoint) -> String {
            String(format: "app.coordinate(withNormalizedOffset: CGVector(dx: %.3f, dy: %.3f))", p.x, p.y)
        }
        for (i, step) in scenario.steps.enumerated() where step.enabled {
            body.append("        // \(i + 1). \(step.action.summary)")
            switch step.action {
            case .gesture(let spec):
                let lines = gestureLines(spec, coord: coord)
                if lines.isEmpty {
                    unsupported += 1
                    body.append("        // XCUITest는 이 동작(\(spec.summary))을 지원하지 않습니다. gesturectl로 실행하세요.")
                } else {
                    body.append(contentsOf: lines.map { "        " + $0 })
                }
            case .touches(let seq):
                let fingers = seq.samples.map(\.points.count).max() ?? 0
                let strokes = seq.strokes
                if fingers == 1, !strokes.isEmpty {
                    for stroke in strokes {
                        guard let path = stroke.first, let first = path.first, let last = path.last else { continue }
                        if hypot(last.x - first.x, last.y - first.y) < 0.01 {
                            body.append("        \(coord(first)).tap()")
                        } else {
                            body.append("        \(coord(first)).press(forDuration: 0.05, thenDragTo: \(coord(last)))")
                        }
                    }
                } else {
                    unsupported += 1
                    body.append("        // 녹화한 \(fingers)손가락 터치는 XCUITest로 옮길 수 없습니다. gesturectl run으로 실행하세요.")
                }
            case .wait(let s):
                body.append(String(format: "        Thread.sleep(forTimeInterval: %.2f)", s))
            case .button(let b, _):
                switch b {
                case .home: body.append("        XCUIDevice.shared.press(.home)")
                case .volumeUp: body.append("        XCUIDevice.shared.press(.volumeUp)")
                case .volumeDown: body.append("        XCUIDevice.shared.press(.volumeDown)")
                default:
                    unsupported += 1
                    body.append("        // \(b.label) 버튼은 XCUIDevice로 누를 수 없습니다.")
                }
            case .text(let t):
                body.append("        app.typeText(\(literal(t)))")
            case .orientation(let o):
                body.append("        XCUIDevice.shared.orientation = .\(o.rawValue)")
            case .openURL(let url):
                body.append("        app.open(URL(string: \(literal(url)))!)")
            case .launchApp(let id):
                body.append("        XCUIApplication(bundleIdentifier: \(literal(id))).launch()")
            case .terminateApp(let id):
                body.append("        XCUIApplication(bundleIdentifier: \(literal(id))).terminate()")
            case .expectScreen(let name, _, _):
                body.append("        let shot\(i + 1) = XCTAttachment(screenshot: app.screenshot())")
                body.append("        shot\(i + 1).name = \(literal(name))")
                body.append("        shot\(i + 1).lifetime = .keepAlways")
                body.append("        add(shot\(i + 1)) // 화면 비교는 GestureHub 기준 이미지로 합니다")
            case .captureScreenshot(let name):
                body.append("        let shot\(i + 1) = XCTAttachment(screenshot: app.screenshot())")
                body.append("        shot\(i + 1).name = \(literal(name))")
                body.append("        add(shot\(i + 1))")
            case .shake, .appearance, .location, .push, .privacy, .statusBarOverride, .contentSize, .increaseContrast, .control, .vision:
                unsupported += 1
                body.append("        // 테스트 밖(xcrun simctl·gesturectl)에서 처리할 단계입니다.")
            }
            if step.pauseAfter > 0 {
                body.append(String(format: "        Thread.sleep(forTimeInterval: %.2f)", step.pauseAfter))
            }
            body.append("")
        }
        let launch = bundleID.map { "XCUIApplication(bundleIdentifier: \(literal($0)))" } ?? "XCUIApplication()"
        return """
        // GestureHub에서 내보낸 XCUITest: \(scenario.name)
        // XCUITest로 옮기지 못한 단계: \(unsupported)개 (주석 참고)
        import XCTest

        final class \(name): XCTestCase {
            override func setUpWithError() throws {
                continueAfterFailure = false
            }

            @MainActor
            func test\(identifier(scenario.name))() throws {
                let app = \(launch)
                app.launch()

        \(body.joined(separator: "\n"))
            }
        }

        """
    }

    private static func gestureLines(_ spec: GestureSpec, coord: (NPoint) -> String) -> [String] {
        let fingers = spec.kind.supportsFingerCount ? spec.fingers : 1
        switch spec.kind {
        case .tap where fingers == 1:
            return spec.taps == 2 ? ["\(coord(spec.center)).doubleTap()"]
                : Array(repeating: "\(coord(spec.center)).tap()", count: max(1, spec.taps))
        case .tap where fingers == 2 && spec.taps == 1:
            return ["app.twoFingerTap()"]
        case .longPress where fingers == 1:
            return [String(format: "%@.press(forDuration: %.2f)", coord(spec.center), spec.pressDuration)]
        case .drag where fingers == 1, .dragAndDrop:
            return [String(format: "%@.press(forDuration: %.2f, thenDragTo: %@)", coord(spec.center), max(0.05, spec.holdBefore), coord(spec.end))]
        case .swipe where fingers == 1:
            switch spec.direction {
            case .up: return ["app.swipeUp()"]
            case .down: return ["app.swipeDown()"]
            case .left: return ["app.swipeLeft()"]
            case .right: return ["app.swipeRight()"]
            }
        case .pinch where fingers == 2:
            let scale = spec.endRadius / max(0.001, spec.startRadius)
            return [String(format: "app.pinch(withScale: %.2f, velocity: %@)", scale, scale >= 1 ? "1" : "-1")]
        case .rotate where fingers == 2:
            return [String(format: "app.rotate(%.3f, withVelocity: %.3f)", spec.rotation * .pi / 180,
                           spec.rotation * .pi / 180 / max(0.1, spec.duration))]
        default:
            return []
        }
    }

    public static func identifier(_ s: String) -> String {
        let parts = s.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let joined = parts.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        let ascii = joined.unicodeScalars.filter { $0.isASCII }.map(String.init).joined()
        return ascii.isEmpty ? "Scenario" : ascii
    }

    private static func literal(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
}

// MARK: - 몽키 테스트

public struct MonkeyConfig: Sendable {
    public var bundleID: String
    public var seed: UInt64
    public var count: Int
    /// 시스템 엣지 제스처(홈 등)를 섞을지. 앱 밖으로 나가므로 기본은 끔.
    public var includeEdgeGestures = false
    public var maxFingers = 4

    public init(bundleID: String, seed: UInt64 = UInt64(Date().timeIntervalSince1970), count: Int = 100) {
        self.bundleID = bundleID
        self.seed = seed
        self.count = count
    }
}

public struct MonkeyReport: Sendable {
    public var seed: UInt64
    public var executed: Int
    public var crashed: Bool
    public var crashLog: URL?
    /// 실행한 제스처를 그대로 담은 재현용 시나리오.
    public var reproduction: Scenario
}

/// 같은 시드면 같은 제스처가 나오는 난수(SplitMix64).
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

public enum Monkey {
    public static func randomGesture(_ rng: inout SeededGenerator, config: MonkeyConfig) -> GestureSpec {
        func r(_ lo: Double, _ hi: Double) -> Double { Double.random(in: lo...hi, using: &rng) }
        func point() -> NPoint { NPoint(r(0.1, 0.9), r(0.15, 0.9)) }
        let roll = r(0, 1)
        var spec: GestureSpec
        switch roll {
        case ..<0.35:
            spec = GestureSpec(kind: .tap)
            spec.taps = r(0, 1) < 0.15 ? 2 : 1
            spec.fingers = r(0, 1) < 0.15 ? Int.random(in: 2...config.maxFingers, using: &rng) : 1
        case ..<0.55:
            spec = GestureSpec(kind: .swipe)
            spec.direction = SwipeDirection.allCases.randomElement(using: &rng)!
            spec.fingers = r(0, 1) < 0.2 ? Int.random(in: 2...3, using: &rng) : 1
            spec.distance = r(0.2, 0.6)
        case ..<0.7:
            spec = GestureSpec(kind: .drag)
            spec.end = point()
            spec.duration = r(0.2, 0.8)
        case ..<0.8:
            spec = GestureSpec(kind: .pinch)
            spec.fingers = Int.random(in: 2...config.maxFingers, using: &rng)
            let grow = r(0, 1) < 0.5
            spec.startRadius = grow ? r(0.05, 0.12) : r(0.2, 0.3)
            spec.endRadius = grow ? r(0.2, 0.3) : r(0.05, 0.12)
        case ..<0.88:
            spec = GestureSpec(kind: .longPress)
            spec.pressDuration = r(0.5, 1.5)
        case ..<0.94:
            spec = GestureSpec(kind: .rotate)
            spec.rotation = r(-120, 120)
        default:
            if config.includeEdgeGestures {
                spec = GestureSpec(kind: .edgeSwipe)
                spec.edge = ScreenEdge.allCases.randomElement(using: &rng)!
            } else {
                spec = GestureSpec(kind: .tap)
                spec.fingers = 1
            }
        }
        spec.center = point()
        return spec
    }

    /// 무작위 제스처를 보내며 앱이 살아 있는지 확인한다. 죽으면 멈추고 재현 시나리오를 돌려준다.
    public static func run(runner: GestureRunner, config: MonkeyConfig, cancel: CancellationFlag? = nil,
                           progress: ((Int, GestureSpec) -> Void)? = nil) throws -> MonkeyReport {
        var rng = SeededGenerator(seed: config.seed)
        let udid = runner.controller.udid
        let started = Date()
        var steps: [ScenarioStep] = [ScenarioStep(.launchApp(config.bundleID), pauseAfter: 1.5)]
        try runner.controller.launch(bundleID: config.bundleID)
        Thread.sleep(forTimeInterval: 1.5)
        var crashed = false
        var executed = 0
        for i in 0..<config.count {
            if cancel?.isCancelled == true { break }
            let spec = randomGesture(&rng, config: config)
            progress?(i, spec)
            try runner.play(spec.plan(geometry: runner.controller.geometry), cancel: cancel)
            steps.append(ScenarioStep(.gesture(spec), pauseAfter: 0.3))
            executed = i + 1
            Thread.sleep(forTimeInterval: 0.3)
            if i % 5 == 4 || i == config.count - 1 {
                if !isRunning(bundleID: config.bundleID, udid: udid) {
                    crashed = true
                    break
                }
            }
        }
        let log = crashed ? findCrashLog(bundleID: config.bundleID, since: started) : nil
        return MonkeyReport(seed: config.seed, executed: executed, crashed: crashed, crashLog: log,
                            reproduction: Scenario(name: String(localized: "몽키 재현 (시드 \(config.seed))"), steps: steps))
    }

    public static func isRunning(bundleID: String, udid: String) -> Bool {
        guard let list = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "launchctl", "list"]) else { return true }
        return list.split(separator: "\n").contains { line in
            line.contains("UIKitApplication:\(bundleID)[") && !line.hasPrefix("-")
        }
    }

    static func findCrashLog(bundleID: String, since: Date) -> URL? {
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/DiagnosticReports")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return nil
        }
        return files.filter { url in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            guard date >= since, url.pathExtension == "ips" else { return false }
            let head = (try? String(contentsOf: url, encoding: .utf8).prefix(2000)) ?? ""
            return head.contains(bundleID)
        }.first
    }
}
