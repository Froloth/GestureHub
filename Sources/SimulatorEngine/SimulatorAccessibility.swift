import Foundation
import CoreGraphics
import CoreText
import GestureCore
import SimBridge

// 시뮬레이터 앞 앱의 접근성(AX) 트리: 요소 목록, 질의, 짧은 변경분(delta), 번호 붙은 안내선 그림, 요소 대상 동작.
// AX 읽기는 SimBridgeAX(GHSimAXAdapter)가 맡는다. 값은 보호 여부가 Clear로 확인된 요소에서만 읽는다(fail-closed).
// 오류 문구는 에이전트·CLI용이라 번역 카탈로그에 넣지 않고 영어로 둔다.

// MARK: - Element

/// AX 트리의 요소 하나. 좌표는 기기 화면 기준 포인트(세로 화면 좌상단 원점).
public struct SimulatorAXElement: Codable, Hashable, Sendable {
    /// 스냅숏 안 순서(0부터). 안내선 그림의 번호와 같다.
    public var index: Int
    /// "AX"를 뗀 역할. 예: Button, StaticText
    public var role: String
    /// "AX"를 뗀 보조 역할. 예: SecureTextField
    public var subrole: String
    public var label: String
    public var identifier: String
    /// 보호된 요소는 빈 문자열이다.
    public var value: String
    public var frame: CGRect
    public var screenSize: CGSize
    public var depth: Int
    public var enabled: Bool?
    /// 요소가 알리는 AX 동작. 예: AXPress
    public var actions: [String]

    public init(index: Int, role: String, subrole: String = "", label: String = "", identifier: String = "", value: String = "",
                frame: CGRect, screenSize: CGSize, depth: Int = 0, enabled: Bool? = nil, actions: [String] = []) {
        self.index = index
        self.role = role
        self.subrole = subrole
        self.label = label
        self.identifier = identifier
        self.value = value
        self.frame = frame
        self.screenSize = screenSize
        self.depth = depth
        self.enabled = enabled
        self.actions = actions
    }

    public func hash(into hasher: inout Hasher) {
        let f = frame.standardized
        hasher.combine(index)
        hasher.combine(role)
        hasher.combine(subrole)
        hasher.combine(label)
        hasher.combine(identifier)
        hasher.combine(value)
        hasher.combine(f.origin.x)
        hasher.combine(f.origin.y)
        hasher.combine(f.size.width)
        hasher.combine(f.size.height)
        hasher.combine(screenSize.width)
        hasher.combine(screenSize.height)
        hasher.combine(depth)
        hasher.combine(enabled)
        hasher.combine(actions)
    }

    private var hasScreenSize: Bool { screenSize.width > 0 && screenSize.height > 0 }
    private var screenRect: CGRect { CGRect(origin: .zero, size: screenSize) }

    /// 화면 안에 완전히 들어 있는지(1pt 오차 허용).
    public var inside: Bool { hasScreenSize && screenRect.insetBy(dx: -1, dy: -1).contains(frame) }
    /// 화면과 전혀 겹치지 않는지. 화면 크기를 모르면 화면 밖으로 단정하지 않는다.
    public var offScreen: Bool { hasScreenSize && !screenRect.intersects(frame) }
    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    /// 화면 기준 0~1 비율 중심. 화면 크기를 모르면 화면 가운데.
    public var normalizedCenter: NPoint {
        guard hasScreenSize else { return .center }
        return NPoint(Double(center.x / screenSize.width), Double(center.y / screenSize.height))
    }
    /// 화면에 보이는 영역의 0~1 비율 중심. 일부만 보이는 요소를 탭할 때 화면 밖 중심 대신 보이는 부분을 겨냥한다.
    public var visibleNormalizedCenter: NPoint {
        guard hasScreenSize else { return .center }
        let visible = frame.intersection(screenRect)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return normalizedCenter }
        return NPoint(Double(visible.midX / screenSize.width), Double(visible.midY / screenSize.height))
    }
    /// 크기가 있고 화면과 겹치는지(탭할 수 있는 위치인지).
    public var isVisible: Bool { frame.width > 0 && frame.height > 0 && !offScreen }

    private static func safeRoundedInt(_ value: CGFloat) -> String {
        let d = Double(value).rounded()
        guard d.isFinite else { return "0" }
        let clamped = min(max(d, Double(Int.min)), Double(Int.max).nextDown)
        return String(Int(clamped))
    }

    /// 사람이 읽는 한 줄 요약. 순서 번호를 넣지 않아 트리가 조금 바뀌어도 다른 줄은 그대로다.
    public var summaryLine: String {
        let visibility = offScreen ? "[off screen]" : (!inside && hasScreenSize ? "[partly off screen]" : nil)
        let cx = Self.safeRoundedInt(center.x), cy = Self.safeRoundedInt(center.y)
        let w = Self.safeRoundedInt(frame.width), h = Self.safeRoundedInt(frame.height)
        return [
            role.isEmpty ? "Element" : role,
            label.isEmpty ? nil : "\"\(label)\"",
            identifier.isEmpty ? nil : "id=\(identifier)",
            value.isEmpty ? nil : "value=\"\(value)\"",
            enabled == false ? "disabled" : nil,
            "at \(cx),\(cy) (\(w)×\(h))",
            visibility,
        ].compactMap { $0 }.joined(separator: " ")
    }
}

// MARK: - Snapshot

public struct SimulatorAXSnapshot: Codable, Sendable {
    public var udid: String
    public var screenSize: CGSize
    public var elements: [SimulatorAXElement]
    /// 보호 내용이라 값을 숨긴 요소 수.
    public var redactedCount: Int
    /// 요소 수·깊이 상한에 걸려 일부만 읽었는지.
    public var truncated: Bool

    public init(udid: String, screenSize: CGSize, elements: [SimulatorAXElement], redactedCount: Int = 0, truncated: Bool = false) {
        self.udid = udid
        self.screenSize = screenSize
        self.elements = elements
        self.redactedCount = redactedCount
        self.truncated = truncated
    }

    /// 깊이만큼 들여쓴 요약 줄. 변경분 계산은 이 줄들을 비교한다.
    public var lines: [String] { elements.map { String(repeating: "  ", count: $0.depth) + $0.summaryLine } }

