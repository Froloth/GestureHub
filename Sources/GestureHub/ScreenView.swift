import SwiftUI
import AppKit
import Combine
import QuartzCore
import GestureKit
import SimBridge

/// 화면 미러와 오버레이의 좌표 변환.
/// - 프레임버퍼 좌표(u,v): 시뮬레이터 세로 화면 기준 0~1
/// - 표시 좌표(a,b): 뷰에 보이는 화면 사각형 기준 0~1 (회전 반영)
/// - 물리 좌표: 표시 좌표에 화면비를 곱한 값(가로 1 기준). 원형 배치·회전 계산에 쓴다.
struct DisplayMapping {
    var rect: CGRect
    var rotation: Int
    var framebufferAspect: Double

    var displayAspect: Double { rotation % 180 == 0 ? framebufferAspect : 1 / framebufferAspect }

    func toFramebuffer(display p: NPoint) -> NPoint {
        switch rotation {
        case 90: return NPoint(p.y, 1 - p.x)
        case 180: return NPoint(1 - p.x, 1 - p.y)
        case 270: return NPoint(1 - p.y, p.x)
        default: return p
        }
    }

    func toDisplay(framebuffer p: NPoint) -> NPoint {
        switch rotation {
        case 90: return NPoint(1 - p.y, p.x)
        case 180: return NPoint(1 - p.x, 1 - p.y)
        case 270: return NPoint(p.y, 1 - p.x)
        default: return p
        }
    }

    func displayPoint(view: CGPoint) -> NPoint {
        NPoint((view.x - rect.minX) / max(1, rect.width), (view.y - rect.minY) / max(1, rect.height))
    }

    func viewPoint(display p: NPoint) -> CGPoint {
        CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
    }

    func viewPoint(framebuffer p: NPoint) -> CGPoint { viewPoint(display: toDisplay(framebuffer: p)) }

    func physical(_ display: NPoint) -> NPoint { NPoint(display.x, display.y * displayAspect) }
    func display(physical p: NPoint) -> NPoint { NPoint(p.x, p.y / displayAspect) }

    func edge(forFramebuffer p: NPoint) -> ScreenEdge? {
        let horizontalMargin = 0.025
        let verticalMargin = horizontalMargin / framebufferAspect
        if p.y >= 1 - verticalMargin { return .bottom }
        if p.y <= verticalMargin { return .top }
        if p.x <= horizontalMargin { return .left }
        if p.x >= 1 - horizontalMargin { return .right }
        return nil
    }
}

/// 드래그 한 번 동안의 동작.
private enum DragAction {
    case none
    /// 손가락 N개(가로 일렬)가 커서를 따라 움직인다.
    case row(count: Int)
    /// ⌥: 화면 중심을 둘러싼 원 위의 손가락이 커서 거리·각도로 핀치·회전한다.
    case centerPinch(count: Int)
    /// 고정 손가락 전체가 커서를 따라 평행 이동한다.
    case pinsTranslate(base: [NPoint], start: NPoint)
    /// ⌥ + 고정 손가락: 손가락들 중심을 기준으로 핀치·회전한다.
    case pinsTransform(base: [NPoint], start: NPoint, centroid: NPoint)
    /// ⌘ + 고정 손가락: 고정 손가락은 그대로 누르고 커서 손가락만 움직인다.
    case pinsPlusCursor(base: [NPoint])
    /// 고정 손가락 하나의 위치를 옮긴다(터치는 보내지 않음).
    case movePin(index: Int)
    /// 제스처 시작점·끝점·방향 지정.
    case pick(start: NPoint)
    /// 프레임의 측면 버튼.
    case chromeButton(DeviceChrome.Input)
    /// Vision Pro: 누른 곳을 보고 집은 채 끈다.
    case visionPinch
    /// Vision Pro ⌥: 양손으로 집어 확대·회전한다. anchor는 누른 곳(표시 좌표).
    case visionTwoHand(anchor: NPoint)
    /// Vision Pro ⌘: 시점 궤도 회전, ⌘⌥: 시점 이동. start는 누른 곳(뷰 좌표).
    case visionCamera(start: CGPoint, camera: VisionCamera, pan: Bool)
}

final class ScreenNSView: NSView, NSMenuDelegate {
    weak var model: AppModel? {
        didSet { if model !== oldValue { observe() } }
    }

    private let deviceLayer = CALayer()
    private let chromeLayer = CALayer()
    private let surfaceLayer = CALayer()
    private let maskLayer = CALayer()
    private let overlay = OverlayView()
    private var surface: IOSurfaceRef?
    private var refreshTimer: Timer?
    private var screenObserverToken: UUID?
    private weak var session: GHDeviceSession?
    private var isWindowVisible = true
    private var pendingSurfaceChangeOnVisible = false
    private var cancellables: Set<AnyCancellable> = []

    // 프레임
    private var chrome: DeviceChrome?
    private var chromeLayout = ChromeLayout(chrome: nil, screenSize: CGSize(width: 402, height: 874))
    private var chromeKey = ""
    private var pressedInputs: Set<String> = []
    private var inputRectsInView: [(DeviceChrome.Input, CGRect)] = []
    private var maskURL: URL?

    // 조작 상태
    private var action: DragAction = .none
    private var downEdge: ScreenEdge?
    private var dragMoved = false
    /// 가장자리 띠에서 누른 터치는 바로 보내지 않고 기다린다. 끌면 시스템 엣지 제스처로, 그냥 떼면 보통 탭으로 보낸다.
    /// (누르자마자 엣지 제스처로 보내면 가장자리 가까운 버튼을 눌러도 앱이 탭을 받지 못했다.)
    private var pendingEdgeStart: (display: NPoint, view: CGPoint, count: Int)?
    private var pendingEdgeTimer: Timer?
    /// 엣지 제스처로 볼 최소 이동 거리(뷰 pt).
    private static let edgeDragThreshold: CGFloat = 6
    private var mouseInView: CGPoint?
    private var flags: NSEvent.ModifierFlags = []
    private var trackpadRadius: Double = 0
    private var trackpadAngle: Double = 0
    private var crownAccumulator: Double = 0
    private var trackpadCenter: NPoint?
    private var trackpadActive = false
    private var scrollPoint: NPoint?
    private var scrollWatchdog: Timer?
    /// 마우스 휠: 손가락이 따라가야 할 목표 위치와, 목표까지 프레임마다 조금씩 옮기는 타이머.
    private var wheelTarget: NPoint?
    private var wheelTimer: Timer?

    var mapping = DisplayMapping(rect: .zero, rotation: 0, framebufferAspect: 2.17)

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        model?.screenHasKeyboardFocus = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        model?.screenHasKeyboardFocus = false
        return super.resignFirstResponder()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        deviceLayer.shadowColor = NSColor.black.cgColor
        deviceLayer.shadowOpacity = 0.32
        deviceLayer.shadowRadius = 28
        deviceLayer.shadowOffset = CGSize(width: 0, height: -14)
        layer?.addSublayer(deviceLayer)

        chromeLayer.contentsGravity = .resize
        chromeLayer.magnificationFilter = .linear
        chromeLayer.minificationFilter = .trilinear
        deviceLayer.addSublayer(chromeLayer)

