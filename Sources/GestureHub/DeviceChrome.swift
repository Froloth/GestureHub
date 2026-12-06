import AppKit

/// Xcode DeviceKit의 기기 프레임(베젤) 묶음(/Library/Developer/DeviceKit/Chrome/*.devicechrome)을 읽는다.
///
/// chrome.json 구조(실물 확인):
/// - images: 9조각 이미지 이름(topLeft, top, …) + sizing(화면 둘레 베젤 두께, pt)
/// - inputs: 측면 버튼. anchor(붙는 변) / align(변 위 기준) / offsets.normal(위치) / usagePage·usage(HID)
final class DeviceChrome {
    struct Input {
        let name: String
        let title: String
        let isSwitch: Bool
        let usagePage: UInt32
        let usage: UInt32
        let image: NSImage
        let imageDown: NSImage?
        let anchor: String
        let align: String
        let offset: CGPoint
        let onTop: Bool
    }

    let identifier: String
    /// 화면 둘레 베젤 두께(pt).
    let left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat
    let pieces: [NSImage] // topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
    let inputs: [Input]
    let outerCornerRadius: CGFloat
    /// 9조각이 자리표시자뿐이고 완성 이미지도 없는 프레임. 이때만 화면 둘레에 검은 베젤을 직접 그린다.
    let isSynthetic: Bool
    /// 9조각 대신 쓰는 완성 프레임 이미지(예: iPhone Duo의 phone14·phone15).
    /// 바깥 화면(phone15)은 경첩 쪽(왼쪽)이 각지고 오른쪽만 둥글어서, 대칭 베젤로 그리면 화면 모서리와 어긋난다.
    let composite: NSImage?

    private static var cache: [String: DeviceChrome] = [:]

    static let searchDirectories: [URL] = [
        URL(fileURLWithPath: "/Library/Developer/DeviceKit/Chrome"),
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Developer/DeviceKit/Chrome"),
    ]

    static func load(identifier: String) -> DeviceChrome? {
        if let cached = cache[identifier] { return cached }
        let short = identifier.components(separatedBy: ".").last ?? identifier
        for dir in searchDirectories {
            let bundle = dir.appendingPathComponent("\(short).devicechrome/Contents/Resources")
            if let chrome = DeviceChrome(resources: bundle, identifier: identifier) {
                cache[identifier] = chrome
                return chrome
            }
        }
        return nil
    }