    /// 전체 트리 글. 줄 앞 [n]은 요소 index(안내선 번호)다.
    public var fullText: String {
        var header = "AX tree of \(udid) (\(elements.count) elements; [index] role \"label\" id value, center x,y in points, size)"
        if redactedCount > 0 { header += "; \(redactedCount) protected value(s) hidden" }
        if truncated { header += "; truncated" }
        let body = zip(elements, lines).map { "[\($0.index)] " + $1 }
        return ([header] + body).joined(separator: "\n")
    }

    public func matches(_ query: SimulatorAXQuery) -> [SimulatorAXElement] { query.filter(elements) }
}

// MARK: - Query

/// 요소 찾기 조건. 지정한 조건을 모두 만족해야 한다. 글자 비교는 대소문자를 가리지 않는다.
public struct SimulatorAXQuery: Codable, Hashable, Sendable {
    public var label: String?
    public var identifier: String?
    public var value: String?
    /// "AX"를 붙이든 떼든 같다. 예: Button, AXButton
    public var role: String?
    public var index: Int?
    /// label·identifier·value 중 하나라도 맞으면 된다.
    public var text: String?
    /// true면 전체 일치, false면 부분 일치.
    public var exact: Bool

    public init(label: String? = nil, identifier: String? = nil, value: String? = nil, role: String? = nil,
                index: Int? = nil, text: String? = nil, exact: Bool = false) {
        self.label = label
        self.identifier = identifier
        self.value = value
        self.role = role
        self.index = index
        self.text = text
        self.exact = exact
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    /// 조건이 하나도 없는지. 빈 조건은 어떤 요소와도 맞지 않는다.
    public var isEmpty: Bool {
        index == nil && [label, identifier, value, role, text].allSatisfy { Self.clean($0) == nil }
    }

    private func same(_ candidate: String, _ wanted: String) -> Bool {
        exact ? candidate.caseInsensitiveCompare(wanted) == .orderedSame
              : candidate.range(of: wanted, options: .caseInsensitive) != nil
    }

    private static func bareRole(_ r: String) -> String {
        r.count >= 2 && r.prefix(2).caseInsensitiveCompare("AX") == .orderedSame ? String(r.dropFirst(2)) : r
    }

    public func matches(_ e: SimulatorAXElement) -> Bool {
        guard !isEmpty else { return false }
        if let index, e.index != index { return false }
        if let l = Self.clean(label), !same(e.label, l) { return false }
        if let i = Self.clean(identifier), !same(e.identifier, i) { return false }
        if let v = Self.clean(value), !same(e.value, v) { return false }
        if let r = Self.clean(role), !same(Self.bareRole(e.role), Self.bareRole(r)) { return false }
        if let t = Self.clean(text), ![e.label, e.identifier, e.value].contains(where: { !$0.isEmpty && same($0, t) }) { return false }
        return true
    }

    /// 맞는 요소. 화면 안에 다 보이는 요소, 일부만 보이는 요소, 안 보이는 요소 순이고 같은 무리 안에서는 트리 순서다.
    public func filter(_ elements: [SimulatorAXElement]) -> [SimulatorAXElement] {
        let m = elements.filter(matches)
        let full = m.filter { $0.isVisible && $0.inside }
        let partial = m.filter { $0.isVisible && !$0.inside }
        let hidden = m.filter { !$0.isVisible }
        return full + partial + hidden
    }

    public var description: String {
        var parts: [String] = []
        if let index { parts.append("index=\(index)") }
        for (k, v) in [("text", text), ("label", label), ("id", identifier), ("value", value), ("role", role)] {
            if let v = Self.clean(v) { parts.append("\(k)=\"\(v)\"") }
        }
        if exact { parts.append("exact") }
        return parts.isEmpty ? "(empty query)" : parts.joined(separator: " ")
    }
}

// MARK: - Delta

/// 같은 클라이언트가 같은 기기를 다시 읽을 때 바뀐 줄만 돌려준다.
/// 처음 읽기, full, 화면 크기 변화, 40%를 넘는 변경, 변경분이 전체보다 긴 경우는 전체 글을 돌려준다.
public final class SimulatorAXDeltaStore: @unchecked Sendable {
    public static let shared = SimulatorAXDeltaStore()
    public static let noChange = "No AX change"

    private struct Key: Hashable { let client: String, udid: String }
    private struct Entry { let screenSize: CGSize, lines: [String] }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private let capacity: Int

    public init(capacity: Int = 64) {
        self.capacity = max(1, capacity)
    }

    /// 기준을 지운다. udid가 nil이면 그 클라이언트의 모든 기기.
    public func reset(client: String, udid: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        let gone = entries.keys.filter { $0.client == client && (udid == nil || $0.udid == udid) }
        for k in gone { entries.removeValue(forKey: k) }
        order.removeAll { k in gone.contains(k) }
    }

    /// 이번 스냅숏을 새 기준으로 기억하고, 이전 기준과의 차이(또는 전체 글)를 돌려준다.
    public func describe(snapshot: SimulatorAXSnapshot, client: String, full: Bool = false) -> String {
        let key = Key(client: client, udid: snapshot.udid)
        let entry = Entry(screenSize: snapshot.screenSize, lines: snapshot.lines)
        let previous: Entry? = {
            lock.lock(); defer { lock.unlock() }
            let p = entries.updateValue(entry, forKey: key)
            order.removeAll { $0 == key }
            order.append(key)
            while order.count > capacity { entries.removeValue(forKey: order.removeFirst()) }
            return p
        }()
        let fullText = snapshot.fullText
        guard !full, let previous, previous.screenSize == entry.screenSize else { return fullText }
        return Self.compact(old: previous.lines, new: entry.lines, full: fullText)
    }

    /// 줄 목록 차이. ~ [이전→이후] 바뀐 줄, - [이전] 사라진 줄, + [이후] 새 줄. 번호는 요소 index다.
    static func compact(old: [String], new: [String], full: String) -> String {
        guard old != new else { return noChange }
        let diff = new.difference(from: old)
        var removed = Set<Int>(), added = Set<Int>()
        for change in diff {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): added.insert(offset)
            }
        }
        var oldIndex = 0, newIndex = 0, changedCount = 0
        var out = ["AX changes since last describe (index before→after; full: true for the whole tree):"]
        while oldIndex < old.count || newIndex < new.count {
            let oldStart = oldIndex, newStart = newIndex
            while removed.contains(oldIndex) { oldIndex += 1 }
            while added.contains(newIndex) { newIndex += 1 }
            let removals = oldIndex - oldStart, additions = newIndex - newStart
            let changed = max(removals, additions)
            if changed == 0 { oldIndex += 1; newIndex += 1; continue }
            changedCount += changed
            // 40%를 넘게 바뀌면 변경분보다 전체가 읽기 쉽다.
            guard changedCount * 5 <= max(old.count, new.count) * 2 else { return full }
            let paired = min(removals, additions)
            for k in 0..<paired { out.append("~ [\(oldStart + k)→\(newStart + k)] " + new[newStart + k]) }
            for i in (oldStart + paired)..<oldIndex { out.append("- [\(i)] " + old[i]) }
            for i in (newStart + paired)..<newIndex { out.append("+ [\(i)] " + new[i]) }
        }
        let delta = out.joined(separator: "\n")
        return delta.utf8.count < full.utf8.count ? delta : full
    }
}

