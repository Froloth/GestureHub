package import AppKit
import WebKit

/// 보이는 WebKit 세션이 여는 창. 이 앱의 창이므로 종류 `browser`에 든다.
@MainActor
package enum WebKitWindow {
    private static let prefix = "GestureHub.WebKit."

    package static func owns(_ window: NSWindow) -> Bool { window.identifier?.rawValue.hasPrefix(prefix) == true }

    static func find(_ session: String) -> NSWindow? {
        NSApplication.shared.windows.first { $0.identifier?.rawValue == prefix + session }
    }

    /// 창을 닫으면 세션은 남고 페이지만 가려진다. 다시 보이게 한다.
    static func bringForward(_ session: String) {
        find(session)?.makeKeyAndOrderFront(nil)
    }

    static func picture(of session: String) async -> NSImage? {
        let views = find(session)?.contentView?.subviews ?? []
        guard let page = views.lazy.compactMap({ $0 as? WKWebView }).first, page.url != nil else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = false
        return try? await page.takeSnapshot(configuration: configuration)
    }
}