    private init?(resources: URL, identifier: String) {
        guard let data = try? Data(contentsOf: resources.appendingPathComponent("chrome.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let images = json["images"] as? [String: Any],
              let sizing = images["sizing"] as? [String: Any] else { return nil }

        func image(_ name: String?) -> NSImage? {
            guard let name else { return nil }
            return NSImage(contentsOf: resources.appendingPathComponent("\(name).pdf"))
        }
        let keys = ["topLeft", "top", "topRight", "left", "right", "bottomLeft", "bottom", "bottomRight"]
        let loaded = keys.compactMap { image(images[$0] as? String) }
        guard loaded.count == keys.count else { return nil }

        func number(_ dict: [String: Any]?, _ key: String) -> CGFloat {
            CGFloat((dict?[key] as? NSNumber)?.doubleValue ?? 0)
        }
        self.identifier = identifier
        // 조각 크기가 모두 같고 완성 이미지(composite)가 따로 있으면 자리표시자 조각이다.
        let firstSize = loaded[0].size
        let placeholder = images["composite"] != nil && loaded.allSatisfy { $0.size == firstSize }
        composite = placeholder ? image(images["composite"] as? String) : nil
        isSynthetic = placeholder && composite == nil
        if isSynthetic {
            left = 14; right = 14; top = 14; bottom = 14
        } else {
            left = number(sizing, "leftWidth")
            right = number(sizing, "rightWidth")
            top = number(sizing, "topHeight")
            bottom = number(sizing, "bottomHeight")
        }
        pieces = loaded
        let paths = json["paths"] as? [String: Any]
        let border = paths?["simpleOutsideBorder"] as? [String: Any]
        outerCornerRadius = number(border, "cornerRadiusX")

        var inputs: [Input] = []
        for raw in json["inputs"] as? [[String: Any]] ?? [] {
            guard let name = raw["name"] as? String, let img = image(raw["image"] as? String) else { continue }
            let offsets = raw["offsets"] as? [String: Any]
            let normal = offsets?["normal"] as? [String: Any]
            inputs.append(Input(
                name: name,
                title: Self.title(for: name, fallback: raw["accessibilityTitle"] as? String),
                isSwitch: (raw["type"] as? String) == "switch",
                usagePage: UInt32((raw["usagePage"] as? NSNumber)?.intValue ?? 0),
                usage: UInt32((raw["usage"] as? NSNumber)?.intValue ?? 0),
                image: img,
                imageDown: image(raw["imageDown"] as? String),
                anchor: raw["anchor"] as? String ?? "left",
                align: raw["align"] as? String ?? "leading",
                offset: CGPoint(x: number(normal, "x"), y: number(normal, "y")),
                onTop: raw["onTop"] as? Bool ?? false))
        }
        self.inputs = inputs
    }

    private static func title(for name: String, fallback: String?) -> String {
        switch name {
        case "volume-up": return String(localized: "볼륨 +")
        case "volume-down": return String(localized: "볼륨 -")
        case "power": return String(localized: "전원(잠금)")
        case "action": return String(localized: "동작 버튼")
        case "home": return String(localized: "홈")
        case "mute": return String(localized: "무음 스위치")
        case "camera", "camera-control": return String(localized: "카메라 제어")
        default: return fallback ?? name
        }
    }
}

/// 화면 크기(pt)에 맞춘 프레임 배치. 좌표는 캔버스 왼쪽 위 원점(아래로 +y), 단위 pt.
struct ChromeLayout {
    /// 버튼까지 모두 들어가는 전체 크기.
    let canvasSize: CGSize
    /// 베젤 바깥 테두리.
    let frameRect: CGRect
    /// 시뮬레이터 화면이 놓이는 사각형.
    let screenRect: CGRect
    /// 버튼별 사각형(chrome.inputs와 같은 순서).
    let inputRects: [CGRect]

    init(chrome: DeviceChrome?, screenSize: CGSize) {
        guard let chrome else {
            canvasSize = screenSize
            frameRect = CGRect(origin: .zero, size: screenSize)
            screenRect = frameRect
            inputRects = []
            return
        }
        var frame = CGRect(x: 0, y: 0, width: screenSize.width + chrome.left + chrome.right,
                           height: screenSize.height + chrome.top + chrome.bottom)
        var screen = CGRect(x: chrome.left, y: chrome.top, width: screenSize.width, height: screenSize.height)
        var rects = chrome.inputs.map { input -> CGRect in
            let size = input.image.size
            var r = CGRect(origin: .zero, size: size)
            func along(_ length: CGFloat, _ start: CGFloat, _ end: CGFloat, _ offset: CGFloat) -> CGFloat {
                switch input.align {
                case "trailing": return end + offset - length
                case "center": return (start + end) / 2 - length / 2 + offset
                default: return start + offset
                }
            }
            switch input.anchor {
            case "right":
                r.origin.x = frame.maxX + input.offset.x
                r.origin.y = along(size.height, frame.minY, frame.maxY, input.offset.y)
            case "top":
                r.origin.y = frame.minY + input.offset.y - size.height
                r.origin.x = along(size.width, frame.minX, frame.maxX, input.offset.x)
            case "bottom":
                r.origin.y = frame.maxY + input.offset.y
                r.origin.x = along(size.width, frame.minX, frame.maxX, input.offset.x)
            default: // left
                r.origin.x = frame.minX + input.offset.x - size.width
                r.origin.y = along(size.height, frame.minY, frame.maxY, input.offset.y)
            }
            return r
        }
        // 버튼이 프레임 밖으로 나온 만큼 캔버스를 넓히고 원점을 옮긴다.
        let union = rects.reduce(frame) { $0.union($1) }
        let shift = CGPoint(x: -union.minX, y: -union.minY)
        frame = frame.offsetBy(dx: shift.x, dy: shift.y)
        screen = screen.offsetBy(dx: shift.x, dy: shift.y)
        rects = rects.map { $0.offsetBy(dx: shift.x, dy: shift.y) }
        canvasSize = union.size
        frameRect = frame
        screenRect = screen
        inputRects = rects
    }

    /// 캔버스 좌표의 사각형을 시계 방향 회전(90의 배수)한 캔버스 좌표로 바꾼다.
    static func rotate(_ r: CGRect, in canvas: CGSize, by rotation: Int) -> CGRect {
        switch rotation {
        case 90: return CGRect(x: canvas.height - r.maxY, y: r.minX, width: r.height, height: r.width)
        case 180: return CGRect(x: canvas.width - r.maxX, y: canvas.height - r.maxY, width: r.width, height: r.height)
        case 270: return CGRect(x: r.minY, y: canvas.width - r.maxX, width: r.height, height: r.width)
        default: return r
        }
    }
}

/// 프레임 이미지를 그린다(버튼 눌림 상태 포함).
enum ChromeRenderer {
    /// 9조각 그리기. NSDrawNinePartImage는 가장자리를 타일로 반복해 1pt짜리 PDF에서 매우 느리므로
    /// 모서리는 원래 크기로, 가장자리는 한 번에 늘여 그린다.
    /// pieces: topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
    static func drawNinePart(_ pieces: [NSImage], in frame: CGRect) {
        let tl = pieces[0].size, tr = pieces[2].size, bl = pieces[5].size, br = pieces[7].size
        func draw(_ image: NSImage, _ rect: CGRect) {
            guard rect.width > 0, rect.height > 0 else { return }
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        // 가장자리를 먼저 모서리 쪽으로 1pt씩 겹쳐 그리고, 모서리를 위에 덮어 이음매 선이 생기지 않게 한다.
        let o: CGFloat = 1
        draw(pieces[1], CGRect(x: frame.minX + tl.width - o, y: frame.minY,
                               width: frame.width - tl.width - tr.width + o * 2, height: pieces[1].size.height))
        draw(pieces[6], CGRect(x: frame.minX + bl.width - o, y: frame.maxY - pieces[6].size.height,
                               width: frame.width - bl.width - br.width + o * 2, height: pieces[6].size.height))
        draw(pieces[3], CGRect(x: frame.minX, y: frame.minY + tl.height - o,
                               width: pieces[3].size.width, height: frame.height - tl.height - bl.height + o * 2))
        draw(pieces[4], CGRect(x: frame.maxX - pieces[4].size.width, y: frame.minY + tr.height - o,
                               width: pieces[4].size.width, height: frame.height - tr.height - br.height + o * 2))
        draw(pieces[0], CGRect(x: frame.minX, y: frame.minY, width: tl.width, height: tl.height))
        draw(pieces[2], CGRect(x: frame.maxX - tr.width, y: frame.minY, width: tr.width, height: tr.height))
        draw(pieces[5], CGRect(x: frame.minX, y: frame.maxY - bl.height, width: bl.width, height: bl.height))
        draw(pieces[7], CGRect(x: frame.maxX - br.width, y: frame.maxY - br.height, width: br.width, height: br.height))
    }

    /// 자리표시자 프레임 대신 그리는 단순한 베젤: 검은 몸체와 얇은 금속 테두리.
    static func drawSyntheticBezel(in frame: CGRect, screen: CGRect) {
        let radius = min(frame.width, frame.height) * 0.09
        let body = NSBezierPath(roundedRect: frame.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        NSColor(calibratedWhite: 0.06, alpha: 1).setFill()
        body.fill()
        NSColor(calibratedWhite: 0.42, alpha: 1).setStroke()
        body.lineWidth = 2
        body.stroke()
        let inner = NSBezierPath(roundedRect: frame.insetBy(dx: 3.5, dy: 3.5), xRadius: radius - 3, yRadius: radius - 3)
        NSColor(calibratedWhite: 0.18, alpha: 1).setStroke()
        inner.lineWidth = 1
        inner.stroke()
    }

    static func image(chrome: DeviceChrome, layout: ChromeLayout, pressed: Set<String>) -> NSImage {
        NSImage(size: layout.canvasSize, flipped: true) { _ in
            func drawInputs(onTop: Bool) {
                for (input, rect) in zip(chrome.inputs, layout.inputRects) where input.onTop == onTop {
                    let isDown = pressed.contains(input.name)
                    let img = (isDown ? input.imageDown : nil) ?? input.image
                    // 눌린 이미지가 없으면 안쪽으로 살짝 밀어 눌린 느낌을 낸다.
                    var r = rect
                    if isDown && input.imageDown == nil {
                        switch input.anchor {
                        case "left": r.origin.x += 2
                        case "right": r.origin.x -= 2
                        case "top": r.origin.y += 2
                        default: r.origin.y -= 2
                        }
                    }
                    img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            drawInputs(onTop: false)
            if let composite = chrome.composite {
                // 완성 이미지는 베젤 두께(sizing)까지 포함한 크기라 프레임 사각형에 그대로 맞춘다.
                composite.draw(in: layout.frameRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else if chrome.isSynthetic {
                drawSyntheticBezel(in: layout.frameRect, screen: layout.screenRect)
            } else {
                drawNinePart(chrome.pieces, in: layout.frameRect)
            }
            drawInputs(onTop: true)
            return true
        }
    }
}