// MARK: - Guides

/// 안내선 색 하나(sRGB 0~1).
public struct SimulatorAXGuideColor: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let black = SimulatorAXGuideColor(0, 0, 0)
    public static let white = SimulatorAXGuideColor(1, 1, 1)

    /// WCAG 2.1 상대 휘도(sRGB 감마를 풀어 0.2126R + 0.7152G + 0.0722B).
    public var relativeLuminance: Double {
        func linear(_ c: Double) -> Double {
            let v = min(max(c, 0), 1)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2.1 명도 대비 (L1 + 0.05) / (L2 + 0.05). 1(같음)~21(검정·흰색).
    public func contrastRatio(with other: SimulatorAXGuideColor) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public var cgColor: CGColor { CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: 1) }
}

/// 번호표 바탕색과 그 위 숫자 색.
public struct SimulatorAXGuideSwatch: Hashable, Sendable {
    public var fill: SimulatorAXGuideColor
    public var label: SimulatorAXGuideColor
    public var contrastRatio: Double { fill.contrastRatio(with: label) }
}

/// 화면 이미지 위에 요소 상자와 index 번호(필요하면 격자)를 그린다.
/// - 번호표 숫자 색은 바탕색의 상대 휘도로 검정·흰색 중 대비가 큰 쪽을 고른다(모든 색이 WCAG AA 4.5:1 이상).
/// - 좌상단이 겹치거나 가까운 요소의 번호표는 서로 가리지 않게 옆·아래로 비켜 놓는다(이미지 안에서 자리가 있는 한).
public enum SimulatorAXGuideRenderer {
    /// 요소 index를 팔레트 길이로 나눈 나머지로 색을 고른다.
    public static let palette: [SimulatorAXGuideColor] = [
        .init(0.95, 0.26, 0.21), .init(0.13, 0.59, 0.95), .init(0.30, 0.69, 0.31), .init(1.00, 0.60, 0.00),
        .init(0.61, 0.15, 0.69), .init(0.00, 0.59, 0.53), .init(0.91, 0.12, 0.39), .init(0.47, 0.33, 0.28),
    ]

    /// 번호표 숫자의 최소 명도 대비(WCAG 2.1 AA 본문).
    public static let minimumLabelContrast = 4.5

    /// 바탕색 위에서 대비가 더 큰 글자색(검정 또는 흰색). 어떤 색이든 둘 중 하나는 4.58:1 이상이다.
    public static func labelColor(on fill: SimulatorAXGuideColor) -> SimulatorAXGuideColor {
        fill.contrastRatio(with: .black) >= fill.contrastRatio(with: .white) ? .black : .white
    }

    public static let swatches: [SimulatorAXGuideSwatch] = palette.map { SimulatorAXGuideSwatch(fill: $0, label: labelColor(on: $0)) }

    /// 요소 index의 색.
    public static func swatch(for index: Int) -> SimulatorAXGuideSwatch {
        swatches[Int(index.magnitude % UInt(swatches.count))]
    }

    /// 번호표 자리 잡기(좌상단 원점 좌표). anchors[i]는 번호표를 두고 싶은 좌상단(보통 요소 상자의 좌상단), sizes[i]는 크기.
    /// 앞서 놓은 번호표와 겹치면 같은 줄에서 오른쪽으로 밀고, 줄이 차면 아래·위 줄로 옮긴다. 모두 canvas 안에 둔다.
    /// 어떤 자리도 남지 않을 때만 원래 자리에 겹쳐 둔다.
    public static func layoutBadges(anchors: [CGPoint], sizes: [CGSize], canvas: CGSize, gap: CGFloat = 1) -> [CGRect] {
        let gap = max(0, gap.isFinite ? gap : 0)
        var placed: [CGRect] = []
        placed.reserveCapacity(min(anchors.count, sizes.count))
        func conflict(_ r: CGRect) -> CGRect? {
            placed.first { p in
                r.minX < p.maxX + gap && p.minX < r.maxX + gap && r.minY < p.maxY + gap && p.minY < r.maxY + gap
            }
        }
        for (anchor, size) in zip(anchors, sizes) {
            let w = max(0, min(size.width, canvas.width)), h = max(0, min(size.height, canvas.height))
            let maxX = max(0, canvas.width - w), maxY = max(0, canvas.height - h)
            let ax = anchor.x.isFinite ? anchor.x : 0, ay = anchor.y.isFinite ? anchor.y : 0
            let startX = min(max(0, ax), maxX), startY = min(max(0, ay), maxY)
            let step = h + gap
            // 아래로 먼저(같은 상자 안쪽에 쌓이도록), 그다음 위로. 줄 수는 화면 높이로 묶는다.
            let rows = step > 0 ? min(48, Int((canvas.height / step).rounded(.up)) + 1) : 1
            var offsets: [Int] = [0]
            for k in 1..<max(2, rows) { offsets.append(k); offsets.append(-k) }
            var chosen: CGRect?
            search: for k in offsets {
                let y = startY + CGFloat(k) * step
                guard y >= -0.001, y <= maxY + 0.001 else { continue }
                // 이 줄에서 시작점부터 오른쪽으로, 그래도 없으면 왼쪽 끝부터 시작점까지 훑는다.
                for (from, limit) in [(startX, maxX), (CGFloat(0), startX)] {
                    var x = from
                    while x <= limit + 0.001 {
                        let r = CGRect(x: x, y: y, width: w, height: h)
                        guard let hit = conflict(r) else { chosen = r; break search }
                        x = hit.maxX + gap
                    }
                }
            }
            placed.append(chosen ?? CGRect(x: startX, y: startY, width: w, height: h))
        }
        return placed
    }

