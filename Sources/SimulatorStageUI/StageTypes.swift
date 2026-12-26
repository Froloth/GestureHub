import SwiftUI
import AppKit
@_exported import GestureKit

/// 3D 폴더블 스테이지 마우스·트랙패드 조작 모드.
public enum Fold3DInteractionMode: String, CaseIterable, Identifiable, Sendable {
    case touch
    case pan
    case orbit

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .touch: return String(localized: "터치")
        case .pan: return String(localized: "위치 이동")
        case .orbit: return String(localized: "회전")
        }
    }

    public var symbol: String {
        switch self {
        case .touch: return "hand.tap.fill"
        case .pan: return "arrow.up.and.down.and.arrow.left.and.right"
        case .orbit: return "rotate.3d"
        }
    }

    public var help: String {
        switch self {
        case .touch:
            return String(localized: "실제 기기 조작: 켜진 화면 터치·스크롤, 3D 측면 버튼 클릭, 바깥 드래그로 회전, 우클릭 드래그·⇧스크롤로 위치 이동")
        case .pan:
            return String(localized: "기기 위치 이동: 드래그하거나 두 손가락 스크롤로 3D 기기 모델의 위치를 자유롭게 옮깁니다")
        case .orbit:
            return String(localized: "3D 시점 회전: 화면 터치 없이 어디서든 드래그·스크롤해 기기를 360° 돌려 봅니다")
        }
    }
}

/// 화면 위에서 마우스로 무엇을 하는지(2D·3D 공통 포인터 도구).
public enum PointerMode: String, CaseIterable, Identifiable, Sendable {
    /// 마우스로 직접 터치한다(⇧클릭으로 손가락 고정).
    case touch
    /// 클릭으로 손가락을 고정·이동·삭제만 한다(터치는 보내지 않음).
    case pin
    /// 클릭한 위치를 제스처의 시작점(⇧클릭은 끝점)으로 지정한다.
    case pick

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .touch: return String(localized: "직접 터치")
        case .pin: return String(localized: "손가락 배치")
        case .pick: return String(localized: "제스처 위치 지정")
        }
    }

    public var symbol: String {
        switch self {
        case .touch: return "hand.point.up.left.fill"
        case .pin: return "hand.raised.fingers.spread.fill"
        case .pick: return "scope"
        }
    }
}

/// 자주 바뀌는 값(손가락 위치, 마우스 좌표). 화면 전체가 다시 그려지지 않게 호스트 모델과 분리한다.
public final class LiveState: ObservableObject {
    @Published public var touches: [NPoint] = []
    @Published public var hover: NPoint?
    @Published public var hoverEdge: ScreenEdge?
    /// 지금 마우스·조합키 상태에서 무엇을 하게 되는지 알려 주는 안내 문구.
    @Published public var hint: String = ""

    public init() {}
}

/// 직접 조작 터치를 순서대로 보내는 큐. 마우스 이동이 전송보다 빠르면 중간 이동은 합친다.
public final class DirectTouchSender: @unchecked Sendable {
    private let queue = DispatchQueue(label: "gesturestagekit.direct-touch")
    private let lock = NSLock()
    private var pendingMove: TouchSample?
    private var draining = false
    private let controller: DeviceController
    public var onError: ((Error) -> Void)?

    public init(controller: DeviceController) {
        self.controller = controller
    }

    public func submit(_ sample: TouchSample) {
        if sample.phase == .moved {
            lock.lock()
            pendingMove = sample
            let shouldSchedule = !draining
            draining = true
            lock.unlock()
            if shouldSchedule { queue.async { self.drainMoves() } }
        } else {
            queue.async {
                self.drainMoves()
                self.deliver(sample)
            }
        }
    }

    private func drainMoves() {
        lock.lock()
        let move = pendingMove
        pendingMove = nil
        draining = false
        lock.unlock()
        if let move { deliver(move) }
    }

    private func deliver(_ sample: TouchSample) {
        do {
            try controller.send(sample)
        } catch {
            onError?(error)
        }
    }
}

/// 스테이지 오버레이·프리뷰·폴드 컨트롤의 강조색·터치 표시 색상을 공급하는 테마 브리지.
/// 외부 앱은 아무 설정 없이도 macOS 시스템 강조색과 Simulator 기본 흰색 반투명 터치 원으로 동작하며,
/// GestureHub처럼 자체 테마 시스템을 가진 앱은 `StageAppearance.currentProvider` 한 줄로 연동한다.
public struct StageAppearance {
    /// 고정 손가락 배지·가장자리 힌트·제스처 경로·AX 선택 테두리에 쓰는 강조색.
    public var accentNSColor: NSColor
    /// 화면 위 손가락·궤적 표시 색. `nil`이면 Xcode Simulator처럼 흰 반투명 원으로 그린다.
    public var touchMarkColor: NSColor?
    /// 제스처 미리보기 썸네일 바탕색.
    public var canvasNSColor: NSColor
    /// 제스처 미리보기 재생 시 활성 손가락 점 색.
    public var touchPreviewNSColor: NSColor

    public init(
        accentNSColor: NSColor = .controlAccentColor,
        touchMarkColor: NSColor? = nil,
        canvasNSColor: NSColor? = nil,
        touchPreviewNSColor: NSColor? = nil
    ) {
        self.accentNSColor = accentNSColor
        self.touchMarkColor = touchMarkColor
        self.canvasNSColor = canvasNSColor ?? Self.defaultCanvasNSColor
        self.touchPreviewNSColor = touchPreviewNSColor ?? touchMarkColor ?? accentNSColor
    }

    /// 현재 스테이지 외관 공급자. 메인 스레드 그리기 경로에서 읽는다.
    public nonisolated(unsafe) static var currentProvider: () -> StageAppearance = { StageAppearance() }

    public static var current: StageAppearance { currentProvider() }

    public static let defaultCanvasNSColor = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return dark
            ? NSColor(srgbRed: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 0xEC / 255.0, green: 0xEC / 255.0, blue: 0xEE / 255.0, alpha: 1.0)
    }
}
