import Testing
import Foundation
import CoreGraphics
import SimBridge
@testable import GestureCore
@testable import SimulatorEngine
@testable import GestureKit

private let screen = CGSize(width: 400, height: 800)

private func element(_ index: Int, _ role: String = "Button", label: String = "", identifier: String = "", value: String = "",
                     frame: CGRect = CGRect(x: 10, y: 10, width: 100, height: 40), depth: Int = 1) -> SimulatorAXElement {
    SimulatorAXElement(index: index, role: role, label: label, identifier: identifier, value: value,
                       frame: frame, screenSize: screen, depth: depth, enabled: true, actions: ["AXPress"])
}

private func snapshot(_ labels: [String], udid: String = "SIM-1") -> SimulatorAXSnapshot {
    let elements = labels.enumerated().map { i, l in
        // 위치와 상관없는 프레임이라 줄 내용은 label로만 달라진다.
        element(i, "StaticText", label: l, frame: CGRect(x: 0, y: 0, width: 200, height: 20))
    }
    return SimulatorAXSnapshot(udid: udid, screenSize: screen, elements: elements)
}

// MARK: Query

@Test func queryMatchesSubstringCaseInsensitivelyByDefault() {
    let e = element(3, label: "Sign In", identifier: "login.submit", value: "ready")
    #expect(SimulatorAXQuery(label: "sign").matches(e))
    #expect(SimulatorAXQuery(identifier: "SUBMIT").matches(e))
    #expect(SimulatorAXQuery(value: "read").matches(e))
    #expect(SimulatorAXQuery(text: "login").matches(e))
    #expect(!SimulatorAXQuery(label: "register").matches(e))
}

@Test func exactQueryRequiresWholeMatch() {
    let e = element(0, label: "Sign In")
    #expect(SimulatorAXQuery(label: "sign in", exact: true).matches(e))
    #expect(!SimulatorAXQuery(label: "Sign", exact: true).matches(e))
}

@Test func queryCombinesConditionsAndIgnoresAXPrefixOnRole() {
    let e = element(5, "Button", label: "OK")
    #expect(SimulatorAXQuery(label: "OK", role: "AXButton", exact: true).matches(e))
    #expect(SimulatorAXQuery(role: "button", index: 5).matches(e))
    #expect(!SimulatorAXQuery(role: "button", index: 4).matches(e))
    #expect(!SimulatorAXQuery(label: "OK", role: "StaticText").matches(e))
}

@Test func emptyQueryMatchesNothing() {
    let q = SimulatorAXQuery(label: "  ")
    #expect(q.isEmpty)
    #expect(!q.matches(element(0, label: "anything")))
}

@Test func filterPrefersVisibleElements() {
    let hidden = element(0, label: "Go", frame: CGRect(x: 0, y: 900, width: 50, height: 50))
    let partial = element(1, label: "Go", frame: CGRect(x: 380, y: 10, width: 50, height: 50))
    let full = element(2, label: "Go", frame: CGRect(x: 10, y: 10, width: 50, height: 50))
    #expect(SimulatorAXQuery(label: "go").filter([hidden, partial, full]).map(\.index) == [2, 1, 0])
}

// MARK: Geometry

@Test func insideOffScreenAndNormalizedCenter() {
    let e = element(0, frame: CGRect(x: 100, y: 200, width: 200, height: 100))
    #expect(e.inside)
    #expect(!e.offScreen)
    #expect(e.center == CGPoint(x: 200, y: 250))
    #expect(abs(e.normalizedCenter.x - 0.5) < 1e-9)
    #expect(abs(e.normalizedCenter.y - 0.3125) < 1e-9)

    let partly = element(1, frame: CGRect(x: 350, y: 0, width: 100, height: 50))
    #expect(!partly.inside)
    #expect(!partly.offScreen)
    #expect(partly.summaryLine.contains("[partly off screen]"))

    let gone = element(2, frame: CGRect(x: 0, y: 820, width: 100, height: 50))
    #expect(gone.offScreen)
    #expect(gone.summaryLine.hasSuffix("[off screen]"))

    // 화면 크기를 모르면 가운데를 쓴다.
    let unknown = SimulatorAXElement(index: 0, role: "Button", frame: CGRect(x: 0, y: 0, width: 10, height: 10), screenSize: .zero)
    #expect(unknown.normalizedCenter == .center)
}

