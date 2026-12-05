import Foundation
import CoreGraphics
import IOSurface
import SimBridge

/// 시뮬레이터 안에서 실행하는 도우미(SimHelper/GestureHubSimHelper)의 위치.
public enum SimHelper {
    public static var path: String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["GESTUREHUB_SIM_HELPER"], !env.isEmpty { candidates.append(env) }
        if let resources = Bundle.main.resourceURL { candidates.append(resources.appendingPathComponent("GestureHubSimHelper").path) }
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        candidates.append(exe.appendingPathComponent("GestureHubSimHelper").path)
        candidates.append(exe.deletingLastPathComponent().appendingPathComponent("Resources/GestureHubSimHelper").path)
        // 개발 중(swift run·swift test): 저장소의 SimHelper/build.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(repo.appendingPathComponent("SimHelper/build/GestureHubSimHelper").path)
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    static func run(udid: String, _ args: [String]) throws -> String {
        guard let path else {
            throw GestureHubError("GestureHubSimHelper를 찾지 못했습니다. SimHelper/build.sh로 빌드하세요")
        }
        return try Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, path] + args)
    }
}

extension DeviceController {
    /// 화면이 두 개 이상 붙은 접는 기기인지. 기기 카탈로그가 hinge: false로 막으면 화면이 둘이어도 아니다.
    public var isFoldable: Bool {
        if profile.hinge == false { return false }
        return session.integratedDisplays().count >= 2
    }

    public var displays: [GHDisplayInfo] { session.integratedDisplays() }

    /// 힌지를 position(0 닫힘 ~ 1 완전히 펼침)까지 움직이고, 켜진 화면으로 미러링·입력 대상을 옮긴다.
    public func setHinge(position: Double, duration: Double = 0.4) throws {
        guard isFoldable else { throw GestureHubError("\(name)은(는) 접는 기기가 아닙니다") }
        let target = min(1, max(0, position))
        try SimHelper.run(udid: udid, ["hinge", String(format: "%.4f", target), String(format: "%.3f", max(0, duration))])
        hingePosition = target
        // 화면 전환 애니메이션이 끝나 이전 화면이 꺼질 때까지(최대 3초) 기다렸다가 켜진 화면으로 옮긴다.
        let sizes = displays.map { (id: $0.screenID, area: $0.pixelSize.width * $0.pixelSize.height) }
        let expected = target >= 0.5 ? sizes.max { $0.area < $1.area }?.id : sizes.min { $0.area < $1.area }?.id
        let deadline = Date().addingTimeInterval(3)
        repeat {
            Thread.sleep(forTimeInterval: 0.25)
            if let lit = followLitDisplay(), lit == expected { break }
        } while Date() < deadline
    }

    /// 접는 기기에서 내용이 그려지고 있는(켜진) 화면을 골라 미러링 대상으로 삼는다. 고른 screenID를 돌려준다.
    @discardableResult
    public func followLitDisplay() -> UInt32? {
        let candidates = displays
        guard candidates.count >= 2 else { return nil }
        let current = session.currentScreenID()
        var levels: [UInt32: Double] = [:]
        for display in candidates {
            guard let surface = session.copyFramebufferSurface(forScreenID: display.screenID),
                  let image = SurfaceImage.cgImage(from: surface) else { continue }
            levels[display.screenID] = Self.meanBrightness(image)
        }
        guard let best = levels.max(by: { $0.value < $1.value }) else { return nil }
        // 꺼진 화면은 완전히 검다(0.000). 힌지가 움직이는 동안에는 두 화면 모두 내용이 있을 수 있으므로,
        // 지금 화면이 실제로 꺼졌을 때만 옮긴다. 밝기만 비교해 옮기면 어두운 앱에서 화면이 오락가락했다.
        let currentLevel = levels[current] ?? 0
        guard best.key != current, currentLevel < Self.offThreshold, best.value >= Self.offThreshold else { return current }
        session.selectScreenID(best.key)
        return best.key
    }

    /// 화면별 평균 밝기(디버그용).
    public func displayBrightness() -> [(screenID: UInt32, brightness: Double)] {
        displays.compactMap { display in
            guard let surface = session.copyFramebufferSurface(forScreenID: display.screenID),
                  let image = SurfaceImage.cgImage(from: surface) else { return nil }
            return (display.screenID, Self.meanBrightness(image))
        }
    }

    /// 이보다 어두우면 꺼진 화면으로 본다(꺼진 화면은 0.000, 검은 배경 앱도 상태 막대·글자로 이보다 밝다).
    static let offThreshold = 0.002

    /// 화면의 평균 밝기(0~1). 꺼진 화면은 0에 가깝다.
    static func meanBrightness(_ image: CGImage) -> Double {
        let w = 32, h = 32
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0
        for i in stride(from: 0, to: pixels.count, by: 4) { sum += Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]) }
        return Double(sum) / Double(w * h * 3 * 255)
    }
}
