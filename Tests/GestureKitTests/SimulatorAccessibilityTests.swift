import Testing
import Foundation
import CoreGraphics
import SimBridge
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
