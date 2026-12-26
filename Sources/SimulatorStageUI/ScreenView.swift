import SwiftUI
import AppKit
import Combine
import QuartzCore
import IOSurface
import GestureKit
#if canImport(SimBridge)
import SimBridge
#endif

fileprivate extension SimulatorAXGuideColor {
    var stageNSColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

/// 화면 미러와 오버레이의 좌표 변환.
/// - 프레임버퍼 좌표(u,v): 시뮬레이터 세로 화면 기준 0~1
/// - 표시 좌표(a,b): 뷰에 보이는 화면 사각형 기준 0~1 (회전 반영)
/// - 물리 좌표: 표시 좌표에 화면비를 곱한 값(가로 1 기준). 원형 배치·회전 계산에 쓴다.
public struct DisplayMapping: Equatable, Sendable {
    public var rect: CGRect
    public var rotation: Int
    public var framebufferAspect: Double

    public init(rect: CGRect, rotation: Int, framebufferAspect: Double) {
        self.rect = rect
        self.rotation = rotation
        self.framebufferAspect = framebufferAspect
    }

    public var displayAspect: Double { rotation % 180 == 0 ? framebufferAspect : 1 / framebufferAspect }

    public func toFramebuffer(display p: NPoint) -> NPoint {
        switch ((rotation % 360) + 360) % 360 {
        case 90: return NPoint(p.y, 1 - p.x)
        case 180: return NPoint(1 - p.x, 1 - p.y)
        case 270: return NPoint(1 - p.y, p.x)
        default: return p
        }
    }

    public func toDisplay(framebuffer p: NPoint) -> NPoint {
        switch ((rotation % 360) + 360) % 360 {
        case 90: return NPoint(1 - p.y, p.x)
        case 180: return NPoint(1 - p.x, 1 - p.y)
        case 270: return NPoint(p.y, 1 - p.x)
        default: return p
        }
    }

    public func displayPoint(view: CGPoint) -> NPoint {
        NPoint((view.x - rect.minX) / max(1, rect.width), (view.y - rect.minY) / max(1, rect.height))
    }

    public func viewPoint(display p: NPoint) -> CGPoint {
        CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
    }

    public func viewPoint(framebuffer p: NPoint) -> CGPoint { viewPoint(display: toDisplay(framebuffer: p)) }

    public func physical(_ display: NPoint) -> NPoint { NPoint(display.x, display.y * displayAspect) }
    public func display(physical p: NPoint) -> NPoint { NPoint(p.x, p.y / displayAspect) }

    public func edge(forFramebuffer p: NPoint) -> ScreenEdge? {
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

public final class ScreenNSView: NSView, NSMenuDelegate {
    private struct ObservedHostSnapshot: Equatable {
        var pins: [NPoint]
        var pointerMode: PointerMode
        var previewFlash: Bool
        var directFingers: Int
        var showTouches: Bool
        var showTrails: Bool
        var showFrame: Bool
        var displayRotation: Int
        var trackpadMode: String
        var isRunning: Bool

        @MainActor
        init(_ host: any SimulatorStageHost) {
            pins = host.pins
            pointerMode = host.pointerMode
            previewFlash = host.previewFlash
            directFingers = host.directFingers
            showTouches = host.showTouches
            showTrails = host.showTrails
            showFrame = host.showFrame
            displayRotation = host.displayRotation
            trackpadMode = host.trackpadModeRawValue
            isRunning = host.isRunning
        }
    }

    public weak var model: (any SimulatorStageHost)? {
        didSet {
            if (model as AnyObject?) !== (oldValue as AnyObject?) {
                observe()
                trackpadInput.bind(to: model)
            }
        }
    }

    private lazy var trackpadInput = StageTrackpadInput(
        view: self,
        targetAt: { [weak self] point in self?.trackpadTarget(at: point) },
        focusPoint: { [weak self] in self?.mapping.viewPoint(display: NPoint(0.5, 0.5)) },
        canInteract: { true },
        prepare: { [weak self] in self?.endSimulatedInputForTrackpad() }
    )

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
    private var lastHostSnapshot: ObservedHostSnapshot?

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
    private var scrollIsTrackpad = false
    private var scrollWatchdog: Timer?
    /// 마우스 휠: 손가락이 따라가야 할 목표 위치와, 목표까지 프레임마다 조금씩 옮기는 타이머.
    private var wheelTarget: NPoint?
    private var wheelTimer: Timer?

    public var mapping = DisplayMapping(rect: .zero, rotation: 0, framebufferAspect: 2.17)

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func becomeFirstResponder() -> Bool {
        model?.screenHasKeyboardFocus = true
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        model?.screenHasKeyboardFocus = false
        model?.releaseForwardedKeys()
        return super.resignFirstResponder()
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.indirect]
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
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelActiveAction()
                self?.model?.releaseForwardedKeys()
            }
        }
    }

    private var flagsMonitor: Any?

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if window !== newWindow {
            trackpadInput.interrupt()
            model?.releaseForwardedKeys()
        }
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
                self.model?.syncForwardedModifiers(event.modifierFlags)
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

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        trackpadInput.update()
    }

    @objc private func windowDidResignKey() {
        trackpadInput.interrupt(releasePendingFocus: true)
        endSimulatedInputForTrackpad()
        model?.releaseForwardedKeys()
    }

    @objc private func windowOcclusionDidChange() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        guard visible != isWindowVisible else { return }
        isWindowVisible = visible
        trackpadInput.update()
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

    public required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        refreshTimer?.invalidate()
        if let screenObserverToken, let session {
            session.removeScreenUpdateObserver(screenObserverToken)
        }
    }

    private func observe() {
        cancellables.removeAll()
        lastHostSnapshot = nil
        guard let model else { return }
        observeHost(model)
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
                if picking { self.cancelActiveAction() }
                self.trackpadInput.update()
                self.window?.invalidateCursorRects(for: self)
                self.updateHint()
                self.overlay.needsDisplay = true
            }
        }.store(in: &cancellables)
    }

    private func observeHost<H: SimulatorStageHost>(_ host: H) {
        lastHostSnapshot = ObservedHostSnapshot(host)
        host.objectWillChange.sink { [weak self, weak host] _ in
            DispatchQueue.main.async {
                guard let self, let host else { return }
                let next = ObservedHostSnapshot(host)
                let prev = self.lastHostSnapshot
                guard next != prev else { return }
                self.lastHostSnapshot = next
                if prev?.showFrame != next.showFrame || prev?.displayRotation != next.displayRotation {
                    self.updateGeometry()
                }
                if prev?.pointerMode != next.pointerMode {
                    self.window?.invalidateCursorRects(for: self)
                }
                if prev?.pins != next.pins || prev?.pointerMode != next.pointerMode || prev?.directFingers != next.directFingers {
                    self.updateHint()
                }
                self.trackpadInput.update()
                self.refreshOverlay()
            }
        }.store(in: &cancellables)
    }

    // MARK: Screen

    public func attach(_ controller: DeviceController?) {
        guard controller?.session !== session else { return }
        trackpadInput.interrupt()
        endSimulatedInputForTrackpad()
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
        if let window, window.firstResponder == nil || window.firstResponder === window {
            window.makeFirstResponder(self)
        }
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

    public override func layout() {
        super.layout()
        updateGeometry()
        trackpadInput.update()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        chromeKey = ""
        updateGeometry()
    }

    public func updateGeometry() {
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

        let chromeID = model.showFrame ? (session?.currentChromeIdentifier() ?? session?.chromeIdentifier) : nil
        if let chromeID, chrome?.identifier != chromeID {
            chrome = DeviceChrome.load(identifier: chromeID)
        }
        let activeChrome = model.showFrame ? chrome : nil
        chromeLayout = ChromeLayout(chrome: activeChrome, screenSize: screenPt)

        let rotation = model.displayRotation
        let canvas = chromeLayout.canvasSize
        let rotatedCanvas = rotation % 180 == 0 ? canvas : CGSize(width: canvas.height, height: canvas.width)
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

    public func refreshOverlay() {
        overlay.mapping = mapping
        overlay.model = model
        overlay.ghosts = currentGhosts()
        overlay.needsDisplay = true
    }

    // MARK: Cursor

    public override func resetCursorRects() {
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
    public static let touchCursor: NSCursor = {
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

    private func hintText(_ model: any SimulatorStageHost) -> String {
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

    public override func flagsChanged(with event: NSEvent) {
        flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        refreshOverlay()
        updateHint()
        if model?.ax.picking != true {
            _ = forwardKey(event)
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

    public override func mouseMoved(with event: NSEvent) {
        trackpadInput.pointerMoved()
        guard let model else { return }
        flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        model.syncForwardedModifiers(event.modifierFlags)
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

    public override func mouseExited(with event: NSEvent) {
        trackpadInput.pointerExited()
        mouseInView = nil
        model?.live.hover = nil
        model?.live.hoverEdge = nil
        refreshOverlay()
    }

    public override func mouseDown(with event: NSEvent) {
        guard !trackpadInput.consumesMouseClick() else { return }
        window?.makeFirstResponder(self)
        guard let model, model.controller != nil, !model.isRunning else { return }
        flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        model.syncForwardedModifiers(event.modifierFlags)
        let view = convert(event.locationInWindow, from: nil)
        mouseInView = view
        dragMoved = false
        downEdge = nil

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
            model.releaseForwardedKeys()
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
            model.releaseForwardedKeys()
            beginPinEdit(at: view, inside: inside)
            return

        case .touch:
            if flags.contains(.shift) && !flags.contains(.option) {
                model.releaseForwardedKeys()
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
            if count == 1 && model.edgeGestures && !flags.contains(.control) {
                downEdge = mapping.edge(forFramebuffer: toFB(inside))
            }
            if downEdge != nil {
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
        action = model.visionPinch(.began, at: toFB(inside), twoHanded: false) ? .visionPinch : .none
    }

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
            dragMoved = true
        } else {
            action = .none
            model.showToast(String(localized: "손가락은 10개까지 놓을 수 있습니다"), error: true)
        }
        refreshOverlay()
    }

    public override func mouseDragged(with event: NSEvent) {
        guard !trackpadInput.consumesMouseClick() else { return }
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
            model.visionPinch(.moved, at: toFB(clamped(display)), twoHanded: false)
        case .visionTwoHand(let anchor):
            let v = visionTwoHandVector(anchor: anchor, cursor: display)
            let scale = max(0.1, hypot(v.dx, v.dy) / Self.visionHandSpan)
            model.visionTwoHand(VisionTwoHandChange(scale: scale, rotation: atan2(v.dy, v.dx) * 180 / .pi))
            model.live.touches = visionTwoHandPoints(anchor: anchor, cursor: display)
        case .visionCamera(let start, let camera, let pan):
            let isFlipped = self.isFlipped
            model.visionCameraDrag(from: camera, dx: view.x - start.x, dy: isFlipped ? view.y - start.y : start.y - view.y, pan: pan)
        }
        model.live.hover = isOnScreen(display) ? mapping.toFramebuffer(display: display) : nil
    }

    public override func mouseUp(with event: NSEvent) {
        guard !trackpadInput.consumesMouseClick() else { return }
        finishAction(at: displayPoint(event))
    }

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
            if !dragMoved, index < model.pins.count { model.pins.remove(at: index) }
        case .row(let count):
            send(.ended, row(around: display, count: count))
        case .centerPinch(let count):
            send(.ended, circle(around: display, count: count))
        case .pinsTranslate, .pinsTransform, .pinsPlusCursor:
            send(.ended, model.live.touches.isEmpty ? model.pins : model.live.touches)
        case .visionPinch, .visionTwoHand:
            model.visionPinch(.ended, at: toFB(clamped(display)), twoHanded: false)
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

    public override func menu(for event: NSEvent) -> NSMenu? {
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
        model?.showToast(String(localized: "좌표를 복사했습니다"), error: false)
    }

    // MARK: Indirect trackpad contacts

    private func trackpadTarget(at point: CGPoint) -> (TrackpadTarget, NPoint)? {
        guard mapping.rect.contains(point) else { return nil }
        return (TrackpadTarget(screenID: session?.currentScreenID(), rotation: mapping.rotation,
                               framebufferAspect: mapping.framebufferAspect), mapping.displayPoint(view: point))
    }

    public override func touchesBegan(with event: NSEvent) {
        if !trackpadInput.touches(event) { super.touchesBegan(with: event) }
    }

    public override func touchesMoved(with event: NSEvent) {
        if !trackpadInput.touches(event) { super.touchesMoved(with: event) }
    }

    public override func touchesEnded(with event: NSEvent) {
        if !trackpadInput.touches(event) { super.touchesEnded(with: event) }
    }

    public override func touchesCancelled(with event: NSEvent) {
        if !trackpadInput.touches(event, cancelled: true) { super.touchesCancelled(with: event) }
    }

    private func endSimulatedInputForTrackpad() {
        cancelActiveAction()
        if trackpadActive {
            _ = model?.submitTrackpadTouch(TouchSample(t: 0, phase: .ended, points: trackpadPoints()))
            trackpadActive = false
            trackpadCenter = nil
        }
        if let scrollPoint { _ = submitScroll(.ended, at: scrollPoint) }
        scrollPoint = nil
        scrollWatchdog?.invalidate()
        scrollWatchdog = nil
        stopWheelFollow()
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
        if model.ax.picking && !trackpadActive { return }
        if phase.contains(.began) && !trackpadActive {
            trackpadActive = true
            trackpadCenter = clamped(location)
            trackpadRadius = 0.08
            trackpadAngle = 0
            trackpadActive = model.submitTrackpadTouch(TouchSample(t: 0, phase: .began, points: trackpadPoints()))
        } else if trackpadActive && (phase.contains(.ended) || phase.contains(.cancelled)) {
            trackpadActive = false
            _ = model.submitTrackpadTouch(TouchSample(t: 0, phase: .ended, points: trackpadPoints()))
            trackpadCenter = nil
        } else if trackpadActive {
            trackpadActive = model.submitTrackpadTouch(TouchSample(t: 0, phase: .moved, points: trackpadPoints()))
        }
    }

    public override func magnify(with event: NSEvent) {
        if trackpadInput.consumesGesture(event) { return }
        if model?.trackpadModeRawValue != "off" && !trackpadActive {
            super.magnify(with: event)
            return
        }
        if trackpadActive {
            trackpadRadius = min(0.7, max(0.02, trackpadRadius * (1 + Double(event.magnification))))
        }
        trackpadUpdate(phase: event.phase, location: displayPoint(event))
    }

    public override func rotate(with event: NSEvent) {
        if trackpadInput.consumesGesture(event) { return }
        if model?.trackpadModeRawValue != "off" && !trackpadActive {
            super.rotate(with: event)
            return
        }
        if trackpadActive {
            trackpadAngle -= Double(event.rotation) * .pi / 180
        }
        trackpadUpdate(phase: event.phase, location: displayPoint(event))
    }

    public override func smartMagnify(with event: NSEvent) {
        if !trackpadInput.consumesGesture(event) { super.smartMagnify(with: event) }
    }

    public override func swipe(with event: NSEvent) {
        if !trackpadInput.consumesGesture(event) { super.swipe(with: event) }
    }

    /// 트랙패드 두 손가락 스크롤·마우스 휠을 한 손가락 드래그로 바꾼다.
    public override func scrollWheel(with event: NSEvent) {
        if trackpadInput.consumesGesture(event) { return }
        if event.hasPreciseScrollingDeltas, model?.trackpadModeRawValue != "off" {
            super.scrollWheel(with: event)
            return
        }
        guard let model, model.controller != nil, model.pointerMode == .touch, !model.isRunning, !model.ax.picking else { return }
        if !event.momentumPhase.isEmpty { return }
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
        if let p = scrollPoint, event.phase.contains(.began) || scrollIsTrackpad != event.hasPreciseScrollingDeltas {
            _ = submitScroll(.ended, at: p)
            scrollPoint = nil
            stopWheelFollow()
        }

        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        let dx = Double(event.scrollingDeltaX) * factor / Double(max(1, mapping.rect.width))
        let dy = Double(event.scrollingDeltaY) * factor / Double(max(1, mapping.rect.height))
        if event.phase.isEmpty {
            if scrollPoint == nil {
                let p = clamped(displayPoint(event))
                scrollPoint = p
                wheelTarget = p
                scrollIsTrackpad = event.hasPreciseScrollingDeltas
                guard submitScroll(.began, at: p) else { scrollPoint = nil; return }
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
            scrollIsTrackpad = event.hasPreciseScrollingDeltas
            guard submitScroll(.began, at: p) else { scrollPoint = nil; return }
            armScrollWatchdog()
        } else if let p = scrollPoint {
            armScrollWatchdog()
            let next = clamped(NPoint(p.x + dx, p.y + dy))
            scrollPoint = next
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                _ = submitScroll(.ended, at: next)
                scrollPoint = nil
            } else {
                if !submitScroll(.moved, at: next) { scrollPoint = nil }
            }
        }
    }

    private func submitScroll(_ phase: TouchPhase, at point: NPoint) -> Bool {
        guard let model else { return false }
        let sample = TouchSample(t: 0, phase: phase, points: [toFB(point)])
        if scrollIsTrackpad { return model.submitTrackpadTouch(sample) }
        model.directTouch(sample)
        return true
    }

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
        guard let p = scrollPoint, let target = wheelTarget else { stopWheelFollow(); return }
        let gap = NPoint(target.x - p.x, target.y - p.y)
        let distance = (gap.x * gap.x + gap.y * gap.y).squareRoot()
        if distance < 0.0005 {
            if wheelIdleSince == nil { wheelIdleSince = Date() }
            if let since = wheelIdleSince, Date().timeIntervalSince(since) >= 0.15 {
                _ = submitScroll(.ended, at: p)
                scrollPoint = nil
                stopWheelFollow()
            }
            return
        }
        wheelIdleSince = nil
        let step = min(distance, max(distance * 0.35, 0.006))
        let next = NPoint(p.x + gap.x / distance * step, p.y + gap.y / distance * step)
        scrollPoint = next
        if !submitScroll(.moved, at: next) {
            scrollPoint = nil
            stopWheelFollow()
        }
    }

    private func stopWheelFollow() {
        wheelTimer?.invalidate()
        wheelTimer = nil
        wheelTarget = nil
        wheelIdleSince = nil
    }

    private func armScrollWatchdog(after interval: TimeInterval = 0.6) {
        scrollWatchdog?.invalidate()
        scrollWatchdog = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.scrollPoint else { return }
                _ = self.submitScroll(.ended, at: p)
                self.scrollPoint = nil
            }
        }
    }

    // MARK: Keyboard

    public override func keyDown(with event: NSEvent) {
        if trackpadInput.handleFocusEscape(event) { return }
        if let model, model.ax.picking {
            if event.keyCode == 53 { model.ax.picking = false } else { super.keyDown(with: event) }
            return
        }
        if event.keyCode == 53, let model, !model.pins.isEmpty {
            model.clearPins()
            return
        }
        if !forwardKey(event) { super.keyDown(with: event) }
    }

    public override func keyUp(with event: NSEvent) {
        if model?.ax.picking == true { super.keyUp(with: event); return }
        if !forwardKey(event) { super.keyUp(with: event) }
    }

    private func forwardKey(_ event: NSEvent) -> Bool {
        model?.forwardMacKey(event) ?? false
    }
}

/// 손가락, 궤적, 고정 손가락, 미리보기, 제스처 경로, 가장자리 힌트를 그리는 오버레이.
public final class OverlayView: NSView {
    public var mapping = DisplayMapping(rect: .zero, rotation: 0, framebufferAspect: 2.17)
    public weak var model: (any SimulatorStageHost)?
    public var ghosts: [NPoint] = []

    private var trails: [[NPoint]] = []
    private var fadeStart: Date?
    private var fadeTimer: Timer?

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public static let palette: [NSColor] = [.systemBlue, .systemPink, .systemGreen, .systemOrange, .systemPurple,
                                             .systemTeal, .systemRed, .systemYellow, .systemIndigo, .systemBrown]

    /// 손가락 위치가 바뀔 때마다 궤적을 쌓고, 모두 떼면 서서히 지운다.
    public func recordTouches(_ points: [NPoint]) {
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

    public override func draw(_ dirtyRect: NSRect) {
        guard let model, model.controller != nil, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let touching = !model.live.touches.isEmpty

        drawAccessibility(ctx, ax: model.ax, hover: model.live.hover)

        if let edge = model.live.hoverEdge, !touching { drawEdgeHint(ctx, edge: edge) }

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

    private var guideCache: (key: String, boxes: [(CGRect, SimulatorAXGuideSwatch)], badges: [(CGRect, Int, SimulatorAXGuideSwatch)])?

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
        ctx.clip(to: mapping.rect)

        if ax.showGrid, ax.gridStep > 0, screen.width > 0, screen.height > 0 {
            let step = max(4, ax.gridStep, Double(max(screen.width, screen.height)) / 200)
            ctx.setLineWidth(1)
            for pass in 0..<2 {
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
                let rects = SimulatorAXGuideRenderer.layoutBadges(anchors: anchors, sizes: sizes, canvas: mapping.rect.size, gap: 1)
                let badges = zip(rects, meta).map { (r, m) in (r.offsetBy(dx: mapping.rect.minX, dy: mapping.rect.minY), m.0, m.1) }
                guideCache = (key, boxes, badges)
            }
            if let cache = guideCache {
                ctx.setLineWidth(1)
                for (r, swatch) in cache.boxes {
                    ctx.setStrokeColor(swatch.fill.stageNSColor.withAlphaComponent(0.9).cgColor)
                    ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
                }
                let font = NSFont.systemFont(ofSize: 10, weight: .bold)
                for (r, index, swatch) in cache.badges {
                    ctx.setFillColor(swatch.fill.stageNSColor.cgColor)
                    ctx.fill(r)
                    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: swatch.label.stageNSColor]
                    let text = "\(index)" as NSString
                    let size = text.size(withAttributes: attrs)
                    text.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
                }
            }
        }

        if ax.picking, let hover, screen.width > 0, screen.height > 0,
           let candidate = inspection.snapshot.hitCandidates(at: CGPoint(x: hover.x * screen.width, y: hover.y * screen.height)).first,
           candidate.index != ax.selectedIndex, let r = viewRect(candidate.frame, screen: screen) {
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.stroke(r.insetBy(dx: 0.75, dy: 0.75))
            ctx.setLineDash(phase: 0, lengths: [])
        }

        if let selected = ax.selected, let r = viewRect(selected.frame, screen: screen) {
            let accent = StageAppearance.current.accentNSColor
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

    private func drawTrails(_ ctx: CGContext) {
        let fade = fadeStart.map { max(0, 1 - Date().timeIntervalSince($0) / 0.35) } ?? 1
        guard fade > 0 else { return }
        let touchColor = StageAppearance.current.touchMarkColor
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for trail in trails where trail.count > 1 {
            let tail = Array(trail.suffix(14)).map { mapping.viewPoint(framebuffer: $0) }
            for i in 1..<tail.count {
                let t = CGFloat(i) / CGFloat(tail.count - 1)
                ctx.setStrokeColor((touchColor ?? .white).withAlphaComponent(0.75 * t * fade).cgColor)
                ctx.setLineWidth(2 + 8 * t)
                ctx.move(to: tail[i - 1])
                ctx.addLine(to: tail[i])
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    private func drawTouch(_ ctx: CGContext, at p: NPoint, index: Int) {
        let v = mapping.viewPoint(framebuffer: p)
        let r: CGFloat = 20
        let rect = CGRect(x: v.x - r, y: v.y - r, width: r * 2, height: r * 2)
        let touchColor = StageAppearance.current.touchMarkColor
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 6, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor((touchColor?.withAlphaComponent(0.4) ?? NSColor.white.withAlphaComponent(0.55)).cgColor)
        ctx.fillEllipse(in: rect)
        ctx.restoreGState()
        ctx.setStrokeColor((touchColor ?? NSColor.black.withAlphaComponent(0.25)).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
        if model?.live.touches.count ?? 0 > 1 {
            drawLabel("\(index + 1)", at: v, color: NSColor.black.withAlphaComponent(0.7), size: 12)
        }
    }

    private func drawPin(_ ctx: CGContext, at p: NPoint, index: Int) {
        let v = mapping.viewPoint(framebuffer: p)
        let accent = StageAppearance.current.accentNSColor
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
        let accent = StageAppearance.current.accentNSColor
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(accent.withAlphaComponent(0.9).cgColor)
        ctx.setShadow(offset: .zero, blur: 12, color: accent.cgColor)
        ctx.setLineWidth(6)
        ctx.move(to: mapping.viewPoint(framebuffer: a))
        ctx.addLine(to: mapping.viewPoint(framebuffer: b))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawPlan(_ ctx: CGContext, model: any SimulatorStageHost) {
        let accent = StageAppearance.current.accentNSColor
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

    private func drawTag(at p: NPoint, text: String, offsetY: CGFloat) {
        let v = mapping.viewPoint(framebuffer: p)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        let rect = CGRect(x: v.x - size.width / 2 - 8, y: v.y + offsetY - size.height / 2 - 3, width: size.width + 16, height: size.height + 6)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        StageAppearance.current.accentNSColor.setFill()
        path.fill()
        (text as NSString).draw(at: CGPoint(x: rect.minX + 8, y: rect.minY + 3), withAttributes: attrs)
    }
}

public struct ScreenView<Host: SimulatorStageHost>: NSViewRepresentable {
    @ObservedObject public var model: Host

    public init(model: Host) {
        self.model = model
    }

    public func makeNSView(context: Context) -> ScreenNSView {
        let view = ScreenNSView(frame: .zero)
        view.model = model
        view.attach(model.controller)
        return view
    }

    public func updateNSView(_ view: ScreenNSView, context: Context) {
        view.model = model
        view.attach(model.controller)
        view.updateGeometry()
    }
}
