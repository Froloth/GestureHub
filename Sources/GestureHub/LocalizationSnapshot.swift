import AppKit
import SwiftUI
import GestureKit

/// `--l10n-snapshot <폴더>`: 번역 확인용. 메인 창과 설정 창을 화면 밖에서 그려 PNG로 저장하고 끝낸다.
/// 언어는 `-AppleLanguages '(en)'`처럼 실행 인자로 고른다. 실제 마우스와 화면 앞 창은 쓰지 않는다.
@MainActor
enum LocalizationSnapshot {
    static func runIfRequested(model: AppModel) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--l10n-snapshot"), i + 1 < args.count else { return false }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            }
            for _ in 0..<80 where model.controller == nil { try? await Task.sleep(for: .milliseconds(100)) }
            model.inspectorShown = true
            try? await Task.sleep(for: .seconds(3))
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
               let view = window.contentView?.superview ?? window.contentView {
                write(render(view), to: dir.appendingPathComponent("main.png"))
            }
            let themes = ThemeStore.shared
            // 인스펙터는 창 캡처에서 유리 재질이 그려지지 않아 탭마다 따로 그린다.
            let savedInspectorTab = model.inspectorTab
            for tab in InspectorTab.allCases {
                model.inspectorTab = tab
                await renderOffscreen(Inspector()
                    .environmentObject(model)
                    .environmentObject(themes)
                    .themed(themes.current, translucency: 0)
                    .frame(width: 380, height: 900)
                    .background(Color(nsColor: .windowBackgroundColor)),
                    to: dir.appendingPathComponent("inspector-\(tab.rawValue).png"))
            }
            model.inspectorTab = savedInspectorTab
            let savedTab = UserDefaults.standard.string(forKey: SettingsTab.storageKey)
            for tab in [SettingsTab.general, .theme, .advanced] {
                UserDefaults.standard.set(tab.rawValue, forKey: SettingsTab.storageKey)
                let host = NSHostingView(rootView: SettingsView()
                    .environmentObject(model)
                    .environmentObject(WorkspaceCoordinator.shared)
                    .environmentObject(themes)
                    .themed(themes.current, translucency: 0))
                let size = host.fittingSize
                let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: size.width, height: size.height),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                window.orderBack(nil)
                window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
                try? await Task.sleep(for: .milliseconds(600))
                write(render(host), to: dir.appendingPathComponent("settings-\(tab.rawValue).png"))
                window.orderOut(nil)
            }
            UserDefaults.standard.set(savedTab, forKey: SettingsTab.storageKey)
            print("L10N 저장: \(dir.path)")
            exit(0)
        }
        return true
    }

    private static func renderOffscreen<V: View>(_ view: V, to url: URL) async {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        try? await Task.sleep(for: .milliseconds(600))
        write(render(host), to: url)
        window.orderOut(nil)
    }

    private static func render(_ view: NSView) -> Data? {
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func write(_ data: Data?, to url: URL) {
        if let data { try? data.write(to: url) }
    }
}