    /// 그릴 번호표 하나. rect는 이미지 픽셀, 좌상단 원점.
    public struct Badge: Hashable, Sendable {
        public var index: Int
        public var rect: CGRect
        public var swatch: SimulatorAXGuideSwatch
    }

    private struct Plan {
        var pointSize: CGSize
        var scale: CGFloat
        /// 요소 상자(좌상단 원점 픽셀)와 색.
        var boxes: [(rect: CGRect, swatch: SimulatorAXGuideSwatch)]
        var badges: [Badge]
        var lines: [CTLine]
        var textBounds: [CGRect]
        var pad: CGFloat
    }

    private static func plan(elements: [SimulatorAXElement], width W: CGFloat, height H: CGFloat) -> Plan {
        let pointSize = elements.first(where: { $0.screenSize.width > 0 && $0.screenSize.height > 0 })?.screenSize
            ?? CGSize(width: W, height: H)
        let sx = W / pointSize.width, sy = H / pointSize.height
        let scale = max(1, min(sx, sy))
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 11 * scale, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 11 * scale, nil)
        let pad = 2 * scale
        var boxes: [(CGRect, SimulatorAXGuideSwatch)] = [], lines: [CTLine] = [], bounds: [CGRect] = []
        var anchors: [CGPoint] = [], sizes: [CGSize] = [], indices: [Int] = []
        for e in elements where e.frame.width > 0 && e.frame.height > 0 && !e.offScreen {
            let ex = e.screenSize.width > 0 ? W / e.screenSize.width : sx, ey = e.screenSize.height > 0 ? H / e.screenSize.height : sy
            let box = CGRect(x: e.frame.minX * ex, y: e.frame.minY * ey, width: e.frame.width * ex, height: e.frame.height * ey)
            let swatch = swatch(for: e.index)
            boxes.append((box, swatch))
            let text = NSAttributedString(string: "\(e.index)", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): swatch.label.cgColor,
            ])
            let line = CTLineCreateWithAttributedString(text)
            let b = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            lines.append(line)
            bounds.append(b)
            anchors.append(CGPoint(x: box.minX, y: box.minY))
            sizes.append(CGSize(width: b.width + pad * 2, height: b.height + pad * 2))
            indices.append(e.index)
        }
        let rects = layoutBadges(anchors: anchors, sizes: sizes, canvas: CGSize(width: W, height: H), gap: max(1, scale / 2))
        let badges = zip(indices, rects).map { Badge(index: $0, rect: $1, swatch: swatch(for: $0)) }
        return Plan(pointSize: pointSize, scale: scale, boxes: boxes, badges: badges, lines: lines, textBounds: bounds, pad: pad)
    }

    /// drawGuides가 그릴 번호표 자리(이미지 픽셀, 좌상단 원점). 그리기 전에 겹침을 확인할 때 쓴다.
    public static func badges(for elements: [SimulatorAXElement], imageWidth: Int, imageHeight: Int) -> [Badge] {
        guard imageWidth > 0, imageHeight > 0 else { return [] }
        return plan(elements: elements, width: CGFloat(imageWidth), height: CGFloat(imageHeight)).badges
    }

    /// gridStep: 격자 간격(포인트). nil이면 격자를 그리지 않는다.
    /// 요소 좌표(포인트)는 element.screenSize와 이미지 크기의 비율로 픽셀로 바꾼다.
    public static func drawGuides(on image: CGImage, elements: [SimulatorAXElement], gridStep: CGFloat? = nil) throws -> CGImage {
        try drawGuides(on: image, elements: elements, gridStep: gridStep, strict: false)
    }

    package static func gridSpacing(_ requested: CGFloat, size: CGSize, strict: Bool) throws -> CGFloat {
        let lines = CGFloat(SimulatorDefault.gridLines)
        let floor = max(CGFloat(SimulatorDefault.leastGridStep), size.width / lines, size.height / lines)
        guard !strict || requested >= floor else {
            throw GestureHubError("grid_step needs at least \(floor) pt on this screen (\(SimulatorDefault.gridLines) lines per axis)")
        }
        return max(requested, floor)
    }

    package static func drawGuides(on image: CGImage, elements: [SimulatorAXElement], gridStep: CGFloat?, strict: Bool) throws -> CGImage {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw GestureHubError("Could not create a drawing context for AX guides")
        }
        let W = CGFloat(width), H = CGFloat(height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
        let plan = plan(elements: elements, width: W, height: H)
        let pointSize = plan.pointSize
        let sx = W / pointSize.width, sy = H / pointSize.height
        let scale = plan.scale
        /// 좌상단 원점 픽셀 사각형을 CG(좌하단 원점) 사각형으로.
        func cgRect(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: H - r.maxY, width: r.width, height: r.height) }

        if let rawStep = gridStep, rawStep > 0, rawStep.isFinite {
            let maxLines = SimulatorDefault.gridLines
            let step = try gridSpacing(rawStep, size: pointSize, strict: strict)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.35))
            ctx.setLineWidth(max(1, scale / 2))
            let xCount = min(maxLines, Int((pointSize.width / step).rounded(.down)))
            if xCount >= 1 {
                for i in 1...xCount {
                    let x = CGFloat(i) * step
                    if x < pointSize.width { ctx.move(to: CGPoint(x: x * sx, y: 0)); ctx.addLine(to: CGPoint(x: x * sx, y: H)) }
                }
            }
            let yCount = min(maxLines, Int((pointSize.height / step).rounded(.down)))
            if yCount >= 1 {
                for i in 1...yCount {
                    let y = CGFloat(i) * step
                    if y < pointSize.height { ctx.move(to: CGPoint(x: 0, y: H - y * sy)); ctx.addLine(to: CGPoint(x: W, y: H - y * sy)) }
                }
            }
            ctx.strokePath()
        }

        // 상자를 모두 먼저 그리고 번호표를 그 위에 그린다. 뒤 요소의 상자 선이 앞 번호표를 가리지 않는다.
        ctx.setLineWidth(max(1, scale * 0.75))
        for (box, swatch) in plan.boxes {
            let r = cgRect(box)
            ctx.setStrokeColor(swatch.fill.cgColor)
            ctx.stroke(r.width > 1 && r.height > 1 ? r.insetBy(dx: 0.5, dy: 0.5) : r)
        }
        for (i, badge) in plan.badges.enumerated() {
            let r = cgRect(badge.rect)
            let bounds = plan.textBounds[i]
            ctx.setFillColor(badge.swatch.fill.cgColor)
            ctx.fill(r)
            ctx.textPosition = CGPoint(x: r.minX + plan.pad - bounds.minX, y: r.minY + plan.pad - bounds.minY)
            CTLineDraw(plan.lines[i], ctx)
        }
        guard let out = ctx.makeImage() else { throw GestureHubError("Could not render AX guides") }
        return out
    }
}

