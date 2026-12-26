import AppKit
@testable import MacPanel
import SwiftUI
import Testing
import Vision

/// Draws a view in a window that is never ordered in.
@MainActor
func drawOffscreen(_ content: some View, size: NSSize, dark: Bool) async throws -> NSBitmapImageRep {
    let view = NSHostingView(rootView: content
        .frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = view
    for _ in 0..<5 {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
    }
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
}

/// What a person reads and can do in the permissions tab, taken from its picture.
@MainActor
@Suite(.serialized)
struct PermissionViewTests {
    private static let style = MacPanelStyle(success: .green, danger: .red)
    private static let app = URL(filePath: "/tmp/Test.app")

    /// The lines of the settings tab, without spaces.
    private func lines(_ state: PermissionsState) async throws -> [String] {
        let model = PermissionsModel(fixture: state, application: Self.app)
        let picture = try await drawOffscreen(PermissionsView(model: model, style: Self.style),
                                              size: NSSize(width: 600, height: 900), dark: false)
        let image = try #require(picture.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["ko-KR", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return try #require(request.results).compactMap { $0.topCandidates(1).first?.string.replacing(" ", with: "") }
    }

    private func has(_ text: String, in lines: [String]) -> Bool {
        lines.contains { $0.contains(text.replacing(" ", with: "")) }
    }

    /// A restart ends the work of the agents, so it is offered only while it can help.
    @Test func aRestartIsOfferedOnlyWhileItHelps() async throws {
        let restart = String(localized: "앱 다시 시작"), settings = String(localized: "시스템 설정 열기")
        let allowed = try await lines(.fixture(.missing, .allowed, [.allowed]))
        #expect(has(settings, in: allowed) && !has(restart, in: allowed), "\(allowed)")
        #expect(has(restart, in: try await lines(.fixture(.allowed, .missing, [.allowed]))))
        #expect(has(restart, in: try await lines(.fixture(.allowed, .needsRestart, [.allowed]))))
    }

    /// Without a browser there is no grant to reset.
    @Test func automationIsResetOnlyWithABrowser() async throws {
        let reset = PermissionsText.resetButton([.automation], asks: false)
        let none = try await lines(.fixture(.missing, .missing))
        #expect(has(String(localized: "자동화 설정 열기"), in: none) && !has(reset, in: none), "\(none)")
        #expect(has(reset, in: try await lines(.fixture(.missing, .missing, [.denied]))))
    }

    /// A button that asks first ends with an ellipsis, and one that acts at once does not.
    @Test func onlyAButtonThatAsksHasAnEllipsis() {
        for service in PermissionService.allCases {
            #expect(PermissionsText.resetButton([service], asks: true).hasSuffix("…"))
            #expect(!PermissionsText.resetButton([service], asks: false).hasSuffix("…"))
        }
        #expect(PermissionsText.resetButton(PermissionService.allCases, asks: true).hasSuffix("…"))
        let names = PermissionService.allCases.map { PermissionsText.resetButton([$0], asks: true) }
        #expect(names[0] == names[1] && names[0] != names[2])
    }

    /// The same in the tab. The reset of everything always asks.
    @Test func theTabShowsWhichResetAsks() async throws {
        func asking(_ state: PermissionsState) async throws -> Int {
            let plain = PermissionService.allCases.map { PermissionsText.resetButton([$0], asks: false) }
                + [String(PermissionsText.resetButton(PermissionService.allCases, asks: true).dropLast())]
            let buttons = try await lines(state).filter { line in
                plain.contains { line.contains($0.replacing(" ", with: "")) }
            }
            #expect(buttons.count == 4, "\(buttons)")
            return buttons.count { $0.hasSuffix("…") || $0.hasSuffix(".") }
        }
        #expect(try await asking(.fixture(.missing, .missing, [.denied])) == 1)
        #expect(try await asking(.fixture(.allowed, .missing, [.denied])) == 2)
        #expect(try await asking(.fixture(.allowed, .allowed, [.allowed])) == 4)
    }

    /// The color of a main action needs an active app, so this reads the choice and not the picture.
    @Test func onlyTheNeededRestartIsTheMainAction() {
        #expect(RestartOffer(.needsRestart) == .main && RestartOffer(.missing) == .plain)
        #expect(RestartOffer(nil) == .plain && RestartOffer(.allowed) == .hidden)
    }

    private func luminance(_ pixel: NSColor?) -> Double {
        guard let color = pixel?.usingColorSpace(.sRGB) else { return 0 }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent].map { part in
            part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }

    /// The text of every badge against its background. The colored symbol is to its left.
    @Test(arguments: [false, true])
    func theTextOfABadgeIsReadable(dark: Bool) async throws {
        let badges = [AccessStatus.allowed, .needsRestart, .missing].map { PermissionBadge($0, style: Self.style) }
            + [AutomationStatus.denied, .notAsked, .notRunning, .failed(1)]
            .map { PermissionBadge($0, style: Self.style) }
        for badge in badges {
            let size = NSSize(width: 260, height: 30)
            let row = HStack(spacing: 0) { badge; Spacer() }
            let rep = try await drawOffscreen(row, size: size, dark: dark)
            let left = 30 * rep.pixelsWide / Int(size.width)
            let back = luminance(rep.colorAt(x: rep.pixelsWide - 2, y: 2))
            var best = 1.0
            for x in left..<rep.pixelsWide {
                for y in 0..<rep.pixelsHigh {
                    let ink = luminance(rep.colorAt(x: x, y: y))
                    best = max(best, (max(ink, back) + 0.05) / (min(ink, back) + 0.05))
                }
            }
            #expect(best >= 4.5, "\(badge.text): \(best)")
        }
    }

    @Test func aBrowserWithoutAnIconKeepsItsPlace() async throws {
        #expect(MacPanelText.icon("no.such.browser") == nil)
        for id in ["com.apple.Safari", "no.such.browser"] {
            #expect(NSHostingView(rootView: BrowserIcon(id: id)).fittingSize == NSSize(width: 18, height: 18))
        }
        let icon = BrowserIcon(id: "no.such.browser")
        let rep = try await drawOffscreen(icon, size: NSSize(width: 18, height: 18), dark: false)
        let middle = (0..<rep.pixelsHigh).map { rep.colorAt(x: rep.pixelsWide / 2, y: $0)?.description ?? "" }
        #expect(Set(middle).count > 2)
    }

    private func dragView(in view: NSView) -> AppDragView? {
        view as? AppDragView ?? view.subviews.lazy.compactMap { dragView(in: $0) }.first
    }

    /// AppKit gets the mouse although SwiftUI disabled the form.
    @Test(arguments: [false, true])
    func theAppIsNotDraggedDuringARestart(disabled: Bool) throws {
        let host = NSHostingView(rootView: AppPill(app: Self.app).disabled(disabled))
        host.layoutSubtreeIfNeeded()
        let view = try #require(dragView(in: host))
        var drags = 0
        view.begin = { _, _ in drags += 1 }
        view.mouseDragged(with: try #require(NSEvent.mouseEvent(
            with: .leftMouseDragged, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        )))
        #expect(drags == (disabled ? 0 : 1))
    }
}
