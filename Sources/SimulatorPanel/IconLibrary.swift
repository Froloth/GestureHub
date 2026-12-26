import AppKit

/// 패키지에 넣을 수 있는 아이콘 세트. 라이선스는 저장소 루트의 THIRD_PARTY_NOTICES.md에 적는다.
enum IconSet: String, Sendable {
    /// Phosphor Icons (MIT)
    case phosphor
    /// Lucide (ISC)
    case lucide
    /// Tabler Icons (MIT)
    case tabler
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

    /// SwiftPM 리소스 번들(GestureHub_SimulatorPanel.bundle)과 앱 번들 안을 차례로 찾는다.
    /// Bundle.module은 번들이 없으면 앱을 멈추므로 쓰지 않고 직접 찾는다.
    private static func url(for name: String, set: IconSet) -> URL? {
        let subdirectory = "Icons/\(set.rawValue)"
        for bundle in searchBundles {
            if let url = bundle.url(forResource: name, withExtension: "svg", subdirectory: subdirectory) { return url }
        }
        return nil
    }

    private static let searchBundles: [Bundle] = {
        let bundleName = "GestureHub_SimulatorPanel.bundle"
        var dirs: [URL] = []
        if let res = Bundle.main.resourceURL { dirs.append(res) }
        dirs.append(Bundle.main.bundleURL)
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() { dirs.append(exe) }
        var bundles = dirs.compactMap { Bundle(url: $0.appendingPathComponent(bundleName)) }
        bundles.append(Bundle.main)
        return bundles
    }()
}