// MARK: - Actions & redaction

public enum SimulatorAXAction: String, Codable, CaseIterable, Sendable {
    case press
    case increment
    case decrement
    case escape

    var bridge: GHSimAXAction {
        switch self {
        case .press: return .press
        case .increment: return .increment
        case .decrement: return .decrement
        case .escape: return .escape
        }
    }

    /// 요소가 알리는 AX 동작 이름. escape는 AXCancel이다.
    public var axName: String {
        switch self {
        case .press: return "AXPress"
        case .increment: return "AXIncrement"
        case .decrement: return "AXDecrement"
        case .escape: return "AXCancel"
        }
    }
}

// MARK: - Inspection (GUI)

extension SimulatorAXElement {
    /// 보안 입력란(비밀번호 등)인지.
    public var isSecureField: Bool {
        subrole == "SecureTextField" || subrole == "AXSecureTextField" || role == "SecureTextField"
    }

    /// 글자를 고쳐 넣을 수 있는 종류인지(보안 입력란 제외).
    public var isTextEntry: Bool {
        ["TextField", "TextArea", "SearchField", "ComboBox"].contains(role) && !isSecureField
    }

    /// 같은 대상인지. 역할·보조 역할·이름·식별자가 같고 프레임이 tolerance(포인트) 안이면 같다고 본다.
    /// 값과 순서 번호는 보지 않는다(입력하면 값이 바뀌고, 트리 앞쪽이 바뀌면 번호가 밀린다).
    public func isSameTarget(as other: SimulatorAXElement, tolerance: CGFloat = 1) -> Bool {
        let a = frame.standardized, b = other.frame.standardized
        return role == other.role && subrole == other.subrole && label == other.label && identifier == other.identifier
            && abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}

extension SimulatorAXSnapshot {
    /// point(기기 화면 포인트)를 덮는 요소. 깊은 요소부터, 같은 깊이면 작은 요소부터. 화면에서 고르기에 쓴다(기기는 건드리지 않는다).
    public func hitCandidates(at point: CGPoint) -> [SimulatorAXElement] {
        elements
            .filter { $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.standardized.contains(point) }
            .sorted { a, b in
                if a.depth != b.depth { return a.depth > b.depth }
                let areaA = a.frame.width * a.frame.height, areaB = b.frame.width * b.frame.height
                if areaA != areaB { return areaA < areaB }
                return a.index > b.index
            }
    }

    /// 예전에 고른 요소를 이 스냅숏에서 찾는다. 같은 번호의 요소가 같은 대상이면 그것, 아니면 같은 대상이 하나뿐일 때 그것.
    /// 없거나 여럿이면 대상이 바뀐 것으로 보고 거절한다.
    public func resolve(_ target: SimulatorAXElement) throws -> SimulatorAXElement {
        if elements.indices.contains(target.index), elements[target.index].isSameTarget(as: target) { return elements[target.index] }
        let same = elements.filter { $0.isSameTarget(as: target) }
        guard same.count == 1 else {
            throw GestureHubError(same.isEmpty
                ? "AX target [\(target.index)] \(target.summaryLine) changed or disappeared; read the tree again"
                : "AX target [\(target.index)] \(target.summaryLine) is ambiguous (\(same.count) matches); read the tree again")
        }
        return same[0]
    }
}

/// GUI 검사용 한 번 읽기. 스냅숏과 함께 앞 앱 pid, 보호(값을 숨긴) 요소 번호를 담는다.
public struct SimulatorAXInspection: Sendable {
    public var snapshot: SimulatorAXSnapshot
    /// 값이 보호됐거나 보호 여부를 알 수 없어 숨긴 요소(보안 입력란 포함). 편집할 수 없다.
    public var protectedIndices: Set<Int>
    /// 읽을 때 앞에 있던 앱의 pid. 읽지 못하면 nil.
    public var frontmostPID: Int32?
    public var capturedAt: Date

    public init(snapshot: SimulatorAXSnapshot, protectedIndices: Set<Int> = [], frontmostPID: Int32? = nil, capturedAt: Date = Date()) {
        self.snapshot = snapshot
        self.protectedIndices = protectedIndices
        self.frontmostPID = frontmostPID
        self.capturedAt = capturedAt
    }

    public func isProtected(_ e: SimulatorAXElement) -> Bool { e.isSecureField || protectedIndices.contains(e.index) }

    /// 글자 편집을 허용하지 않는 이유. nil이면 편집할 수 있다.
    public func editRefusal(for e: SimulatorAXElement) -> String? {
        if isProtected(e) { return "AX target [\(e.index)] is a protected or secure field; editing is refused" }
        if !e.isTextEntry { return "AX target [\(e.index)] (\(e.role)) is not a text field" }
        if e.enabled == false { return "AX target [\(e.index)] is disabled" }
        if !(e.isVisible && e.inside) { return "AX target [\(e.index)] is not fully on screen" }
        return nil
    }
}

/// 지원되는 문자열 편집 한 번의 결과. 복원은 현재 값이 이 편집으로 넣은 값과 같을 때만 허용한다.
public struct SimulatorAXTextEdit: Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        /// 다시 읽은 값이 넣으려던 값과 같다.
        case applied
        /// 넣으려던 값이 원래 값과 같아 아무것도 보내지 않았다.
        case noChange
        /// 보냈지만 다시 읽은 값이 다르다(복원할 수 없다).
        case mismatch
    }

    public var target: SimulatorAXElement
    public var before: String
    public var after: String
    /// 적용 뒤 다시 읽은 값.
    public var observed: String?
    public var outcome: Outcome

    public init(target: SimulatorAXElement, before: String, after: String, observed: String?, outcome: Outcome) {
        self.target = target
        self.before = before
        self.after = after
        self.observed = observed
        self.outcome = outcome
    }

    /// current(지금 읽은 같은 입력란)의 값이 마지막으로 적용한 값과 그대로일 때만 true.
    public func canRestore(current: SimulatorAXElement) -> Bool {
        outcome == .applied && current.isSameTarget(as: target) && current.value == after && before != after
    }
}