@Test func elementIsCodableRoundTrip() throws {
    let e = element(7, label: "Name", identifier: "field.name", value: "Kim")
    let back = try JSONDecoder().decode(SimulatorAXElement.self, from: JSONEncoder().encode(e))
    #expect(back == e)
    #expect(Set([e, back]).count == 1)
}

// MARK: Delta

@Test func firstDescribeIsFullThenNoChange() {
    let store = SimulatorAXDeltaStore()
    let snap = snapshot(["A", "B", "C", "D", "E"])
    let first = store.describe(snapshot: snap, client: "agent", full: false)
    #expect(first == snap.fullText)
    #expect(first.contains("[0] "))
    #expect(store.describe(snapshot: snap, client: "agent") == SimulatorAXDeltaStore.noChange)
}

@Test func smallChangesProduceCompactDelta() {
    let store = SimulatorAXDeltaStore()
    let labels = (0..<10).map { "Row \($0)" }
    _ = store.describe(snapshot: snapshot(labels), client: "agent")

    var changed = labels
    changed[2] = "Row two edited"
    let modified = store.describe(snapshot: snapshot(changed), client: "agent")
    #expect(modified.contains("~ [2→2]"))
    #expect(modified.contains("Row two edited"))
    #expect(!modified.contains("Row 5"))

    var appended = changed
    appended.append("Row new")
    let added = store.describe(snapshot: snapshot(appended), client: "agent")
    #expect(added.contains("+ [10]"))

    let removed = store.describe(snapshot: snapshot(Array(appended.dropFirst())), client: "agent")
    #expect(removed.contains("- [0]"))
}

@Test func largeChangeFallsBackToFullText() {
    let store = SimulatorAXDeltaStore()
    _ = store.describe(snapshot: snapshot((0..<10).map { "Old \($0)" }), client: "agent")
    // 10줄 중 5줄(50%)이 바뀌면 전체 글을 돌려준다.
    let next = snapshot((0..<10).map { $0 < 5 ? "New \($0)" : "Old \($0)" })
    #expect(store.describe(snapshot: next, client: "agent") == next.fullText)
}

@Test func fullFlagResetsBaselineAndClientsAreIndependent() {
    let store = SimulatorAXDeltaStore()
    let a = snapshot((0..<10).map { "Item \($0)" })
    var bLabels = (0..<10).map { "Item \($0)" }
    bLabels[9] = "Item nine changed"
    let b = snapshot(bLabels)

    _ = store.describe(snapshot: a, client: "one")
    #expect(store.describe(snapshot: b, client: "one", full: true) == b.fullText)
    #expect(store.describe(snapshot: b, client: "one") == SimulatorAXDeltaStore.noChange)

    // 다른 클라이언트·다른 기기는 기준을 따로 둔다.
    #expect(store.describe(snapshot: b, client: "two") == b.fullText)
    #expect(store.describe(snapshot: snapshot(bLabels, udid: "SIM-2"), client: "one") == snapshot(bLabels, udid: "SIM-2").fullText)

    store.reset(client: "one", udid: "SIM-1")
    #expect(store.describe(snapshot: b, client: "one") == b.fullText)
    store.reset(client: "one")
    #expect(store.describe(snapshot: snapshot(bLabels, udid: "SIM-2"), client: "one") == snapshot(bLabels, udid: "SIM-2").fullText)
}

@Test func deltaStoreIsThreadSafe() {
    let store = SimulatorAXDeltaStore(capacity: 8)
    DispatchQueue.concurrentPerform(iterations: 200) { i in
        _ = store.describe(snapshot: snapshot(["\(i % 7)"], udid: "SIM-\(i % 5)"), client: "c\(i % 3)")
        if i % 17 == 0 { store.reset(client: "c\(i % 3)") }
    }
}

// MARK: Redaction (fail-closed)

private func r(_ status: GHSimAXStatus, _ value: Any? = nil) -> GHSimAXResult {
    GHSimAXResult(status: status, value: value, diagnostic: nil)
}

