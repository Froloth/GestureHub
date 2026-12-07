import Foundation
import CoreGraphics
import CoreText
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

/// 화면 이미지 위에 요소 상자와 index 번호(필요하면 격자)를 그린다.
public enum SimulatorAXGuideRenderer {
    private static let palette: [(CGFloat, CGFloat, CGFloat)] = [
        (0.95, 0.26, 0.21), (0.13, 0.59, 0.95), (0.30, 0.69, 0.31), (1.00, 0.60, 0.00),
        (0.61, 0.15, 0.69), (0.00, 0.59, 0.53), (0.91, 0.12, 0.39), (0.47, 0.33, 0.28),
    ]

    /// gridStep: 격자 간격(포인트). nil이면 격자를 그리지 않는다.
    /// 요소 좌표(포인트)는 element.screenSize와 이미지 크기의 비율로 픽셀로 바꾼다.
    public static func drawGuides(on image: CGImage, elements: [SimulatorAXElement], gridStep: CGFloat? = nil) throws -> CGImage {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw GestureHubError("Could not create a drawing context for AX guides")
        }
        let W = CGFloat(width), H = CGFloat(height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
        let pointSize = elements.first(where: { $0.screenSize.width > 0 && $0.screenSize.height > 0 })?.screenSize
            ?? CGSize(width: W, height: H)
        let sx = W / pointSize.width, sy = H / pointSize.height
        let scale = max(1, min(sx, sy))
        /// 포인트(좌상단 원점) 사각형을 CG 픽셀(좌하단 원점) 사각형으로.
        func pixelRect(_ r: CGRect, _ size: CGSize) -> CGRect {
            let ex = size.width > 0 ? W / size.width : sx, ey = size.height > 0 ? H / size.height : sy
            return CGRect(x: r.minX * ex, y: H - r.maxY * ey, width: r.width * ex, height: r.height * ey)
        }

        if let rawStep = gridStep, rawStep > 0, rawStep.isFinite {
            let maxLines = 200
            let step = max(4, rawStep, pointSize.width / CGFloat(maxLines), pointSize.height / CGFloat(maxLines))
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

        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 11 * scale, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 11 * scale, nil)
        for e in elements where e.frame.width > 0 && e.frame.height > 0 && !e.offScreen {
            let (r, g, b) = palette[Int(e.index.magnitude % UInt(palette.count))]
            let color = CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
            let box = pixelRect(e.frame, e.screenSize)
            let lineWidth = max(1, scale * 0.75)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(lineWidth)
            ctx.stroke(box.width > 1 && box.height > 1 ? box.insetBy(dx: 0.5, dy: 0.5) : box)

            let text = NSAttributedString(string: "\(e.index)", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(text)
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            let pad = 2 * scale
            var badge = CGRect(x: box.minX, y: box.maxY - (bounds.height + pad * 2),
                               width: bounds.width + pad * 2, height: bounds.height + pad * 2)
            // 번호표가 이미지 밖으로 나가지 않게 한다.
            badge.origin.x = min(max(0, badge.origin.x), max(0, W - badge.width))
            badge.origin.y = min(max(0, badge.origin.y), max(0, H - badge.height))
            ctx.setFillColor(color)
            ctx.fill(badge)
            ctx.textPosition = CGPoint(x: badge.minX + pad - bounds.minX, y: badge.minY + pad - bounds.minY)
            CTLineDraw(line, ctx)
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

/// AX 트리를 한 번 훑은 결과. objects[i]는 snapshot.elements[i]의 살아 있는 AX 객체다.
struct SimulatorAXCapture {
    var snapshot: SimulatorAXSnapshot
    var objects: [NSObject]
}

extension DeviceController {
    /// 요소 목록을 읽는다. 호출한 스레드를 막으므로 메인 스레드에서 부르지 않는다.
    public func axElements(maxDepth: Int = 40, maxCount: Int = 600) throws -> SimulatorAXSnapshot {
        try axCapture(maxDepth: maxDepth, maxCount: maxCount).snapshot
    }

    /// 트리를 글로 돌려준다. 같은 client가 다시 부르면 바뀐 줄만 돌려준다(full이면 전체).
    public func axDescribe(client: String = "default", full: Bool = false, maxDepth: Int = 40, maxCount: Int = 600) throws -> String {
        let snapshot = try axElements(maxDepth: maxDepth, maxCount: maxCount)
        return SimulatorAXDeltaStore.shared.describe(snapshot: snapshot, client: client, full: full)
    }

    /// 조건에 맞는 요소가 보일 때까지 기다린다. 화면에 보이는 요소만 인정한다.
    @discardableResult
    public func axWait(query: SimulatorAXQuery, timeout: TimeInterval = 10, pollInterval: TimeInterval = 0.4) throws -> SimulatorAXElement {
        guard !query.isEmpty else { throw GestureHubError("AX query is empty") }
        let safeTimeout = timeout.isFinite ? max(0, timeout) : 10
        let safePoll = pollInterval.isFinite ? max(0.05, pollInterval) : 0.4
        let deadline = Date().addingTimeInterval(safeTimeout)
        var lastError: Error?
        while true {
            do {
                if let hit = try axElements().matches(query).first(where: \.isVisible) { return hit }
                lastError = nil
            } catch {
                lastError = error
            }
            if Date() >= deadline {
                let reason = lastError.map { " (last AX error: \($0.localizedDescription))" } ?? ""
                throw GestureHubError("No AX element matching \(query.description) appeared within \(safeTimeout)s\(reason)")
            }
            Thread.sleep(forTimeInterval: max(0.05, min(safePoll, deadline.timeIntervalSinceNow)))
        }
    }

    /// 조건에 맞는 첫 요소의 보이는 가운데를 터치로 탭한다. 탭한 요소를 돌려준다.
    @discardableResult
    public func axTap(query: SimulatorAXQuery, runner: GestureRunner) throws -> SimulatorAXElement {
        guard !query.isEmpty else { throw GestureHubError("AX query is empty") }
        let found = try axElements().matches(query)
        guard let target = found.first(where: \.isVisible) else {
            throw GestureHubError(found.isEmpty ? "No AX element matches \(query.description)"
                                                : "AX element matching \(query.description) is off screen or has no size")
        }
        var spec = GestureSpec(kind: .tap)
        spec.center = target.visibleNormalizedCenter.clamped
        try runner.run(.gesture(spec))
        return target
    }

    /// 조건에 맞는 첫 요소에 AX 동작을 직접 보낸다(터치 없이). 요소가 그 동작을 알려야 한다.
    @discardableResult
    public func axPerform(query: SimulatorAXQuery, action: SimulatorAXAction = .press) throws -> SimulatorAXElement {
        guard !query.isEmpty else { throw GestureHubError("AX query is empty") }
        let capture = try axCapture(maxDepth: 40, maxCount: 600)
        let matches = capture.snapshot.matches(query)
        let actionName: String = switch action {
        case .press: "AXPress"
        case .increment: "AXIncrement"
        case .decrement: "AXDecrement"
        case .escape: "AXCancel"
        }
        guard let target = matches.first(where: { $0.enabled != false && $0.actions.contains(actionName) }) ?? matches.first else {
            throw GestureHubError("No AX element matches \(query.description)")
        }
        let adapter = try SimulatorAXAdapters.adapter(for: session)
        let r = adapter.perform(action.bridge, element: capture.objects[target.index])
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

    func axCapture(maxDepth: Int, maxCount: Int) throws -> SimulatorAXCapture {
        let adapter = try SimulatorAXAdapters.adapter(for: session)
        let displayID: UInt32 = session.integratedDisplays().count > 1 ? session.currentScreenID() : 0
        let root = adapter.frontmostApplicationElement(forDisplayID: displayID)
        try checkTransport(root)
        guard root.status == .OK, let rootObject = root.objectValue as? NSObject else {
            throw GestureHubError("Could not read the front app's AX root: \(root.diagnostic)")
        }
        let screen = pointSize
        let depthLimit = min(max(0, maxDepth), 64), countLimit = min(max(1, maxCount), 2000)
        var elements: [SimulatorAXElement] = [], objects: [NSObject] = []
        var seen = Set<NSObject>(), redacted = 0, truncated = false

        func bare(_ s: String) -> String { s.hasPrefix("AX") ? String(s.dropFirst(2)) : s }
        func string(_ f: GHSimAXField, _ o: NSObject) throws -> String {
            let r = adapter.read(f, element: o, protection: .unknown)
            try checkTransport(r)
            return r.objectValue as? String ?? ""
        }
        func visit(_ obj: NSObject, _ depth: Int) throws {
            guard elements.count < countLimit, depth <= depthLimit else { truncated = true; return }
            let translationResult = adapter.read(.translation, element: obj, protection: .unknown)
            let identityKey = (translationResult.isOK ? translationResult.objectValue as? NSObject : nil) ?? obj
            guard seen.insert(identityKey).inserted else { return }
            let role = try string(.role, obj), subrole = bare(try string(.subrole, obj))
            let label = try string(.label, obj), identifier = try string(.identifier, obj)
            let protection = adapter.protection(forElement: obj)
            try checkTransport(protection)
            let level = GHSimAXProtection(rawValue: (protection.objectValue as? NSNumber)?.intValue ?? 0) ?? .unknown
            let valueResult = adapter.read(.value, element: obj, protection: level)
            try checkTransport(valueResult)
            let value = SimulatorAXRedaction.value(from: valueResult, subrole: subrole)
            if value.redacted { redacted += 1 }
            let enabledResult = adapter.read(.enabled, element: obj, protection: .unknown)
            try checkTransport(enabledResult)
            let frameResult = adapter.read(.frame, element: obj, protection: .unknown)
            try checkTransport(frameResult)
            let actionsResult = adapter.read(.actions, element: obj, protection: .unknown)
            try checkTransport(actionsResult)
            elements.append(SimulatorAXElement(
                index: elements.count, role: bare(role), subrole: subrole, label: label, identifier: identifier, value: value.text,
                frame: (frameResult.objectValue as? NSValue)?.rectValue ?? .zero, screenSize: screen, depth: depth,
                enabled: (enabledResult.objectValue as? NSNumber)?.boolValue, actions: actionsResult.objectValue as? [String] ?? []))
            objects.append(obj)
            let children = adapter.read(.children, element: obj, protection: .unknown)
            try checkTransport(children)
            if children.status == .limitExceeded { truncated = true }
            for child in children.objectValue as? [NSObject] ?? [] { try visit(child, depth + 1) }
        }
        try visit(rootObject, 0)
        return SimulatorAXCapture(
            snapshot: SimulatorAXSnapshot(udid: udid, screenSize: screen, elements: elements, redactedCount: redacted, truncated: truncated),
            objects: objects)
    }
}