/// 값 읽기 결과를 문자열로 바꾼다. 숨김·실패·보안 입력란은 빈 문자열로 둔다(fail-closed).
enum SimulatorAXRedaction {
    /// redacted: 보호 내용이라 숨겼는지(값이 그냥 없거나 읽지 못한 경우는 false).
    static func value(from result: GHSimAXResult, subrole: String) -> (text: String, redacted: Bool) {
        if subrole == "SecureTextField" || subrole == "AXSecureTextField" { return ("", true) }
        switch result.status {
        case .OK:
            if let s = result.objectValue as? String { return (s, false) }
            if let n = result.objectValue as? NSNumber { return (n.stringValue, false) }
            return ("", false)
        case .redacted:
            return ("", true)
        default:
            return ("", false)
        }
    }
}

// MARK: - DeviceController

/// 기기마다 AX 어댑터 하나를 다시 쓴다. 예외·시간 초과가 나면 버리고 다음에 새로 만든다.
private enum SimulatorAXAdapters {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var adapters: [String: (device: ObjectIdentifier, adapter: GHSimAXAdapter)] = [:]

    static func adapter(for session: GHDeviceSession) throws -> GHSimAXAdapter {
        let device = session.rawDevice as AnyObject
        let id = ObjectIdentifier(device)
        lock.lock(); defer { lock.unlock() }
        if let cached = adapters[session.udid], cached.device == id { return cached.adapter }
        let adapter = try GHSimAXAdapter(forDevice: device)
        adapters[session.udid]?.adapter.invalidate()
        adapters[session.udid] = (id, adapter)
        return adapter
    }

    static func discard(_ udid: String) {
        lock.lock(); defer { lock.unlock() }
        adapters.removeValue(forKey: udid)?.adapter.invalidate()
    }
}

/// `axWait` ended without the element.
package struct SimulatorAXWaitFailure: LocalizedError {
    package var message: String
    /// Why no look at the screen worked. nil when at least one did, so the element was not there in time.
    package var unread: (any Error)?
    package var errorDescription: String? { message }

    package init(message: String, unread: (any Error)?) {
        self.message = message
        self.unread = unread
    }
}

/// AX 트리를 한 번 훑은 결과. objects[i]는 snapshot.elements[i]의 살아 있는 AX 객체다.
struct SimulatorAXCapture {
    var snapshot: SimulatorAXSnapshot
    var objects: [NSObject]
    /// 값을 숨긴(보호·보안·보호 여부 모름) 요소 번호.
    var protectedIndices: Set<Int> = []
    /// 읽기 시작할 때 앞에 있던 앱의 pid.
    var frontmostPID: Int32?
}

extension DeviceController {
    /// 요소 목록을 읽는다. 호출한 스레드를 막으므로 메인 스레드에서 부르지 않는다.
    public func axElements(maxDepth: Int = SimulatorDefault.treeDepth, maxCount: Int = SimulatorDefault.treeElements) throws -> SimulatorAXSnapshot {
        try axCapture(maxDepth: maxDepth, maxCount: maxCount).snapshot
    }

    /// 트리를 글로 돌려준다. 같은 client가 다시 부르면 바뀐 줄만 돌려준다(full이면 전체).
    public func axDescribe(client: String = "default", full: Bool = false, maxDepth: Int = SimulatorDefault.treeDepth, maxCount: Int = SimulatorDefault.treeElements) throws -> String {
        let snapshot = try axElements(maxDepth: maxDepth, maxCount: maxCount)
        return SimulatorAXDeltaStore.shared.describe(snapshot: snapshot, client: client, full: full)
    }

    /// 조건에 맞는 요소가 보일 때까지 기다린다. 화면에 보이는 요소만 인정한다.
    @discardableResult
    public func axWait(query: SimulatorAXQuery, timeout: TimeInterval = 10, pollInterval: TimeInterval = 0.4,
                       cancel: CancellationFlag? = nil) throws -> SimulatorAXElement {
        try Self.axWait(query: query, timeout: timeout, pollInterval: pollInterval, cancel: cancel) {
            try axCapture(maxDepth: SimulatorDefault.treeDepth, maxCount: SimulatorDefault.treeElements, cancel: cancel)
                .snapshot.matches(query).first(where: \.isVisible)
        }
    }

    /// Looks again and again until `look` finds the element or the time is over.
    static func axWait(query: SimulatorAXQuery, timeout: TimeInterval, pollInterval: TimeInterval, cancel: CancellationFlag? = nil,
                       look: () throws -> SimulatorAXElement?) throws -> SimulatorAXElement {
        guard !query.isEmpty else { throw GestureHubError("AX query is empty") }
        let safeTimeout = timeout.isFinite ? max(0, timeout) : 10
        let safePoll = pollInterval.isFinite ? max(0.05, pollInterval) : 0.4
        let deadline = Date().addingTimeInterval(safeTimeout)
        var lastError: Error?, wasRead = false
        while true {
            try cancel?.check()
            do {
                if let hit = try look() {
                    try cancel?.check()
                    return hit
                }
                (lastError, wasRead) = (nil, true)
            } catch {
                try cancel?.check()
                lastError = error
            }
            if Date() >= deadline {
                let reason = lastError.map { " (last AX error: \($0.localizedDescription))" } ?? ""
                throw SimulatorAXWaitFailure(
                    message: "No AX element matching \(query.description) appeared within \(safeTimeout)s\(reason)",
                    unread: wasRead ? nil : lastError)
            }
            GestureRunner.sleep(for: max(0.05, min(safePoll, deadline.timeIntervalSinceNow)), cancel: cancel)
        }
    }

    /// 조건에 맞는 첫 요소의 보이는 가운데를 터치로 탭한다. 탭한 요소를 돌려준다.
    @discardableResult
    public func axTap(query: SimulatorAXQuery, runner: GestureRunner, cancel: CancellationFlag? = nil) throws -> SimulatorAXElement {
        guard !query.isEmpty else { throw GestureHubError("AX query is empty") }
        try cancel?.check()
        let found = try axCapture(maxDepth: SimulatorDefault.treeDepth, maxCount: SimulatorDefault.treeElements, cancel: cancel).snapshot.matches(query)
        guard let target = found.first(where: \.isVisible) else {
            throw GestureHubError(found.isEmpty ? "No AX element matches \(query.description)"
                                                : "AX element matching \(query.description) is off screen or has no size")
        }
        var spec = GestureSpec(kind: .tap)
        spec.center = target.visibleNormalizedCenter.clamped
        try runner.run(.gesture(spec), cancel: cancel)
        try cancel?.check()
        return target
    }