@Test func valueGateOnlyOpensForClearNonSecureContent() {
    let clear = r(.OK, NSNumber(value: false))
    #expect(GHSimAXValueGate(.clear, clear, r(.OK, "AXTextField")) == .OK)
    #expect(GHSimAXValueGate(.clear, clear, r(.nil)) == .OK)
    // 보호 여부를 모르거나 보호됨.
    #expect(GHSimAXValueGate(.unknown, clear, r(.nil)) == .redacted)
    #expect(GHSimAXValueGate(.protected, clear, r(.nil)) == .redacted)
    #expect(GHSimAXValueGate(.clear, r(.OK, NSNumber(value: true)), r(.nil)) == .redacted)
    // 보호 여부를 읽지 못함.
    #expect(GHSimAXValueGate(.clear, r(.unsupportedSelector), r(.nil)) == .redacted)
    #expect(GHSimAXValueGate(.clear, r(.exception), r(.nil)) == .redacted)
    #expect(GHSimAXValueGate(.clear, r(.OK, "not a number"), r(.nil)) == .redacted)
    // 보안 입력란, 보조 역할을 읽지 못함.
    #expect(GHSimAXValueGate(.clear, clear, r(.OK, "AXSecureTextField")) == .redacted)
    #expect(GHSimAXValueGate(.clear, clear, r(.unsupportedABI)) == .redacted)
    #expect(GHSimAXValueGate(.clear, clear, r(.OK, NSNumber(value: 1))) == .redacted)
}

@Test func redactedOrSecureValuesBecomeEmpty() {
    #expect(SimulatorAXRedaction.value(from: r(.OK, "hello"), subrole: "TextField") == ("hello", false))
    #expect(SimulatorAXRedaction.value(from: r(.OK, NSNumber(value: 0.5)), subrole: "") == ("0.5", false))
    #expect(SimulatorAXRedaction.value(from: r(.redacted), subrole: "") == ("", true))
    // 어댑터가 값을 돌려줘도 보안 입력란이면 숨긴다.
    #expect(SimulatorAXRedaction.value(from: r(.OK, "hunter2"), subrole: "SecureTextField") == ("", true))
    #expect(SimulatorAXRedaction.value(from: r(.OK, "hunter2"), subrole: "AXSecureTextField") == ("", true))
    #expect(SimulatorAXRedaction.value(from: r(.invalidResult), subrole: "") == ("", false))
    #expect(SimulatorAXRedaction.value(from: r(.nil), subrole: "") == ("", false))
}

@Test func adapterRejectsNonSimDevice() {
    #expect(throws: (any Error).self) { try GHSimAXAdapter(forDevice: NSObject()) }
}

// MARK: Guides

private func blankImage(width: Int, height: Int) throws -> CGImage {
    let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(ctx.makeImage())
}

private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> (UInt8, UInt8, UInt8) {
    let ctx = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    // 메모리 첫 행이 이미지 맨 위 행이다.
    let o = (y * image.width + x) * 4
    return (data[o], data[o + 1], data[o + 2])
}

@Test func guideRendererKeepsSizeAndDrawsBoxesAndGrid() throws {
    // 400×800pt 화면을 3배 이미지(1200×2400)로.
    let base = try blankImage(width: 1200, height: 2400)
    let elements = [
        element(0, frame: CGRect(x: 100, y: 100, width: 200, height: 100)),
        element(1, frame: CGRect(x: 0, y: 900, width: 100, height: 100)), // 화면 밖: 그리지 않는다.
    ]
    let out = try SimulatorAXGuideRenderer.drawGuides(on: base, elements: elements, gridStep: 100)
    #expect(out.width == 1200)
    #expect(out.height == 2400)

    // 상자 오른쪽 아래 모서리 근처(포인트 300,200 → 픽셀 900,600)는 선 색.
    let edge = try pixel(out, 898, 599)
    #expect(edge.0 > 128 || edge.1 > 128 || edge.2 > 128)
    // 상자 안쪽 가운데는 그대로 검정(격자선이 지나지 않는 곳).
    let insideBox = try pixel(out, 750, 450)
    #expect(insideBox == (0, 0, 0))
    // 격자: x=100pt(300px) 세로선.
    let grid = try pixel(out, 300, 1500)
    #expect(grid.0 > 0)
}

@Test func guideRendererWithoutElementsReturnsSameSize() throws {
    let base = try blankImage(width: 30, height: 60)
    let out = try SimulatorAXGuideRenderer.drawGuides(on: base, elements: [])
    #expect(out.width == 30 && out.height == 60)
    #expect(try pixel(out, 15, 30) == (0, 0, 0))
}

// MARK: Guide contrast (WCAG 2.1) and badge stacking