        surfaceLayer.contentsGravity = .resize
        surfaceLayer.magnificationFilter = .linear
        surfaceLayer.minificationFilter = .trilinear
        surfaceLayer.backgroundColor = NSColor.black.cgColor
        surfaceLayer.cornerCurve = .continuous
        maskLayer.contentsGravity = .resize
        deviceLayer.addSublayer(surfaceLayer)

        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
        // 누르는 도중 앱·창이 입력을 잃으면(⌘Tab, 다른 창 클릭 등) mouseUp이 오지 않을 수 있다. 그때 손가락을 뗀다.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelActiveAction() }
        }
    }

    private var flagsMonitor: Any?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let old = window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: old)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: old)
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        if let newWindow {
            isWindowVisible = newWindow.occlusionState.contains(.visible)
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey), name: NSWindow.didResignKeyNotification, object: newWindow)
            NotificationCenter.default.addObserver(self, selector: #selector(windowOcclusionDidChange), name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                guard let self, let win = self.window, win.isKeyWindow, win.firstResponder !== self else { return event }
                self.flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
                let pt = self.convert(win.mouseLocationOutsideOfEventStream, from: nil)
                if self.bounds.contains(pt) {
                    self.mouseInView = pt
                }
                self.refreshOverlay()
                self.updateHint()
                return event
            }
        } else {
            isWindowVisible = false
        }
    }

    @objc private func windowDidResignKey() { cancelActiveAction() }

    @objc private func windowOcclusionDidChange() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        guard visible != isWindowVisible else { return }
        isWindowVisible = visible
        if visible && pendingSurfaceChangeOnVisible {
            pendingSurfaceChangeOnVisible = false
            markSurfaceChanged()
        }
    }

    /// 진행 중인 조작을 마지막 커서 위치에서 끝낸다.
    private func cancelActiveAction() {
        if case .none = action { return }
        finishAction(at: mouseInView.map { mapping.displayPoint(view: $0) } ?? NPoint(0.5, 0.5))
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        refreshTimer?.invalidate()
        if let screenObserverToken, let session {
            session.removeScreenUpdateObserver(screenObserverToken)
        }
    }

    private func observe() {
        cancellables.removeAll()
        guard let model else { return }
        model.live.$touches.sink { [weak self] points in
            DispatchQueue.main.async {
                guard let self else { return }
                self.overlay.recordTouches(points)
                self.updateHint()
            }
        }.store(in: &cancellables)
        model.live.$hoverEdge.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.overlay.needsDisplay = true }
        }.store(in: &cancellables)
        model.$pins.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.overlay.needsDisplay = true
                self?.updateHint()
            }
        }.store(in: &cancellables)
        model.$pointerMode.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.window?.invalidateCursorRects(for: self!)
                self?.updateHint()
                self?.overlay.needsDisplay = true
            }
        }.store(in: &cancellables)
        model.$previewFlash.sink { [weak self] _ in
            DispatchQueue.main.async { self?.overlay.needsDisplay = true }
        }.store(in: &cancellables)
        model.$directFingers.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateHint(); self?.overlay.needsDisplay = true }
        }.store(in: &cancellables)
        // 접근성 검사: 번호 상자·격자·선택 강조를 다시 그리고, 화면에서 선택 중이면 커서·안내를 바꾼다.
        let ax = model.ax
        Publishers.MergeMany(
            ax.$state.map { _ in () }.eraseToAnyPublisher(),
            ax.$selectedIndex.map { _ in () }.eraseToAnyPublisher(),
            ax.$showGuides.map { _ in () }.eraseToAnyPublisher(),
            ax.$showGrid.map { _ in () }.eraseToAnyPublisher(),
            ax.$gridStep.map { _ in () }.eraseToAnyPublisher(),
            ax.$pickCandidates.map { _ in () }.eraseToAnyPublisher()
        ).sink { [weak self] in
            DispatchQueue.main.async { self?.overlay.needsDisplay = true }
        }.store(in: &cancellables)
        ax.$picking.removeDuplicates().sink { [weak self] picking in
            DispatchQueue.main.async {
                guard let self else { return }
                // 화면에서 선택을 켜면 진행 중인 조작을 먼저 끝낸다(눌린 손가락이 남지 않게).
                if picking { self.cancelActiveAction() }
                self.window?.invalidateCursorRects(for: self)
                self.updateHint()
                self.overlay.needsDisplay = true
            }
        }.store(in: &cancellables)
    }

    // MARK: Screen

    func attach(_ controller: DeviceController?) {
        guard controller?.session !== session else { return }
        if let screenObserverToken, let session {
            session.removeScreenUpdateObserver(screenObserverToken)
        }
        screenObserverToken = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        session = controller?.session
        surface = nil
        surfaceLayer.contents = nil
        chromeKey = ""
        guard let current = session else { return }
        reloadSurface()
        let frame: () -> Void = { [weak self] in
            guard let self else { return }
            self.damageCount += 1
            if self.lastDamage == 0 {
                self.refreshTimer?.invalidate()
                self.refreshTimer = nil
            }
            self.lastDamage = CACurrentMediaTime()
            if self.isWindowVisible && !self.isHidden {
                self.markSurfaceChanged()
            } else {
                self.pendingSurfaceChangeOnVisible = true
            }
        }
        let surfaceChanged: () -> Void = { [weak self] in self?.reloadSurface() }
        lastDamage = 0
        screenObserverToken = current.addScreenUpdateObserver(frameHandler: frame, surfaceHandler: surfaceChanged)
        // 기기에 새로 붙었을 때 인스펙터 입력창 등을 쓰고 있지 않으면 화면이 바로 키보드 입력을 받을 수 있게 한다.
        if let window, window.firstResponder == nil || window.firstResponder === window {
            window.makeFirstResponder(self)
        }
        // 일부 런타임은 화면 갱신(damage) 알림을 보내지 않는다. 알림이 한 번도 오지 않은 동안에만 30Hz로 직접 갱신하고,
        // 첫 damage 알림이 도착하면 즉시 타이머를 해제해 유휴 CPU/WindowServer 합성을 0%로 낮춘다.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            guard self.lastDamage == 0 else {
                t.invalidate()
                self.refreshTimer = nil
                return
            }
            guard self.isWindowVisible && !self.isHidden else { return }
            self.markSurfaceChanged()
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    /// IOSurface 내용이 바뀌었음을 레이어에 알린다(CALayer의 비공개 셀렉터 setContentsChanged).
    private var damageCount = 0
    private var lastDamage: CFTimeInterval = 0
    private var fpsWindowStart = Date()
    private static let logFPS = ProcessInfo.processInfo.environment["GESTUREHUB_FPS_LOG"] != nil

    private func markSurfaceChanged() {
        if Self.logFPS, Date().timeIntervalSince(fpsWindowStart) >= 1 {
            FileHandle.standardError.write("fps damage=\(damageCount)\n".data(using: .utf8)!)
            damageCount = 0
            fpsWindowStart = Date()
        }
        let selector = NSSelectorFromString("setContentsChanged")
        if surfaceLayer.responds(to: selector) {
            surfaceLayer.perform(selector)
        } else {
            surfaceLayer.contents = nil
            surfaceLayer.contents = surface
        }
    }

    private func reloadSurface() {
        guard let current = session else { return }
        surface = current.copyFramebufferSurface()
        surfaceLayer.contents = surface
        needsLayout = true
    }

    override func layout() {
        super.layout()
        updateGeometry()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        chromeKey = ""
        updateGeometry()
    }

    func updateGeometry() {
        guard let model else { return }
        let fbSize: CGSize
        if let surface {
            fbSize = CGSize(width: IOSurfaceGetWidth(surface), height: IOSurfaceGetHeight(surface))
        } else {
            fbSize = model.controller?.pixelSize ?? CGSize(width: 1206, height: 2622)
        }
        let aspect = fbSize.width > 0 ? Double(fbSize.height / fbSize.width) : 2.17
        let scale = session?.screenScale ?? 0
        let screenPt = scale > 0 ? CGSize(width: fbSize.width / scale, height: fbSize.height / scale) : fbSize

        // 화면마다 프레임이 다를 수 있다(iPhone Duo: 바깥 화면 phone15, 안쪽 화면 phone14).
        let chromeID = model.showFrame ? (session?.currentChromeIdentifier() ?? session?.chromeIdentifier) : nil
        if let chromeID, chrome?.identifier != chromeID {
            chrome = DeviceChrome.load(identifier: chromeID)
        }
        let activeChrome = model.showFrame ? chrome : nil
        chromeLayout = ChromeLayout(chrome: activeChrome, screenSize: screenPt)

        let rotation = model.displayRotation
        let canvas = chromeLayout.canvasSize
        let rotatedCanvas = rotation % 180 == 0 ? canvas : CGSize(width: canvas.height, height: canvas.width)
        // 오른쪽 베젤 옆 2단 세로 컨트롤 독과 위쪽 상태 칩 자리만 비워 기기 화면을 훨씬 크게 그린다.
        let insets = NSEdgeInsets(top: 44, left: 26, bottom: 24, right: 68)
        let available = CGRect(x: insets.left, y: insets.top,
                               width: max(10, bounds.width - insets.left - insets.right),
                               height: max(10, bounds.height - insets.top - insets.bottom))
        let zoom = min(available.width / rotatedCanvas.width, available.height / rotatedCanvas.height, 2.0)
        let shown = CGSize(width: rotatedCanvas.width * zoom, height: rotatedCanvas.height * zoom)
        let origin = CGPoint(x: available.midX - shown.width / 2, y: available.midY - shown.height / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        deviceLayer.bounds = CGRect(x: 0, y: 0, width: canvas.width * zoom, height: canvas.height * zoom)
        deviceLayer.position = CGPoint(x: origin.x + shown.width / 2, y: origin.y + shown.height / 2)
        deviceLayer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(rotation) * .pi / 180))

        func scaled(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * zoom, y: r.minY * zoom, width: r.width * zoom, height: r.height * zoom)
        }
        let screenRect = scaled(chromeLayout.screenRect)
        surfaceLayer.frame = screenRect
        chromeLayer.frame = deviceLayer.bounds
        chromeLayer.isHidden = activeChrome == nil

        let mask = session?.framebufferMaskURL
        if mask != maskURL {
            maskURL = mask
            maskLayer.contents = mask.flatMap { NSImage(contentsOf: $0) }
        }
        if maskLayer.contents != nil {
            maskLayer.frame = surfaceLayer.bounds
            surfaceLayer.mask = maskLayer
            surfaceLayer.cornerRadius = 0
        } else {
            surfaceLayer.mask = nil
            surfaceLayer.cornerRadius = min(screenRect.width, screenRect.height) * 0.08
        }

        let shadowRect = scaled(activeChrome != nil ? chromeLayout.frameRect : chromeLayout.screenRect)
        let radius = min(activeChrome.map { $0.outerCornerRadius * zoom } ?? min(shadowRect.width, shadowRect.height) * 0.09,
                         min(shadowRect.width, shadowRect.height) / 2)
        // 완성 이미지 프레임은 모서리마다 둥글기가 달라(Duo 바깥 화면) 그림 모양 그대로 그림자를 만든다.
        deviceLayer.shadowPath = activeChrome?.composite != nil ? nil
            : CGPath(roundedRect: shadowRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.commit()

        renderChromeIfNeeded(activeChrome, zoom: zoom)

        let scaledCanvas = CGSize(width: canvas.width * zoom, height: canvas.height * zoom)
        let screenInRotated = ChromeLayout.rotate(screenRect, in: scaledCanvas, by: rotation)
        mapping = DisplayMapping(rect: screenInRotated.offsetBy(dx: origin.x, dy: origin.y), rotation: rotation, framebufferAspect: aspect)
        if let activeChrome {
            inputRectsInView = zip(activeChrome.inputs, chromeLayout.inputRects).map { input, rect in
                (input, ChromeLayout.rotate(scaled(rect), in: scaledCanvas, by: rotation).offsetBy(dx: origin.x, dy: origin.y))
            }
        } else {
            inputRectsInView = []
        }
        removeAllToolTips()
        for (input, rect) in inputRectsInView {
            addToolTip(rect.insetBy(dx: -4, dy: -4), owner: input.title as NSString, userData: nil)
        }
        window?.invalidateCursorRects(for: self)
        refreshOverlay()
    }

    private func renderChromeIfNeeded(_ chrome: DeviceChrome?, zoom: CGFloat) {
        guard let chrome else { return }
        // 창 크기를 조절(zoom 변화)할 때마다 9장의 PDF 베젤을 메인 스레드에서 다시 래스터라이즈하지 않도록
        // 기기 캔버스 고유 해상도 기준으로 한 번만 비트맵을 만들고, 리사이즈 시에는 CALayer 삼선형 GPU 필터로 즉시 스케일링한다.
        let backing = min(2.0, max(1.0, window?.backingScaleFactor ?? 2.0))
        let canvasW = max(1, Int(chromeLayout.canvasSize.width.rounded()))
        let canvasH = max(1, Int(chromeLayout.canvasSize.height.rounded()))
        let key = "\(chrome.identifier)|\(canvasW)x\(canvasH)|\(Int(backing * 100))|\(pressedInputs.sorted().joined(separator: ","))"
        guard key != chromeKey else { return }
        chromeKey = key
        let image = ChromeRenderer.image(chrome: chrome, layout: chromeLayout, pressed: pressedInputs)
        let rawW = chromeLayout.canvasSize.width * backing
        let rawH = chromeLayout.canvasSize.height * backing
        let maxDim: CGFloat = 2800
        let capScale = min(1.0, maxDim / max(1.0, max(rawW, rawH)))
        let pixelSize = CGSize(width: max(1, (rawW * capScale).rounded()), height: max(1, (rawH * capScale).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: max(1, Int(pixelSize.width)), pixelsHigh: max(1, Int(pixelSize.height)),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else {
            chromeLayer.contents = image
            return
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: CGRect(origin: .zero, size: pixelSize))
        NSGraphicsContext.restoreGraphicsState()
        chromeLayer.contents = rep.cgImage
    }

    func refreshOverlay() {
        overlay.mapping = mapping
        overlay.model = model
        overlay.ghosts = currentGhosts()
        overlay.needsDisplay = true
    }

    // MARK: Cursor

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let model, model.controller != nil else { return }
        if model.ax.picking {
            addCursorRect(mapping.rect, cursor: .crosshair)
            return
        }
        switch model.pointerMode {
        case .pick: addCursorRect(mapping.rect, cursor: .crosshair)
        case .pin: addCursorRect(mapping.rect, cursor: .crosshair)
        case .touch: addCursorRect(mapping.rect, cursor: Self.touchCursor)
        }
        for (_, rect) in inputRectsInView {
            addCursorRect(rect.insetBy(dx: -4, dy: -4), cursor: .pointingHand)
        }
    }

    /// 손끝 모양의 동그란 커서(실제로 닿는 위치가 원 가운데).
    static let touchCursor: NSCursor = {
        let size = NSSize(width: 26, height: 26)
        let image = NSImage(size: size, flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3))
            NSColor.white.withAlphaComponent(0.25).setFill()
            circle.fill()
            NSColor.black.withAlphaComponent(0.55).setStroke()
            circle.lineWidth = 2.5
            circle.stroke()
            NSColor.white.setStroke()
            circle.lineWidth = 1.2
            circle.stroke()
            let dot = NSBezierPath(ovalIn: NSRect(x: rect.midX - 1.5, y: rect.midY - 1.5, width: 3, height: 3))
            NSColor.black.withAlphaComponent(0.7).setFill()
            dot.fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 13, y: 13))
    }()

    // MARK: Geometry helpers

    private func displayPoint(_ event: NSEvent) -> NPoint {
        mapping.displayPoint(view: convert(event.locationInWindow, from: nil))
    }

    private func clamped(_ p: NPoint) -> NPoint { NPoint(min(max(p.x, 0), 1), min(max(p.y, 0), 1)) }

    private func isNearScreen(_ display: NPoint) -> Bool {
        let marginX = 28 / max(1, mapping.rect.width)
        let marginY = 28 / max(1, mapping.rect.height)
        return display.x > -marginX && display.x < 1 + marginX && display.y > -marginY && display.y < 1 + marginY
    }

    private func isOnScreen(_ display: NPoint) -> Bool {
        display.x >= 0 && display.x <= 1 && display.y >= 0 && display.y <= 1
    }

    private func toFB(_ display: NPoint) -> NPoint { mapping.toFramebuffer(display: display).clamped }

    /// 가로 일렬 배치(표시 좌표 기준이라 회전해도 보이는 그대로 가로).
    private func row(around display: NPoint, count: Int) -> [NPoint] {
        let spacing = model?.directSpacing ?? 0.12
        return (0..<count).map { i in
            toFB(NPoint(display.x + (Double(i) - Double(count - 1) / 2) * spacing, display.y))
        }
    }

    /// 화면 중심을 둘러싼 원 위의 손가락(커서가 첫 손가락 위치).
    private func circle(around display: NPoint, count: Int) -> [NPoint] {
        let c = mapping.physical(NPoint(0.5, 0.5))
        let m = mapping.physical(display)
        let radius = max(0.02, hypot(m.x - c.x, m.y - c.y))
        let angle = atan2(m.y - c.y, m.x - c.x)
        return (0..<count).map { i in
            let theta = angle + Double(i) * 2 * .pi / Double(count)
            return toFB(mapping.display(physical: NPoint(c.x + cos(theta) * radius, c.y + sin(theta) * radius)))
        }
    }

    private func pinsInDisplay() -> [NPoint] {
        (model?.pins ?? []).map { mapping.toDisplay(framebuffer: $0) }
    }

    private func pinIndex(near view: CGPoint) -> Int? {
        let pins = model?.pins ?? []
        var best: (Int, CGFloat)?
        for (i, p) in pins.enumerated() {
            let v = mapping.viewPoint(framebuffer: p)
            let d = hypot(v.x - view.x, v.y - view.y)
            if d <= 20, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    private func input(at view: CGPoint) -> DeviceChrome.Input? {
        inputRectsInView.first { $0.1.insetBy(dx: -4, dy: -4).contains(view) }?.0
    }

    /// 지금 누르면 닿을 손가락 위치(미리보기용).
    private func currentGhosts() -> [NPoint] {
        guard let model, model.controller != nil, let view = mouseInView, !model.isRunning else { return [] }
        if case .none = action {} else { return [] }
        guard model.live.touches.isEmpty else { return [] }
        let display = mapping.displayPoint(view: view)
        guard isOnScreen(display), input(at: view) == nil else { return [] }
        switch model.pointerMode {
        case .pick:
            return []
        case .pin:
            return pinIndex(near: view) == nil ? [toFB(display)] : []
        case .touch:
            if flags.contains(.shift) && !flags.contains(.option) {
                return pinIndex(near: view) == nil ? [toFB(display)] : []
            }
            if !model.pins.isEmpty {
                return flags.contains(.command) ? [toFB(display)] : []
            }
            if flags.contains(.option) {
                let count = max(2, model.directFingers)
                return flags.contains(.shift) ? row(around: display, count: count) : circle(around: display, count: count)
            }
            return model.directFingers > 1 ? row(around: display, count: model.directFingers) : []
        }
    }

    // MARK: Hint

    private func updateHint() {
        guard let model else { return }
        let text = hintText(model)
        if model.live.hint != text { model.live.hint = text }
    }

    private func hintText(_ model: AppModel) -> String {
        if model.controller == nil { return "" }
        if model.ax.picking { return String(localized: "화면에서 선택: 클릭해 접근성 요소 고르기 · 터치는 보내지 않음 · Esc: 종료") }
        let touching = model.live.touches.count
        if touching > 0 { return String(localized: "\(touching)손가락 터치 중") }
        let k = model.pins.count
        switch model.pointerMode {
        case .pick:
            return String(localized: "클릭: 시작점 · ⇧클릭: 끝점 · 드래그: 방향·거리 지정")
        case .pin:
            return k == 0 ? String(localized: "클릭해서 손가락을 놓으세요 · 놓은 손가락은 드래그로 옮기고 클릭으로 뺍니다")
                          : String(localized: "손가락 \(k)개 배치됨 · 클릭: 추가 · 드래그: 옮기기 · 손가락 클릭: 빼기 · Esc: 모두 지우기")
        case .touch:
            if flags.contains(.shift) && !flags.contains(.option) {
                return String(localized: "⇧클릭: 손가락 고정 · 고정 손가락 ⇧드래그: 옮기기 · ⇧클릭: 빼기")
            }
            if k > 0 {
                if flags.contains(.option) { return String(localized: "⌥ 드래그: 고정 손가락 \(k)개를 중심 기준으로 핀치·회전") }
                if flags.contains(.command) { return String(localized: "⌘ 드래그: 고정 손가락 \(k)개는 누른 채, 커서 손가락 하나만 움직임") }
                return String(localized: "고정 손가락 \(k)개 · 클릭: \(k)손가락 탭 · 드래그: 함께 이동 · ⌥ 핀치·회전 · ⌘ 손가락 추가 · Esc 지우기")
            }
            if flags.contains(.option) && flags.contains(.shift) {
                return String(localized: "⌥⇧ 드래그: \(max(2, model.directFingers))손가락 평행 이동")
            }
            if flags.contains(.option) {
                return String(localized: "⌥ 드래그: 화면 중심 기준 \(max(2, model.directFingers))손가락 핀치·회전")
            }
            let n = model.directFingers
            return String(localized: "드래그: \(n)손가락 · ⇧클릭: 손가락 고정 · ⌥: 핀치·회전 · ⌥⇧: 평행 이동")
        }
    }

    // MARK: Mouse

    override func flagsChanged(with event: NSEvent) {
        flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        refreshOverlay()
        updateHint()
        // Mac 입력 소스 맞추기가 켜져 있으면 Caps Lock(한/영 키로 많이 쓴다)은 보내지 않는다.
        // Mac이 입력 소스를 바꾸면 그 알림으로 기기 입력 언어를 맞추므로, 같이 보내면 두 번 바뀐다.
        let isCapsLock = event.keyCode == 57
        if !(isCapsLock && model?.syncInputSource == true), model?.ax.picking != true {
            _ = forwardKey(event)
            // 기기에서 언어가 바뀌었을 수 있으니 우리가 기억한 입력 언어를 버린다.
            if isCapsLock, let udid = model?.controller?.udid { KeyboardStateCache.shared.forget(udid: udid) }
        }
        super.flagsChanged(with: event)
    }

    private func setHoverIfMoved(_ next: NPoint?, on live: LiveState) {
        switch (live.hover, next) {
        case (nil, nil):
            return
        case let (old?, cur?):
            if abs(old.x - cur.x) < 0.0008 && abs(old.y - cur.y) < 0.0008 { return }
            live.hover = cur
        default:
            live.hover = next
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard let model else { return }
        flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        let view = convert(event.locationInWindow, from: nil)
        mouseInView = view
        let display = mapping.displayPoint(view: view)
        if isOnScreen(display) {
            let fb = mapping.toFramebuffer(display: display)
            setHoverIfMoved(fb, on: model.live)
            let picking = model.ax.picking
            let edge = !picking && model.pointerMode == .touch && model.pins.isEmpty && model.edgeGestures
                && flags.isDisjoint(with: [.control, .option, .shift]) && model.directFingers == 1
                ? mapping.edge(forFramebuffer: fb) : nil
            if model.live.hoverEdge != edge { model.live.hoverEdge = edge }
            // Vision Pro: 마우스를 올린 곳으로 시선을 옮긴다(강조 효과, 누르기 전 시선 머무르기). 화면에서 선택 중에는 보내지 않는다.
            if !picking && model.family == .vision && model.pointerMode == .touch { model.visionHover(fb) }
        } else {
            setHoverIfMoved(nil, on: model.live)
            if model.live.hoverEdge != nil { model.live.hoverEdge = nil }
        }
        let hadGhosts = !overlay.ghosts.isEmpty
        let nextGhosts = currentGhosts()
        if hadGhosts || !nextGhosts.isEmpty || model.ax.picking {
            overlay.mapping = mapping
            overlay.model = model
            overlay.ghosts = nextGhosts
            overlay.needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        mouseInView = nil
        model?.live.hover = nil
        model?.live.hoverEdge = nil
        refreshOverlay()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let model, model.controller != nil, !model.isRunning else { return }
        flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        let view = convert(event.locationInWindow, from: nil)
        mouseInView = view
        dragMoved = false
        downEdge = nil

        // 화면에서 선택: 클릭한 곳의 접근성 요소만 고른다. 터치·버튼·임대 모두 보내거나 잡지 않는다.
        if model.ax.picking {
            action = .none
            let display = mapping.displayPoint(view: view)
            if isOnScreen(display), let size = model.ax.inspection?.snapshot.screenSize, size.width > 0, size.height > 0 {
                let fb = mapping.toFramebuffer(display: display)
                model.ax.pick(at: CGPoint(x: fb.x * size.width, y: fb.y * size.height))
            }
            return
        }

        if let input = input(at: view) {
            action = .chromeButton(input)
            pressedInputs.insert(input.name)
            model.sendHID(page: input.usagePage, usage: input.usage, down: true)
            needsLayout = true
            return
        }

        let display = mapping.displayPoint(view: view)
        guard isNearScreen(display) else { action = .none; return }
        let inside = clamped(display)

        switch model.pointerMode {
        case .pick:
            let fb = toFB(inside)
            if flags.contains(.shift) && model.spec.kind.usesEndPoint {
                model.spec.end = fb
            } else {
                model.spec.center = fb
            }
            action = .pick(start: fb)
            refreshOverlay()
            return

        case .pin:
            beginPinEdit(at: view, inside: inside)
            return

        case .touch:
            if flags.contains(.shift) && !flags.contains(.option) {
                beginPinEdit(at: view, inside: inside)
                return
            }
            if model.family == .vision {
                beginVision(at: view, inside: inside)
                return
            }
            if !model.pins.isEmpty {
                let base = model.pins
                if flags.contains(.command) {
                    action = .pinsPlusCursor(base: base)
                    send(.began, base + [toFB(inside)])
                } else if flags.contains(.option) {
                    let centroid = NPoint(pinsInDisplay().map(\.x).reduce(0, +) / Double(base.count),
                                          pinsInDisplay().map(\.y).reduce(0, +) / Double(base.count))
                    action = .pinsTransform(base: base, start: inside, centroid: centroid)
                    send(.began, base)
                } else {
                    action = .pinsTranslate(base: base, start: inside)
                    send(.began, base)
                }
                return
            }
            if flags.contains(.option) {
                let count = max(2, model.directFingers)
                if flags.contains(.shift) {
                    action = .row(count: count)
                    send(.began, row(around: inside, count: count))
                } else {
                    action = .centerPinch(count: count)
                    send(.began, circle(around: inside, count: count))
                }
                return
            }
            let count = model.directFingers
            action = .row(count: count)
            // 화면 가장자리 바로 안쪽이나 바깥 여백에서 누르면 시스템 엣지 제스처가 될 수 있다. ⌃를 누르면 끈다.
            if count == 1 && model.edgeGestures && !flags.contains(.control) {
                downEdge = mapping.edge(forFramebuffer: toFB(inside))
            }
            if downEdge != nil {
                // 끌기 시작할 때까지 기다린다. 길게 누르면(0.3초) 보통 터치로 시작한다.
                pendingEdgeStart = (inside, view, count)
                pendingEdgeTimer?.invalidate()
                let timer = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.startPendingTouch(asEdge: false) }
                }
                RunLoop.main.add(timer, forMode: .common)
                pendingEdgeTimer = timer
                return
            }
            send(.began, row(around: inside, count: count))
        }
    }

    /// Vision Pro: 클릭 = 보고 집기, ⌥ = 양손 핀치, ⌘ = 시점 궤도 회전, ⌘⌥ = 시점 이동.
    private func beginVision(at view: CGPoint, inside: NPoint) {
        guard let model else { return }
        if flags.contains(.command) {
            if let camera = model.visionBeginCameraDrag() {
                action = .visionCamera(start: view, camera: camera, pan: flags.contains(.option))
            } else {
                action = .none
            }
            return
        }
        if flags.contains(.option) {
            action = model.visionPinch(.began, at: toFB(inside), twoHanded: true) ? .visionTwoHand(anchor: inside) : .none
            if case .visionTwoHand = action { model.live.touches = visionTwoHandPoints(anchor: inside, cursor: inside) }
            return
        }
        action = model.visionPinch(.began, at: toFB(inside)) ? .visionPinch : .none
    }

    /// ⌥ 양손 핀치: 커서가 오른손, 누른 곳을 사이에 두고 왼손이 반대편. 처음에는 손 사이가 가로로 visionHandSpan.
    private static let visionHandSpan = 0.08

    private func visionTwoHandVector(anchor: NPoint, cursor: NPoint) -> (dx: Double, dy: Double) {
        let a = mapping.physical(anchor), c = mapping.physical(cursor)
        return (c.x - a.x + Self.visionHandSpan, c.y - a.y)
    }

    private func visionTwoHandPoints(anchor: NPoint, cursor: NPoint) -> [NPoint] {
        let a = mapping.physical(anchor)
        let v = visionTwoHandVector(anchor: anchor, cursor: cursor)
        return [NPoint(a.x - v.dx, a.y - v.dy), NPoint(a.x + v.dx, a.y + v.dy)].map { toFB(mapping.display(physical: $0)) }
    }

    private func beginPinEdit(at view: CGPoint, inside: NPoint) {
        guard let model else { return }
        if let index = pinIndex(near: view) {
            action = .movePin(index: index)
        } else if model.pins.count < 10 {
            model.pins.append(toFB(inside))
            action = .movePin(index: model.pins.count - 1)
            dragMoved = true // 새로 놓은 손가락은 놓자마자 지우지 않는다.
        } else {
            action = .none
            model.showToast(String(localized: "손가락은 10개까지 놓을 수 있습니다"), error: true)
        }
        refreshOverlay()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let model else { return }
        let view = convert(event.locationInWindow, from: nil)
        mouseInView = view
        let display = mapping.displayPoint(view: view)
        dragMoved = true
        switch action {
        case .none, .chromeButton:
            return
        case .pick(let start):
            applyPickDrag(from: start, to: toFB(clamped(display)))
        case .movePin(let index):
            guard index < model.pins.count else { return }
            model.pins[index] = toFB(clamped(display))
        case .row(let count):
            if let pending = pendingEdgeStart {
                guard hypot(view.x - pending.view.x, view.y - pending.view.y) >= Self.edgeDragThreshold else { return }
                startPendingTouch(asEdge: true)
            }
            send(.moved, row(around: display, count: count))
        case .centerPinch(let count):
            send(.moved, circle(around: display, count: count))
        case .pinsTranslate(let base, let start):
            let delta = display - start
            send(.moved, base.map { toFB(mapping.toDisplay(framebuffer: $0) + delta) })
        case .pinsTransform(let base, let start, let centroid):
            let c = mapping.physical(centroid)
            let m0 = mapping.physical(start)
            let m1 = mapping.physical(display)
            let r0 = max(0.005, hypot(m0.x - c.x, m0.y - c.y))
            let scale = hypot(m1.x - c.x, m1.y - c.y) / r0
            let rotation = atan2(m1.y - c.y, m1.x - c.x) - atan2(m0.y - c.y, m0.x - c.x)
            send(.moved, base.map { fb in
                let p = mapping.physical(mapping.toDisplay(framebuffer: fb))
                let dx = (p.x - c.x) * scale, dy = (p.y - c.y) * scale
                let q = NPoint(c.x + dx * cos(rotation) - dy * sin(rotation), c.y + dx * sin(rotation) + dy * cos(rotation))
                return toFB(mapping.display(physical: q))
            })
        case .pinsPlusCursor(let base):
            send(.moved, base + [toFB(display)])
        case .visionPinch:
            model.visionPinch(.moved, at: toFB(clamped(display)))
        case .visionTwoHand(let anchor):
            let v = visionTwoHandVector(anchor: anchor, cursor: display)
            let scale = max(0.1, hypot(v.dx, v.dy) / Self.visionHandSpan)
            model.visionTwoHand(VisionTwoHandChange(scale: scale, rotation: atan2(v.dy, v.dx) * 180 / .pi))
            model.live.touches = visionTwoHandPoints(anchor: anchor, cursor: display)
        case .visionCamera(let start, let camera, let pan):
            // 뷰 좌표는 위가 +y이므로 아래로 끈 거리는 start.y - view.y.
            let isFlipped = self.isFlipped
            model.visionCameraDrag(from: camera, dx: view.x - start.x, dy: isFlipped ? view.y - start.y : start.y - view.y, pan: pan)
        }
        model.live.hover = isOnScreen(display) ? mapping.toFramebuffer(display: display) : nil
    }

    override func mouseUp(with event: NSEvent) {
        finishAction(at: displayPoint(event))
    }

    /// 기다리던 가장자리 터치를 보낸다. asEdge가 false면 엣지 제스처 표시 없이 보통 터치로 보낸다.
    private func startPendingTouch(asEdge: Bool) {
        pendingEdgeTimer?.invalidate()
        pendingEdgeTimer = nil
        guard let pending = pendingEdgeStart else { return }
        pendingEdgeStart = nil
        if !asEdge { downEdge = nil }
        send(.began, row(around: pending.display, count: pending.count))
    }

    private func finishAction(at display: NPoint) {
        guard let model else { return }
        // 끌지 않고 뗀 가장자리 터치는 보통 탭이다. 누른 자리에서 시작하고 뗀다.
        var display = display
        if let pending = pendingEdgeStart {
            display = pending.display
            startPendingTouch(asEdge: false)
        }
        switch action {
        case .none, .pick:
            break
        case .chromeButton(let input):
            model.sendHID(page: input.usagePage, usage: input.usage, down: false)
            pressedInputs.remove(input.name)
            needsLayout = true
        case .movePin(let index):
            // 움직이지 않고 클릭만 했으면 그 손가락을 뺀다.
            if !dragMoved, index < model.pins.count { model.pins.remove(at: index) }
        case .row(let count):
            send(.ended, row(around: display, count: count))
        case .centerPinch(let count):
            send(.ended, circle(around: display, count: count))
        case .pinsTranslate, .pinsTransform, .pinsPlusCursor:
            send(.ended, model.live.touches.isEmpty ? model.pins : model.live.touches)
        case .visionPinch, .visionTwoHand:
            model.visionPinch(.ended, at: toFB(clamped(display)))
        case .visionCamera:
            break
        }
        action = .none
        downEdge = nil
        refreshOverlay()
    }

    private func send(_ phase: TouchPhase, _ points: [NPoint]) {
        model?.directTouch(TouchSample(t: 0, phase: phase, points: points, edge: downEdge))
        if phase == .began { model?.live.hoverEdge = nil }
    }

    private func applyPickDrag(from start: NPoint, to fb: NPoint) {
        guard let model else { return }
        let geometry = model.geometry
        let dPhys = geometry.toPhysical(fb) - geometry.toPhysical(start)
        let length = hypot(dPhys.x, dPhys.y)
        guard length > 0.01 else { return }
        switch model.spec.kind {
        case .drag, .dragAndDrop:
            model.spec.end = fb
        case .swipe:
            if abs(dPhys.x) > abs(dPhys.y) {
                model.spec.direction = dPhys.x > 0 ? .right : .left
            } else {
                model.spec.direction = dPhys.y > 0 ? .down : .up
            }
            model.spec.distance = min(1.2, length)
            model.spec.center = NPoint((start.x + fb.x) / 2, (start.y + fb.y) / 2)
        case .pinch, .pinchRotate:
            model.spec.endRadius = min(0.6, length)
        case .rotate:
            model.spec.startRadius = min(0.6, length)
            model.spec.endRadius = min(0.6, length)
        default:
            break
        }
        refreshOverlay()
    }

    // MARK: Context menu

    private var menuPoint: NPoint?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let model, model.controller != nil else { return nil }
        let display = displayPoint(event)
        guard isOnScreen(display) else { return nil }
        menuPoint = toFB(display)
        let menu = NSMenu()
        func item(_ title: String, _ symbol: String, _ selector: Selector, enabled: Bool = true) {
            let mi = NSMenuItem(title: title, action: enabled ? selector : nil, keyEquivalent: "")
            mi.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            mi.target = self
            menu.addItem(mi)
        }
        item(String(localized: "여기에 손가락 고정"), "plus.circle", #selector(menuAddPin))
        item(String(localized: "고정 손가락 모두 지우기"), "xmark.circle", #selector(menuClearPins), enabled: !model.pins.isEmpty)
        menu.addItem(.separator())
        let tapFingers = max(1, model.pins.isEmpty ? model.directFingers : model.pins.count)
        item(String(localized: "여기를 \(tapFingers)손가락으로 탭"), "hand.tap", #selector(menuTap))
        item(String(localized: "여기를 길게 누르기"), "hand.point.up.braille", #selector(menuLongPress))
        item(String(localized: "여기를 두 번 탭"), "hand.tap.fill", #selector(menuDoubleTap))
        menu.addItem(.separator())
        item(String(localized: "여기를 제스처 시작점으로"), "scope", #selector(menuSetStart))
        item(String(localized: "여기를 제스처 끝점으로"), "flag", #selector(menuSetEnd), enabled: model.spec.kind.usesEndPoint)
        menu.addItem(.separator())
        item(String(localized: "좌표 복사"), "doc.on.doc", #selector(menuCopyPoint))
        return menu
    }

    @objc private func menuAddPin() {
        guard let p = menuPoint, let model, model.pins.count < 10 else { return }
        model.pins.append(p)
    }

    @objc private func menuClearPins() { model?.clearPins() }

    private func quickGesture(_ kind: GestureKind, taps: Int = 1) {
        guard let model, let p = menuPoint else { return }
        var spec = GestureSpec(kind: kind)
        spec.center = p
        spec.taps = taps
        spec.fingers = model.pins.isEmpty ? model.directFingers : 1
        if !model.pins.isEmpty {
            // 고정 손가락이 있으면 그 배치 그대로 누른다.
            let pins = model.pins
            let hold = kind == .longPress ? 1.0 : 0.06
            var seq = TouchSequence()
            for _ in 0..<taps {
                seq.append(StrokeBuilder.stroke(fingers: pins.count, position: { _, i in pins[i] }, holdAfter: hold), gap: 0.12)
            }
            model.run(.touches(seq))
            return
        }
        model.runGesture(spec)
    }

    @objc private func menuTap() { quickGesture(.tap) }
    @objc private func menuDoubleTap() { quickGesture(.tap, taps: 2) }
    @objc private func menuLongPress() { quickGesture(.longPress) }
    @objc private func menuSetStart() { if let p = menuPoint { model?.spec.center = p } }
    @objc private func menuSetEnd() { if let p = menuPoint { model?.spec.end = p } }

    @objc private func menuCopyPoint() {
        guard let p = menuPoint else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(format: "%.3f %.3f", p.x, p.y), forType: .string)
        model?.showToast(String(localized: "좌표를 복사했습니다"))
    }

    // MARK: Trackpad → 2손가락

    private func trackpadPoints() -> [NPoint] {
        guard let center = trackpadCenter else { return [] }
        let c = mapping.physical(center)
        return (0..<2).map { i in
            let theta = trackpadAngle + Double(i) * .pi - .pi / 4
            return toFB(mapping.display(physical: NPoint(c.x + cos(theta) * trackpadRadius, c.y + sin(theta) * trackpadRadius)))
        }
    }

    private func trackpadUpdate(phase: NSEvent.Phase, location: NPoint) {
        guard let model, model.controller != nil, model.pointerMode == .touch, !model.isRunning else { return }
        // 화면에서 선택 중에는 새 터치를 시작하지 않는다(이미 누른 손가락은 끝까지 뗀다).
        if model.ax.picking && !trackpadActive { return }
        if phase.contains(.began) && !trackpadActive {
            trackpadActive = true
            trackpadCenter = clamped(location)
            trackpadRadius = 0.08
            trackpadAngle = 0
            model.directTouch(TouchSample(t: 0, phase: .began, points: trackpadPoints()))
        } else if trackpadActive && (phase.contains(.ended) || phase.contains(.cancelled)) {
            trackpadActive = false
            model.directTouch(TouchSample(t: 0, phase: .ended, points: trackpadPoints()))
            trackpadCenter = nil
        } else if trackpadActive {
            model.directTouch(TouchSample(t: 0, phase: .moved, points: trackpadPoints()))
        }
    }

    override func magnify(with event: NSEvent) {
        if trackpadActive {
            trackpadRadius = min(0.7, max(0.02, trackpadRadius * (1 + Double(event.magnification))))
        }
        trackpadUpdate(phase: event.phase, location: displayPoint(event))
    }

    override func rotate(with event: NSEvent) {
        if trackpadActive {
            trackpadAngle -= Double(event.rotation) * .pi / 180
        }
        trackpadUpdate(phase: event.phase, location: displayPoint(event))
    }

    /// 트랙패드 두 손가락 스크롤·마우스 휠을 한 손가락 드래그로 바꾼다.
    override func scrollWheel(with event: NSEvent) {
        guard let model, model.controller != nil, model.pointerMode == .touch, !model.isRunning, !model.ax.picking else { return }
        if !event.momentumPhase.isEmpty { return }
        // Watch·Vision Pro: 스크롤을 디지털 크라운 회전으로 보낸다.
        if model.family == .watch || model.family == .vision {
            let unit = event.hasPreciseScrollingDeltas ? 12.0 : 1.0
            crownAccumulator += Double(event.scrollingDeltaY) / unit
            let steps = crownAccumulator.rounded(.towardZero)
            if steps != 0 {
                crownAccumulator -= steps
                model.crownStep(-steps)
            }
            return
        }
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        let dx = Double(event.scrollingDeltaX) * factor / Double(max(1, mapping.rect.width))
        let dy = Double(event.scrollingDeltaY) * factor / Double(max(1, mapping.rect.height))
        if event.phase.isEmpty {
            // 마우스 휠: 칸마다 같은 손가락의 목표 위치를 옮기고, 손가락은 프레임마다 목표를 따라간다.
            // 한 칸을 한 번에 옮기면 기기가 손가락이 순간 이동한 것으로 보고 팬 이동을 0으로 끝낸다.
            if scrollPoint == nil {
                let p = clamped(displayPoint(event))
                scrollPoint = p
                wheelTarget = p
                model.directTouch(TouchSample(t: 0, phase: .began, points: [toFB(p)]))
            }
            if wheelTarget == nil { wheelTarget = scrollPoint }
            if let target = wheelTarget {
                wheelTarget = clamped(NPoint(target.x + dx, target.y + dy))
            }
            startWheelFollow()
            return
        }
        stopWheelFollow()
        if event.phase.contains(.began) {
            let p = clamped(displayPoint(event))
            scrollPoint = p
            model.directTouch(TouchSample(t: 0, phase: .began, points: [toFB(p)]))
            armScrollWatchdog()
        } else if let p = scrollPoint {
            armScrollWatchdog()
            let next = clamped(NPoint(p.x + dx, p.y + dy))
            scrollPoint = next
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                model.directTouch(TouchSample(t: 0, phase: .ended, points: [toFB(next)]))
                scrollPoint = nil
            } else {
                model.directTouch(TouchSample(t: 0, phase: .moved, points: [toFB(next)]))
            }
        }
    }

    /// 휠 목표를 따라 손가락을 한 프레임(60Hz)마다 옮긴다. 시뮬레이터 터치 인코더가 16ms보다 촘촘한 이동을 버리므로 맞춘다. 목표에 닿고 휠이 0.15초 멈추면 뗀다.
    private func startWheelFollow() {
        scrollWatchdog?.invalidate()
        scrollWatchdog = nil
        wheelIdleSince = nil
        guard wheelTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.wheelStep() }
        }
        RunLoop.main.add(timer, forMode: .common)
        wheelTimer = timer
    }

    private var wheelIdleSince: Date?

    private func wheelStep() {
        guard let model, let p = scrollPoint, let target = wheelTarget else { stopWheelFollow(); return }
        let gap = NPoint(target.x - p.x, target.y - p.y)
        let distance = (gap.x * gap.x + gap.y * gap.y).squareRoot()
        if distance < 0.0005 {
            if wheelIdleSince == nil { wheelIdleSince = Date() }
            if let since = wheelIdleSince, Date().timeIntervalSince(since) >= 0.15 {
                model.directTouch(TouchSample(t: 0, phase: .ended, points: [toFB(p)]))
                scrollPoint = nil
                stopWheelFollow()
            }
            return
        }
        wheelIdleSince = nil
        // 남은 거리의 35%씩, 한 프레임에 최소 0.006(화면 비율)만큼 다가간다.
        let step = min(distance, max(distance * 0.35, 0.006))
        let next = NPoint(p.x + gap.x / distance * step, p.y + gap.y / distance * step)
        scrollPoint = next
        model.directTouch(TouchSample(t: 0, phase: .moved, points: [toFB(next)]))
    }

    private func stopWheelFollow() {
        wheelTimer?.invalidate()
        wheelTimer = nil
        wheelTarget = nil
        wheelIdleSince = nil
    }

    /// 스크롤 끝 신호가 오지 않으면(창 밖으로 나가는 등) 손가락이 눌린 채 남지 않게 떼어 준다.
    private func armScrollWatchdog(after interval: TimeInterval = 0.6) {
        scrollWatchdog?.invalidate()
        scrollWatchdog = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.scrollPoint, let model = self.model else { return }
                model.directTouch(TouchSample(t: 0, phase: .ended, points: [self.toFB(p)]))
                self.scrollPoint = nil
            }
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        // 화면에서 선택 중: Esc는 선택을 끝내고 보통 입력으로 돌아간다. 다른 키도 기기로 보내지 않는다.
        if let model, model.ax.picking {
            if event.keyCode == 53 { model.ax.picking = false } else { super.keyDown(with: event) }
            return
        }
        // Esc: 고정 손가락이 있으면 지운다(기기로 보내지 않음).
        if event.keyCode == 53, let model, !model.pins.isEmpty {
            model.clearPins()
            return
        }
        if !forwardKey(event) { super.keyDown(with: event) }
    }

    override func keyUp(with event: NSEvent) {
        if model?.ax.picking == true { super.keyUp(with: event); return }
        if !forwardKey(event) { super.keyUp(with: event) }
    }

    private func forwardKey(_ event: NSEvent) -> Bool {
        guard let model, let controller = model.controller, model.forwardKeyboard else { return false }
        if event.modifierFlags.contains(.command) { return false }
        if event.type == .keyDown, !model.claimInput() { return true }
        // 시뮬레이터의 하드웨어 키보드 서비스가 빠졌으면(DeviceHub가 dtuhidd를 켠 뒤) Indigo 키는 닿지 않는다.
        // 키코드를 HID usage로 바꿔 도우미로 넣는다.
        if controller.keyboardNeedsHelperNow, let usage = Keyboard.hidUsage(macKeyCode: event.keyCode) {
            switch event.type {
            case .keyDown: return (try? controller.key(usage, down: true)) != nil
            case .keyUp: return (try? controller.key(usage, down: false)) != nil
            case .flagsChanged:
                if event.keyCode == 57 { // Caps Lock은 누를 때마다 켜고 끈다.
                    try? controller.key(usage, down: true)
                    return (try? controller.key(usage, down: false)) != nil
                }
                return (try? controller.key(usage, down: Self.modifierIsDown(event))) != nil
            default: return false
            }
        }
        return (try? controller.session.sendKeyboardEvent(event)) != nil
    }

    /// flagsChanged 이벤트의 수정 키가 지금 눌렸는지.
    private static func modifierIsDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 0x38, 0x3C: return event.modifierFlags.contains(.shift)
        case 0x3B, 0x3E: return event.modifierFlags.contains(.control)
        case 0x3A, 0x3D: return event.modifierFlags.contains(.option)
        case 0x37, 0x36: return event.modifierFlags.contains(.command)
        default: return false
        }
    }
}

/// 손가락, 궤적, 고정 손가락, 미리보기, 제스처 경로, 가장자리 힌트를 그리는 오버레이.
final class OverlayView: NSView {
    var mapping = DisplayMapping(rect: .zero, rotation: 0, framebufferAspect: 2.17)
    weak var model: AppModel?
    var ghosts: [NPoint] = []

    private var trails: [[NPoint]] = []
    private var fadeStart: Date?
    private var fadeTimer: Timer?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static let palette: [NSColor] = [.systemBlue, .systemPink, .systemGreen, .systemOrange, .systemPurple,
                                     .systemTeal, .systemRed, .systemYellow, .systemIndigo, .systemBrown]

    /// 손가락 위치가 바뀔 때마다 궤적을 쌓고, 모두 떼면 서서히 지운다.
    func recordTouches(_ points: [NPoint]) {
        if points.isEmpty {
            if !trails.isEmpty && fadeStart == nil {
                fadeStart = Date()
                fadeTimer?.invalidate()
                fadeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
                    guard let self else { timer.invalidate(); return }
                    if Date().timeIntervalSince(self.fadeStart ?? Date()) > 0.7 {
                        self.trails = []
                        self.fadeStart = nil
                        timer.invalidate()
                    }
                    self.needsDisplay = true
                }
            }
        } else {
            if fadeStart != nil || trails.count != points.count {
                trails = points.map { [$0] }
                fadeStart = nil
                fadeTimer?.invalidate()
            } else {
                for (i, p) in points.enumerated() {
                    trails[i].append(p)
                    if trails[i].count > 120 { trails[i].removeFirst(trails[i].count - 120) }
                }
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let model, model.controller != nil, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let touching = !model.live.touches.isEmpty

        drawAccessibility(ctx, ax: model.ax, hover: model.live.hover)

        if let edge = model.live.hoverEdge, !touching { drawEdgeHint(ctx, edge: edge) }

        // 제스처 미리보기: 위치 지정 도구일 때, 또는 제스처 설정을 바꾼 직후 잠깐만 보여 준다.
        if !model.isRunning && !touching && (model.pointerMode == .pick || model.previewFlash) {
            drawPlan(ctx, model: model)
        }

        if model.showTouches && model.showTrails { drawTrails(ctx) }

        if !touching {
            for (i, p) in model.pins.enumerated() { drawPin(ctx, at: p, index: i) }
            for p in ghosts { drawGhost(ctx, at: p) }
        }

        if model.showTouches {
            for (i, p) in model.live.touches.enumerated() { drawTouch(ctx, at: p, index: i) }
        }
    }

    // MARK: 접근성 안내선(읽기 전용 표시)

    /// 번호 상자 자리 캐시. 마우스가 움직일 때마다 수백 개 번호표 자리를 다시 계산하지 않는다.
    private var guideCache: (key: String, boxes: [(CGRect, SimulatorAXGuideSwatch)], badges: [(CGRect, Int, SimulatorAXGuideSwatch)])?

    /// 기기 화면 포인트 사각형(세로 화면 기준)을 뷰 사각형으로. 회전을 따라 두 모서리를 옮겨 감싼다.
    private func viewRect(_ frame: CGRect, screen: CGSize) -> CGRect? {
        guard screen.width > 0, screen.height > 0 else { return nil }
        let a = mapping.viewPoint(framebuffer: NPoint(frame.minX / screen.width, frame.minY / screen.height))
        let b = mapping.viewPoint(framebuffer: NPoint(frame.maxX / screen.width, frame.maxY / screen.height))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func drawAccessibility(_ ctx: CGContext, ax: AXInspectorModel, hover: NPoint?) {
        guard let inspection = ax.inspection else { return }
        let screen = inspection.snapshot.screenSize
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // 미러 바깥으로 번지지 않게 화면 사각형으로 자른다.
        ctx.clip(to: mapping.rect)

        if ax.showGrid, ax.gridStep > 0, screen.width > 0, screen.height > 0 {
            let step = max(4, ax.gridStep, Double(max(screen.width, screen.height)) / 200)
            ctx.setLineWidth(1)
            for pass in 0..<2 {
                // 어두운 선 위에 밝은 선을 겹쳐 어떤 앱 화면에서도 보이게 한다.
                ctx.setStrokeColor(pass == 0 ? NSColor.black.withAlphaComponent(0.35).cgColor : NSColor.white.withAlphaComponent(0.45).cgColor)
                ctx.setLineDash(phase: 0, lengths: pass == 0 ? [] : [2, 2])
                var x = step
                while x < Double(screen.width) {
                    ctx.move(to: mapping.viewPoint(framebuffer: NPoint(x / Double(screen.width), 0)))
                    ctx.addLine(to: mapping.viewPoint(framebuffer: NPoint(x / Double(screen.width), 1)))
                    x += step
                }
                var y = step
                while y < Double(screen.height) {
                    ctx.move(to: mapping.viewPoint(framebuffer: NPoint(0, y / Double(screen.height))))
                    ctx.addLine(to: mapping.viewPoint(framebuffer: NPoint(1, y / Double(screen.height))))
                    y += step
                }
                ctx.strokePath()
            }
            ctx.setLineDash(phase: 0, lengths: [])
        }

        if ax.showGuides {
            let elements = inspection.snapshot.elements
            let key = "\(inspection.capturedAt.timeIntervalSince1970)|\(mapping.rect)|\(mapping.rotation)|\(elements.count)"
            if guideCache?.key != key {
                var boxes: [(CGRect, SimulatorAXGuideSwatch)] = [], anchors: [CGPoint] = [], sizes: [CGSize] = []
                var meta: [(Int, SimulatorAXGuideSwatch)] = []
                let font = NSFont.systemFont(ofSize: 10, weight: .bold)
                for e in elements where e.frame.width > 0 && e.frame.height > 0 && !e.offScreen {
                    guard let r = viewRect(e.frame, screen: e.screenSize.width > 0 ? e.screenSize : screen) else { continue }
                    let swatch = SimulatorAXGuideRenderer.swatch(for: e.index)
                    boxes.append((r, swatch))
                    let size = ("\(e.index)" as NSString).size(withAttributes: [.font: font])
                    anchors.append(CGPoint(x: r.minX - mapping.rect.minX, y: r.minY - mapping.rect.minY))
                    sizes.append(CGSize(width: ceil(size.width) + 6, height: ceil(size.height) + 2))
                    meta.append((e.index, swatch))
                }
                // 번호표끼리 가리지 않게 미러 화면 안에서 비켜 놓는다(GestureKit 렌더러와 같은 배치).
                let rects = SimulatorAXGuideRenderer.layoutBadges(anchors: anchors, sizes: sizes, canvas: mapping.rect.size, gap: 1)
                let badges = zip(rects, meta).map { (r, m) in (r.offsetBy(dx: mapping.rect.minX, dy: mapping.rect.minY), m.0, m.1) }
                guideCache = (key, boxes, badges)
            }
            if let cache = guideCache {
                ctx.setLineWidth(1)
                for (r, swatch) in cache.boxes {
                    ctx.setStrokeColor(swatch.fill.nsColor.withAlphaComponent(0.9).cgColor)
                    ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
                }
                let font = NSFont.systemFont(ofSize: 10, weight: .bold)
                for (r, index, swatch) in cache.badges {
                    ctx.setFillColor(swatch.fill.nsColor.cgColor)
                    ctx.fill(r)
                    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: swatch.label.nsColor]
                    let text = "\(index)" as NSString
                    let size = text.size(withAttributes: attrs)
                    text.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
                }
            }
        }

        // 화면에서 선택 중: 커서 아래 후보를 점선으로(아직 고르지 않음).
        if ax.picking, let hover, screen.width > 0, screen.height > 0,
           let candidate = inspection.snapshot.hitCandidates(at: CGPoint(x: hover.x * screen.width, y: hover.y * screen.height)).first,
           candidate.index != ax.selectedIndex, let r = viewRect(candidate.frame, screen: screen) {
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.stroke(r.insetBy(dx: 0.75, dy: 0.75))
            ctx.setLineDash(phase: 0, lengths: [])
        }

        // 고른 요소: 강조색 점선 + 바깥 어두운 테두리(색 말고 선 모양으로도 구분된다).
        if let selected = ax.selected, let r = viewRect(selected.frame, screen: screen) {
            let accent = ThemeStore.drawing.accentNSColor
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(4)
            ctx.stroke(r.insetBy(dx: -1, dy: -1))
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.stroke(r.insetBy(dx: -1, dy: -1))
            ctx.setLineDash(phase: 0, lengths: [])
        }
    }

    /// 손가락 뒤를 짧게 따라오다 사라지는 꼬리. 최근 위치 몇 개만 그린다.
    private func drawTrails(_ ctx: CGContext) {
        let fade = fadeStart.map { max(0, 1 - Date().timeIntervalSince($0) / 0.35) } ?? 1
        guard fade > 0 else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for trail in trails where trail.count > 1 {
            let tail = Array(trail.suffix(14)).map { mapping.viewPoint(framebuffer: $0) }
            // 꼬리 끝으로 갈수록 가늘고 흐리게
            for i in 1..<tail.count {
                let t = CGFloat(i) / CGFloat(tail.count - 1)
                ctx.setStrokeColor((ThemeStore.drawing.touchMarkColor ?? .white).withAlphaComponent(0.75 * t * fade).cgColor)
                ctx.setLineWidth(2 + 8 * t)
                ctx.move(to: tail[i - 1])
                ctx.addLine(to: tail[i])
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    /// 닿아 있는 손가락: Simulator처럼 흰 반투명 원에 번호.
    private func drawTouch(_ ctx: CGContext, at p: NPoint, index: Int) {
        let v = mapping.viewPoint(framebuffer: p)
        let r: CGFloat = 20
        let rect = CGRect(x: v.x - r, y: v.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 6, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor((ThemeStore.drawing.touchMarkColor?.withAlphaComponent(0.4) ?? NSColor.white.withAlphaComponent(0.55)).cgColor)
        ctx.fillEllipse(in: rect)
        ctx.restoreGState()
        ctx.setStrokeColor((ThemeStore.drawing.touchMarkColor ?? NSColor.black.withAlphaComponent(0.25)).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        if model?.live.touches.count ?? 0 > 1 {
            drawLabel("\(index + 1)", at: v, color: NSColor.black.withAlphaComponent(0.7), size: 12)
        }
    }

    /// 고정해 둔 손가락: 강조색 테두리와 번호 배지.
    private func drawPin(_ ctx: CGContext, at p: NPoint, index: Int) {
        let v = mapping.viewPoint(framebuffer: p)
        let accent = ThemeStore.drawing.accentNSColor
        let r: CGFloat = 19
        let rect = CGRect(x: v.x - r, y: v.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 6, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.35).cgColor)
        ctx.fillEllipse(in: rect)
        ctx.restoreGState()
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(2.5)
        ctx.strokeEllipse(in: rect.insetBy(dx: 1.25, dy: 1.25))
        let badge = CGRect(x: v.x + 9, y: v.y - 24, width: 17, height: 17)
        ctx.setFillColor(accent.cgColor)
        ctx.fillEllipse(in: badge)
        drawLabel("\(index + 1)", at: CGPoint(x: badge.midX, y: badge.midY), color: .white, size: 10)
    }

    /// 누르면 닿을 위치(미리보기): 흰 점선 원.
    private func drawGhost(_ ctx: CGContext, at p: NPoint) {
        let v = mapping.viewPoint(framebuffer: p)
        let r: CGFloat = 18
        let rect = CGRect(x: v.x - r, y: v.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.strokeEllipse(in: rect.insetBy(dx: 1, dy: 1))
        ctx.restoreGState()
    }

    private func drawLabel(_ text: String, at p: CGPoint, color: NSColor, size: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
        let s = text as NSString
        let sz = s.size(withAttributes: attrs)
        s.draw(at: CGPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2), withAttributes: attrs)
    }

    private func drawEdgeHint(_ ctx: CGContext, edge: ScreenEdge) {
        let (a, b): (NPoint, NPoint)
        switch edge {
        case .top: (a, b) = (NPoint(0.2, 0.004), NPoint(0.8, 0.004))
        case .bottom: (a, b) = (NPoint(0.2, 0.996), NPoint(0.8, 0.996))
        case .left: (a, b) = (NPoint(0.004, 0.25), NPoint(0.004, 0.75))
        case .right: (a, b) = (NPoint(0.996, 0.25), NPoint(0.996, 0.75))
        }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(ThemeStore.drawing.accentNSColor.withAlphaComponent(0.9).cgColor)
        ctx.setShadow(offset: .zero, blur: 12, color: ThemeStore.drawing.accentNSColor.cgColor)
        ctx.setLineWidth(6)
        ctx.move(to: mapping.viewPoint(framebuffer: a))
        ctx.addLine(to: mapping.viewPoint(framebuffer: b))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 인스펙터에서 고른 제스처가 어디서 어디로 움직일지 보여 준다(강조색 점선 경로와 시작·끝 라벨).
    private func drawPlan(_ ctx: CGContext, model: AppModel) {
        let accent = ThemeStore.drawing.accentNSColor
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 3, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        for stroke in model.preview.strokes {
            for path in stroke {
                guard let first = path.first else { continue }
                if path.count > 1 {
                    ctx.setStrokeColor(accent.withAlphaComponent(0.9).cgColor)
                    ctx.setLineWidth(2.5)
                    ctx.setLineCap(.round)
                    ctx.setLineDash(phase: 0, lengths: [7, 5])
                    ctx.move(to: mapping.viewPoint(framebuffer: first))
                    for p in path.dropFirst() { ctx.addLine(to: mapping.viewPoint(framebuffer: p)) }
                    ctx.strokePath()
                    ctx.setLineDash(phase: 0, lengths: [])
                    drawArrowHead(ctx, path: path, color: accent)
                }
                let v = mapping.viewPoint(framebuffer: first)
                let rect = CGRect(x: v.x - 15, y: v.y - 15, width: 30, height: 30)
                ctx.setFillColor(NSColor.white.withAlphaComponent(0.4).cgColor)
                ctx.fillEllipse(in: rect)
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: rect)
            }
        }
        ctx.restoreGState()
        drawTag(at: model.spec.center, text: String(localized: "시작"), offsetY: -30)
        if model.spec.kind.usesEndPoint { drawTag(at: model.spec.end, text: String(localized: "끝"), offsetY: 30) }
    }

    private func drawArrowHead(_ ctx: CGContext, path: [NPoint], color: NSColor) {
        guard path.count >= 2 else { return }
        let a = mapping.viewPoint(framebuffer: path[max(0, path.count - 4)])
        let b = mapping.viewPoint(framebuffer: path[path.count - 1])
        guard hypot(b.x - a.x, b.y - a.y) > 0.5 else { return }
        let angle = atan2(b.y - a.y, b.x - a.x)
        let size: CGFloat = 12
        ctx.setFillColor(color.cgColor)
        ctx.move(to: b)
        ctx.addLine(to: CGPoint(x: b.x - size * cos(angle - 0.45), y: b.y - size * sin(angle - 0.45)))
        ctx.addLine(to: CGPoint(x: b.x - size * cos(angle + 0.45), y: b.y - size * sin(angle + 0.45)))
        ctx.closePath()
        ctx.fillPath()
    }

    /// 강조색 캡슐 라벨("시작", "끝").
    private func drawTag(at p: NPoint, text: String, offsetY: CGFloat) {
        let v = mapping.viewPoint(framebuffer: p)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        let rect = CGRect(x: v.x - size.width / 2 - 8, y: v.y + offsetY - size.height / 2 - 3, width: size.width + 16, height: size.height + 6)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        ThemeStore.drawing.accentNSColor.setFill()
        path.fill()
        (text as NSString).draw(at: CGPoint(x: rect.minX + 8, y: rect.minY + 3), withAttributes: attrs)
    }
}

struct ScreenView: NSViewRepresentable {
    @ObservedObject var model: AppModel

    func makeNSView(context: Context) -> ScreenNSView {
        let view = ScreenNSView(frame: .zero)
        view.model = model
        view.attach(model.controller)
        return view
    }

    func updateNSView(_ view: ScreenNSView, context: Context) {
        view.model = model
        view.attach(model.controller)
        view.updateGeometry()
    }
}