    /// 조건에 맞는 첫 요소에 AX 동작을 직접 보낸다(터치 없이). 요소가 그 동작을 알려야 한다.
    @discardableResult
    public func axPerform(query: SimulatorAXQuery, action: SimulatorAXAction = .press) throws -> SimulatorAXElement {
        try axPerform(query: query, action: action, cancel: nil)
    }

    package func axPerform(query: SimulatorAXQuery, action: SimulatorAXAction, cancel: CancellationFlag?) throws -> SimulatorAXElement {
        try axPerform(query: query, action: action, cancel: cancel) { flag in
            try axCapture(maxDepth: SimulatorDefault.treeDepth, maxCount: SimulatorDefault.treeElements, cancel: flag)
        }
    }

    func axPerform(query: SimulatorAXQuery, action: SimulatorAXAction, cancel: CancellationFlag?,
                   walk: (CancellationFlag?) throws -> SimulatorAXCapture) throws -> SimulatorAXElement {
        try cancel?.check()
        guard !query.isEmpty else { throw GestureHubError("AX query is empty") }
        let capture = try walk(cancel)
        let matches = capture.snapshot.matches(query)
        let actionName = action.axName
        guard let target = matches.first(where: { $0.enabled != false && $0.actions.contains(actionName) }) ?? matches.first else {
            throw GestureHubError("No AX element matches \(query.description)")
        }
        try cancel?.check()
        let adapter = try SimulatorAXAdapters.adapter(for: session)
        let r = try whileInputOpen {
            try cancel?.check()
            return adapter.perform(action.bridge, element: capture.objects[target.index])
        }
        try checkTransport(r)
        guard r.status == .OK else {
            throw GestureHubError("AX \(action.rawValue) on [\(target.index)] \(target.summaryLine) failed: \(r.diagnostic)")
        }
        return target
    }

    private func checkTransport(_ r: GHSimAXResult) throws {
        if r.status == .exception || r.status == .timeout || r.status == .unavailable {
            SimulatorAXAdapters.discard(udid)
            throw GestureHubError("Simulator AX unavailable: \(r.diagnostic)")
        }
    }

    func axCapture(maxDepth: Int, maxCount: Int, cancel: CancellationFlag? = nil) throws -> SimulatorAXCapture {
        let adapter = try SimulatorAXAdapters.adapter(for: session)
        let displayID: UInt32 = session.integratedDisplays().count > 1 ? session.currentScreenID() : 0
        // 한 번의 AX 요청이 오래 걸릴 수 있으므로 요청마다 취소를 본다.
        func read(_ field: GHSimAXField, _ o: NSObject, _ protection: GHSimAXProtection = .unknown) throws -> GHSimAXResult {
            try cancel?.check()
            let r = adapter.read(field, element: o, protection: protection)
            try checkTransport(r)
            return r
        }
        try cancel?.check()
        let pidResult = adapter.frontmostProcessIdentifier(forDisplayID: displayID)
        try checkTransport(pidResult)
        let frontmostPID = pidResult.isOK ? (pidResult.objectValue as? NSNumber)?.int32Value : nil
        try cancel?.check()
        let root = adapter.frontmostApplicationElement(forDisplayID: displayID)
        try checkTransport(root)
        guard root.status == .OK, let rootObject = root.objectValue as? NSObject else {
            throw GestureHubError("Could not read the front app's AX root: \(root.diagnostic)")
        }
        let screen = pointSize
        let depthLimit = min(max(0, maxDepth), 64), countLimit = min(max(1, maxCount), 2000)
        var elements: [SimulatorAXElement] = [], objects: [NSObject] = []
        var seen = Set<NSObject>(), redacted = 0, truncated = false
        var protectedIndices = Set<Int>()

        func bare(_ s: String) -> String { s.hasPrefix("AX") ? String(s.dropFirst(2)) : s }
        func string(_ f: GHSimAXField, _ o: NSObject) throws -> String {
            try read(f, o).objectValue as? String ?? ""
        }
        func visit(_ obj: NSObject, _ depth: Int) throws {
            try cancel?.check()
            guard elements.count < countLimit, depth <= depthLimit else { truncated = true; return }
            let translationResult = adapter.read(.translation, element: obj, protection: .unknown) // 없어도 된다
            let identityKey = (translationResult.isOK ? translationResult.objectValue as? NSObject : nil) ?? obj
            guard seen.insert(identityKey).inserted else { return }
            let role = try string(.role, obj), subrole = bare(try string(.subrole, obj))
            let label = try string(.label, obj), identifier = try string(.identifier, obj)
            try cancel?.check()
            let protection = adapter.protection(forElement: obj)
            try checkTransport(protection)
            let level = GHSimAXProtection(rawValue: (protection.objectValue as? NSNumber)?.intValue ?? 0) ?? .unknown
            let valueResult = try read(.value, obj, level)
            let value = SimulatorAXRedaction.value(from: valueResult, subrole: subrole)
            if value.redacted { redacted += 1; protectedIndices.insert(elements.count) }
            let enabledResult = try read(.enabled, obj)
            let frameResult = try read(.frame, obj)
            let actionsResult = try read(.actions, obj)
            elements.append(SimulatorAXElement(
                index: elements.count, role: bare(role), subrole: subrole, label: label, identifier: identifier, value: value.text,
                frame: (frameResult.objectValue as? NSValue)?.rectValue ?? .zero, screenSize: screen, depth: depth,
                enabled: (enabledResult.objectValue as? NSNumber)?.boolValue, actions: actionsResult.objectValue as? [String] ?? []))
            objects.append(obj)
            let children = try read(.children, obj)
            if children.status == .limitExceeded { truncated = true }
            for child in children.objectValue as? [NSObject] ?? [] { try visit(child, depth + 1) }
        }
        try visit(rootObject, 0)
        try cancel?.check()
        return SimulatorAXCapture(
            snapshot: SimulatorAXSnapshot(udid: udid, screenSize: screen, elements: elements, redactedCount: redacted, truncated: truncated),
            objects: objects, protectedIndices: protectedIndices, frontmostPID: frontmostPID)
    }