@Test func wcagContrastMathMatchesReferenceValues() {
    // 검정·흰색은 21:1, 같은 색은 1:1, 중간 회색(#777777)은 흰색 대비 4.48:1(WCAG 참고값).
    #expect(abs(SimulatorAXGuideColor.black.contrastRatio(with: .white) - 21) < 0.001)
    #expect(abs(SimulatorAXGuideColor.white.contrastRatio(with: .white) - 1) < 0.001)
    let gray = SimulatorAXGuideColor(119.0 / 255, 119.0 / 255, 119.0 / 255)
    #expect(abs(gray.contrastRatio(with: .white) - 4.48) < 0.01)
    // 예전 흰 숫자 + 주황 바탕은 AA에 못 미쳤다(회귀 기준).
    let orange = SimulatorAXGuideColor(1.00, 0.60, 0.00)
    #expect(orange.contrastRatio(with: .white) < 4.5)
}

@Test func everyGuidePaletteEntryMeetsWCAGAAContrast() {
    let swatches = SimulatorAXGuideRenderer.swatches
    #expect(!swatches.isEmpty)
    #expect(swatches.count == SimulatorAXGuideRenderer.palette.count)
    for (i, s) in swatches.enumerated() {
        let ratio = s.contrastRatio
        print(String(format: "AX guide swatch %d fill=(%.2f, %.2f, %.2f) label=%@ contrast=%.2f:1",
                     i, s.fill.red, s.fill.green, s.fill.blue, s.label == .black ? "black" : "white", ratio))
        #expect(ratio >= SimulatorAXGuideRenderer.minimumLabelContrast, "swatch \(i) contrast \(ratio)")
        // 고른 글자색이 두 후보 중 대비가 큰 쪽이다.
        let other: SimulatorAXGuideColor = s.label == .black ? .white : .black
        #expect(ratio >= s.fill.contrastRatio(with: other))
    }
    // 어느 index든 팔레트 안의 색을 쓴다(음수 포함).
    #expect(SimulatorAXGuideRenderer.swatch(for: -3) == swatches[3])
    #expect(SimulatorAXGuideRenderer.swatch(for: 9) == swatches[1])
}

private func pairwiseDisjoint(_ rects: [CGRect]) -> Bool {
    for i in rects.indices {
        for j in rects.indices where j > i {
            let a = rects[i], b = rects[j]
            if a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY { return false }
        }
    }
    return true
}

@Test func coincidentBadgesAreStackedWithoutOverlapInsideCanvas() {
    let canvas = CGSize(width: 300, height: 200)
    // 다섯 개가 같은 좌상단, 둘은 1pt 차이, 하나는 오른쪽 아래 구석(밖으로 밀려야 함).
    let anchors = Array(repeating: CGPoint(x: 10, y: 10), count: 5)
        + [CGPoint(x: 11, y: 11), CGPoint(x: 12, y: 10), CGPoint(x: 295, y: 195)]
    let sizes = Array(repeating: CGSize(width: 24, height: 16), count: anchors.count)
    let rects = SimulatorAXGuideRenderer.layoutBadges(anchors: anchors, sizes: sizes, canvas: canvas, gap: 1)
    #expect(rects.count == anchors.count)
    #expect(!rects.isEmpty)
    #expect(pairwiseDisjoint(rects))
    let bounds = CGRect(origin: .zero, size: canvas)
    for r in rects { #expect(bounds.contains(r), "\(r) leaves the canvas") }
    // 첫 번호표는 원래 자리(요소 좌상단)를 지킨다.
    #expect(rects[0].origin == CGPoint(x: 10, y: 10))
    // 구석 번호표는 캔버스 안으로 당겨진다.
    #expect(rects[7].maxX <= 300 && rects[7].maxY <= 200)
}

@Test func badgeLayoutWrapsToNextRowWhenRowIsFull() {
    // 한 줄에 세 개만 들어가는 좁은 캔버스에 같은 자리 번호표 일곱 개.
    let canvas = CGSize(width: 80, height: 120)
    let anchors = Array(repeating: CGPoint(x: 0, y: 0), count: 7)
    let sizes = Array(repeating: CGSize(width: 25, height: 15), count: 7)
    let rects = SimulatorAXGuideRenderer.layoutBadges(anchors: anchors, sizes: sizes, canvas: canvas, gap: 1)
    #expect(rects.count == 7)
    #expect(pairwiseDisjoint(rects))
    #expect(Set(rects.map(\.minY)).count >= 3)
    for r in rects { #expect(CGRect(origin: .zero, size: canvas).contains(r)) }
}

/// 렌더한 이미지를 한 번 읽어 (x, y: 위에서부터) 픽셀을 꺼낸다.
private struct Raster {
    let width: Int, height: Int
    let bytes: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(ok)
        bytes = buffer
    }

    func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let o = (y * width + x) * 4
        return (Int(bytes[o]), Int(bytes[o + 1]), Int(bytes[o + 2]))
    }

    func matches(_ x: Int, _ y: Int, _ c: SimulatorAXGuideColor, tolerance: Int = 3) -> Bool {
        let p = rgb(x, y)
        return abs(p.0 - Int((c.red * 255).rounded())) <= tolerance && abs(p.1 - Int((c.green * 255).rounded())) <= tolerance
            && abs(p.2 - Int((c.blue * 255).rounded())) <= tolerance
    }
}

