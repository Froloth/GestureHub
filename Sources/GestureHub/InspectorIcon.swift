import SwiftUI
import AppKit
import GestureKit

// 외부 아이콘 세트(SVG)를 SF Symbol처럼 쓰기 위한 작은 도우미.
// - 파일 위치: Sources/GestureHub/Resources/Icons/<세트>/<이름>.svg
// - 템플릿 이미지로 그리므로 foregroundStyle·tint·다크 모드를 그대로 따른다.
// - 파일을 찾지 못하면 fallback SF Symbol을 그린다. 아이콘을 아직 넣지 않았어도 화면이 비지 않는다.

/// 패키지에 넣을 수 있는 아이콘 세트. 라이선스는 저장소 루트의 THIRD_PARTY_NOTICES.md에 적는다.
enum IconSet: String, Sendable {
    /// Phosphor Icons (MIT)
    case phosphor
    /// Lucide (ISC)
    case lucide
    /// Tabler Icons (MIT)
    case tabler
}

extension GestureKind {
    /// Phosphor 아이콘 이름(제스처 탭과 시나리오 단계에서 같은 세트를 쓴다).
    var phosphorIcon: String {
        switch self {
        case .tap: return "hand-tap"
        case .longPress: return "hand-pointing"
        case .drag: return "hand-grabbing"
        case .swipe: return "hand-swipe-right"
        case .pinch: return "arrows-out-simple"
        case .rotate: return "arrow-clockwise"
        case .pinchRotate: return "arrows-clockwise"
        case .edgeSwipe: return "arrow-line-up"
        case .dragAndDrop: return "arrow-square-in"
        }
    }
}

extension HardwareButton {
    /// Lucide 아이콘 이름(기기 탭).
    var lucideIcon: String {
        switch self {
        case .home: return "house"
        case .lock: return "lock"
        case .side: return "power"
        case .siri: return "audio-waveform"
        case .volumeUp: return "volume-2"
        case .volumeDown: return "volume-1"
        case .applePay: return "wallet"
        }
    }
}

extension RemoteButton {
    /// Lucide 아이콘 이름(Siri Remote).
    var lucideIcon: String {
        switch self {
        case .up: return "chevron-up"
        case .down: return "chevron-down"
        case .left: return "chevron-left"
        case .right: return "chevron-right"
        case .select: return "circle-dot"
        case .back: return "undo-2"
        case .playPause: return "play"
        case .home: return "tv"
        }
    }
}

/// SVG 아이콘 하나. 크기는 옆 글자와 맞추도록 포인트로 준다.
struct AppIcon: View {
    let name: String
    var set: IconSet = .phosphor
    /// SVG가 없을 때 대신 그릴 SF Symbol.
    var fallback: String? = nil
    var size: CGFloat = 16

    var body: some View {
        if let image = IconLibrary.image(name, set: set) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else if let fallback {
            Image(systemName: fallback)
                .font(.system(size: size * 0.94, weight: .regular))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// SVG를 찾아 템플릿 NSImage로 읽고 기억해 둔다.
@MainActor
enum IconLibrary {
    private static var cache: [String: NSImage?] = [:]

    static func image(_ name: String, set: IconSet) -> NSImage? {
        let key = "\(set.rawValue)/\(name)"
        if let hit = cache[key] { return hit }
        var image: NSImage?
        if let url = url(for: name, set: set), let loaded = NSImage(contentsOf: url) {
            loaded.isTemplate = true
            image = loaded
        }
        cache[key] = image
        return image
    }

    /// SwiftPM 리소스 번들(GestureHub_GestureHub.bundle)과 앱 번들 안을 차례로 찾는다.
    /// Bundle.module은 번들이 없으면 앱을 멈추므로 쓰지 않고 직접 찾는다.
    private static func url(for name: String, set: IconSet) -> URL? {
        let subdirectory = "Icons/\(set.rawValue)"
        for bundle in searchBundles {
            if let url = bundle.url(forResource: name, withExtension: "svg", subdirectory: subdirectory) { return url }
        }
        return nil
    }

    private static let searchBundles: [Bundle] = {
        let bundleName = "GestureHub_GestureHub.bundle"
        var dirs: [URL] = []
        if let res = Bundle.main.resourceURL { dirs.append(res) }
        dirs.append(Bundle.main.bundleURL)
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() { dirs.append(exe) }
        var bundles = dirs.compactMap { Bundle(url: $0.appendingPathComponent(bundleName)) }
        bundles.append(Bundle.main)
        return bundles
    }()
}