    // MARK: GUI inspection (read, then re-verify right before acting)

    /// 요소 목록을 읽는다(기기는 조작하지 않는다). 메인 스레드에서 부르지 않는다.
    public func axInspect(maxDepth: Int = SimulatorDefault.treeDepth, maxCount: Int = SimulatorDefault.treeElements) throws -> SimulatorAXInspection {
        let capture = try axCapture(maxDepth: maxDepth, maxCount: maxCount)
        return SimulatorAXInspection(snapshot: capture.snapshot, protectedIndices: capture.protectedIndices,
                                     frontmostPID: capture.frontmostPID, capturedAt: Date())
    }

    /// 실행 직전 재검사: 트리를 새로 읽어 앞 앱이 같은지, 대상이 같은 자리에 하나뿐인지 본다. 달라졌으면 던진다.
    private func axRevalidate(_ target: SimulatorAXElement, expectedPID: Int32?,
                              cancel: CancellationFlag? = nil) throws -> (SimulatorAXCapture, SimulatorAXElement) {
        try cancel?.check()
        let capture = try axCapture(maxDepth: SimulatorDefault.treeDepth, maxCount: SimulatorDefault.treeElements, cancel: cancel)
        // 앞 앱을 확인하지 못하면 실행하지 않는다(fail-closed).
        guard let expectedPID, let now = capture.frontmostPID else {
            throw GestureHubError("Could not confirm the front app; read the tree again")
        }
        guard now == expectedPID else { throw GestureHubError("The front app changed since the tree was read; read the tree again") }
        let fresh = try capture.snapshot.resolve(target)
        return (capture, fresh)
    }

    /// 고른 요소의 보이는 가운데를 탭한다. 바로 전에 앞 앱·대상·위치를 다시 확인하고, 화면에 다 보이지 않거나 꺼진 요소는 거절한다.
    @discardableResult
    public func axTapVerified(_ target: SimulatorAXElement, expectedPID: Int32?, runner: GestureRunner,
                              cancel: CancellationFlag? = nil) throws -> SimulatorAXElement {
        let (_, fresh) = try axRevalidate(target, expectedPID: expectedPID, cancel: cancel)
        guard fresh.isVisible, fresh.inside else {
            throw GestureHubError("AX target [\(fresh.index)] is not fully on screen; tapping is refused")
        }
        guard fresh.enabled != false else { throw GestureHubError("AX target [\(fresh.index)] is disabled") }
        var spec = GestureSpec(kind: .tap)
        spec.center = fresh.visibleNormalizedCenter.clamped
        try runner.run(.gesture(spec), cancel: cancel)
        try cancel?.check()
        return fresh
    }

    /// 고른 요소에 AX 동작을 보낸다(터치 없이). 바로 전에 앞 앱·대상·위치와 그 동작을 지금 알리는지 다시 확인한다.
    @discardableResult
    public func axPerformVerified(_ target: SimulatorAXElement, action: SimulatorAXAction, expectedPID: Int32?) throws -> SimulatorAXElement {
        let (capture, fresh) = try axRevalidate(target, expectedPID: expectedPID)
        guard fresh.enabled != false else { throw GestureHubError("AX target [\(fresh.index)] is disabled") }
        guard fresh.actions.contains(action.axName) else {
            throw GestureHubError("AX target [\(fresh.index)] does not offer \(action.axName) now")
        }
        let adapter = try SimulatorAXAdapters.adapter(for: session)
        let r = try whileInputOpen { adapter.perform(action.bridge, element: capture.objects[fresh.index]) }
        try checkTransport(r)
        guard r.status == .OK else {
            throw GestureHubError("AX \(action.rawValue) on [\(fresh.index)] \(fresh.summaryLine) failed: \(r.diagnostic)")
        }
        return fresh
    }

    /// 지원되는 입력란의 글자를 바꾼다. 어댑터에 값 쓰기가 없으므로 입력란을 탭해 포커스를 주고 ⌘A·지우기 뒤 글자를 입력한다.
    /// 바로 전에 앞 앱·대상·위치를 다시 확인하고, 보호·보안 입력란이나 지금 값이 expectedValue와 다르면 거절한다.
    /// 입력 뒤 다시 읽어 결과(applied·mismatch)를 돌려준다. 복원은 SimulatorAXTextEdit.canRestore로 판단한다.
    public func axReplaceText(_ target: SimulatorAXElement, expectedPID: Int32?, expectedValue: String, newValue: String,
                              runner: GestureRunner, cancel: CancellationFlag? = nil) throws -> SimulatorAXTextEdit {
        let (capture, fresh) = try axRevalidate(target, expectedPID: expectedPID, cancel: cancel)
        let inspection = SimulatorAXInspection(snapshot: capture.snapshot, protectedIndices: capture.protectedIndices,
                                               frontmostPID: capture.frontmostPID)
        if let refusal = inspection.editRefusal(for: fresh) { throw GestureHubError(refusal) }
        guard fresh.value == expectedValue else {
            throw GestureHubError("AX target [\(fresh.index)] value changed since it was read; read the tree again")
        }
        if newValue == expectedValue {
            return SimulatorAXTextEdit(target: fresh, before: expectedValue, after: newValue, observed: fresh.value, outcome: .noChange)
        }
        var spec = GestureSpec(kind: .tap)
        spec.center = fresh.visibleNormalizedCenter.clamped
        try runner.run(.gesture(spec), cancel: cancel)
        GestureRunner.sleep(for: 0.35, cancel: cancel)
        try cancel?.check()
        try holding(Keyboard.leftCommand) { try holding(0x04) } // A
        // 취소됐으면 고르기만 하고 지우지 않는다.
        try cancel?.check()
        try holding(Keyboard.backspace)
        if !newValue.isEmpty { try typeText(newValue, cancel: cancel) }
        GestureRunner.sleep(for: 0.35, cancel: cancel)
        try cancel?.check()
        let after = try axCapture(maxDepth: SimulatorDefault.treeDepth, maxCount: SimulatorDefault.treeElements, cancel: cancel)
        let readback = try? after.snapshot.resolve(fresh)
        let observed = readback.flatMap { after.protectedIndices.contains($0.index) ? nil : $0.value }
        return SimulatorAXTextEdit(target: readback ?? fresh, before: expectedValue, after: newValue, observed: observed,
                                   outcome: observed == newValue ? .applied : .mismatch)
    }
}