@Test func renderedOverlappingBadgesDoNotOccludeEachOtherAndUseContrastingDigits() throws {
    // 400×800pt 화면, 3배 이미지. 중첩 요소 여섯 개: 같은 좌상단(부모·자식·손자), 1pt 어긋난 형제, 화면 오른쪽 끝 요소.
    let base = try blankImage(width: 1200, height: 2400)
    let elements = [
        element(0, "Window", frame: CGRect(x: 0, y: 0, width: 400, height: 800), depth: 0),
        element(1, "Group", frame: CGRect(x: 0, y: 0, width: 400, height: 200), depth: 1),
        element(2, "Button", frame: CGRect(x: 0, y: 0, width: 120, height: 44), depth: 2),
        element(3, "StaticText", frame: CGRect(x: 1, y: 1, width: 100, height: 20), depth: 3),
        element(4, "Image", frame: CGRect(x: 2, y: 0, width: 30, height: 30), depth: 3),
        element(11, "Button", frame: CGRect(x: 390, y: 790, width: 10, height: 10), depth: 1),
    ]
    let badges = SimulatorAXGuideRenderer.badges(for: elements, imageWidth: base.width, imageHeight: base.height)
    #expect(badges.count == elements.count)
    #expect(!badges.isEmpty)
    #expect(pairwiseDisjoint(badges.map(\.rect)))
    let canvas = CGRect(x: 0, y: 0, width: base.width, height: base.height)
    for b in badges { #expect(canvas.contains(b.rect)) }

    let out = try SimulatorAXGuideRenderer.drawGuides(on: base, elements: elements)
    let raster = try Raster(out)
    for b in badges {
        // 번호표 안쪽 여백(좌상단에서 2px 안쪽)은 끝까지 그 번호표의 바탕색이다. 다른 번호표·상자 선이 덮지 않았다.
        let x = Int(b.rect.minX) + 2, y = Int(b.rect.minY) + 2
        #expect(raster.matches(x, y, b.swatch.fill), "badge \(b.index) corner was overdrawn: \(raster.rgb(x, y))")
        // 숫자는 고른 글자색(검정·흰색)으로 실제로 그려졌다.
        var glyphPixels = 0
        for py in Int(b.rect.minY)..<Int(b.rect.maxY) {
            for px in Int(b.rect.minX)..<Int(b.rect.maxX) where raster.matches(px, py, b.swatch.label, tolerance: 8) { glyphPixels += 1 }
        }
        #expect(glyphPixels > 0, "badge \(b.index) has no digit pixels in its label color")
        #expect(b.swatch.contrastRatio >= 4.5)
    }
}

// MARK: Inspection helpers (no device input)

@Test func hitCandidatesPreferDeepestSmallestElement() {
    let elements = [
        element(0, "Window", frame: CGRect(x: 0, y: 0, width: 400, height: 800), depth: 0),
        element(1, "Group", frame: CGRect(x: 0, y: 0, width: 400, height: 200), depth: 1),
        element(2, "Button", label: "OK", frame: CGRect(x: 10, y: 10, width: 100, height: 40), depth: 2),
        element(3, "Image", frame: CGRect(x: 300, y: 300, width: 40, height: 40), depth: 2),
    ]
    let snap = SimulatorAXSnapshot(udid: "SIM", screenSize: screen, elements: elements)
    let hits = snap.hitCandidates(at: CGPoint(x: 20, y: 20))
    #expect(!hits.isEmpty)
    #expect(hits.map(\.index) == [2, 1, 0])
    #expect(snap.hitCandidates(at: CGPoint(x: 500, y: 20)).isEmpty)
}

@Test func resolveFindsSameTargetAfterReorderAndRejectsChangedOrAmbiguous() throws {
    let ok = element(2, label: "OK", identifier: "ok", frame: CGRect(x: 10, y: 10, width: 100, height: 40))
    // 앞에 요소가 하나 끼어 번호가 밀렸다.
    let moved = SimulatorAXSnapshot(udid: "SIM", screenSize: screen, elements: [
        element(0, "Window", frame: CGRect(x: 0, y: 0, width: 400, height: 800)),
        element(1, "StaticText", label: "New"),
        element(2, "StaticText", label: "Other"),
        element(3, label: "OK", identifier: "ok", frame: CGRect(x: 10.5, y: 10, width: 100, height: 40)),
    ])
    #expect(try moved.resolve(ok).index == 3)
    // 위치가 바뀌었다(2pt 넘게).
    let shifted = SimulatorAXSnapshot(udid: "SIM", screenSize: screen, elements: [
        element(2, label: "OK", identifier: "ok", frame: CGRect(x: 10, y: 60, width: 100, height: 40)),
    ])
    #expect(throws: (any Error).self) { try shifted.resolve(ok) }
    // 같은 대상이 둘(번호 자리에는 다른 요소).
    let twice = SimulatorAXSnapshot(udid: "SIM", screenSize: screen, elements: [
        element(0, label: "OK", identifier: "ok", frame: CGRect(x: 10, y: 10, width: 100, height: 40)),
        element(1, label: "OK", identifier: "ok", frame: CGRect(x: 10, y: 10, width: 100, height: 40)),
    ])
    #expect(throws: (any Error).self) { try twice.resolve(ok) }
}

@Test func secureOrProtectedFieldsRefuseEditing() {
    let field = SimulatorAXElement(index: 0, role: "TextField", label: "Name", value: "Kim",
                                   frame: CGRect(x: 10, y: 10, width: 200, height: 40), screenSize: screen, enabled: true)
    let secure = SimulatorAXElement(index: 1, role: "TextField", subrole: "SecureTextField", label: "Password",
                                    frame: CGRect(x: 10, y: 60, width: 200, height: 40), screenSize: screen, enabled: true)
    let hiddenValue = SimulatorAXElement(index: 2, role: "TextField", label: "Card",
                                         frame: CGRect(x: 10, y: 110, width: 200, height: 40), screenSize: screen, enabled: true)
    let button = element(3, label: "Go")
    let inspection = SimulatorAXInspection(snapshot: SimulatorAXSnapshot(udid: "SIM", screenSize: screen,
                                                                         elements: [field, secure, hiddenValue, button], redactedCount: 2),
                                           protectedIndices: [1, 2], frontmostPID: 42)
    #expect(inspection.editRefusal(for: field) == nil)
    #expect(secure.isSecureField)
    #expect(inspection.editRefusal(for: secure) != nil)
    #expect(inspection.editRefusal(for: hiddenValue) != nil)
    #expect(inspection.editRefusal(for: button) != nil)
}

@Test func restoreIsAllowedOnlyWhileCurrentValueStillMatchesLastApplied() {
    let field = SimulatorAXElement(index: 0, role: "TextField", label: "Name", value: "Lee",
                                   frame: CGRect(x: 10, y: 10, width: 200, height: 40), screenSize: screen, enabled: true)
    let edit = SimulatorAXTextEdit(target: field, before: "Kim", after: "Lee", observed: "Lee", outcome: .applied)
    #expect(edit.canRestore(current: field))
    var changed = field
    changed.value = "Lee2"
    #expect(!edit.canRestore(current: changed))
    var other = field
    other.label = "Nickname"
    #expect(!edit.canRestore(current: other))
    let mismatch = SimulatorAXTextEdit(target: field, before: "Kim", after: "Lee", observed: "Le", outcome: .mismatch)
    #expect(!mismatch.canRestore(current: field))
}

@Test func axActionNamesMatchAdvertisedActions() {
    #expect(SimulatorAXAction.allCases.map(\.axName) == ["AXPress", "AXIncrement", "AXDecrement", "AXCancel"])
}
