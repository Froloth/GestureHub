import SwiftUI
import AppKit
import SceneKit
import QuartzCore
import IOSurface
import GestureKit
import SimBridge

/// iPhone Duo 3D 힌지 스테이지.
/// 로컬 Xcode에 `V68.usdz`가 있으면 Apple의 31-본 플렉시블 OLED 힌지 애니메이션과 내·외부 화면 메시에
/// 실시간 `IOSurface` 프레임버퍼를 매핑해 렌더링하고, 없으면 자체 티타늄 듀얼 패널 3D 모델로 폴백한다.
struct Foldable3DStageView: NSViewRepresentable {
    @ObservedObject var model: AppModel

    func makeNSView(context: Context) -> Foldable3DSceneView {
        let view = Foldable3DSceneView()
        view.configure(model: model)
        return view
    }

    func updateNSView(_ nsView: Foldable3DSceneView, context: Context) {
        nsView.sync(model: model)
    }
}

@MainActor
final class Foldable3DSceneView: SCNView {
    private weak var model: AppModel?
    private weak var attachedSession: GHDeviceSession?
    private var refreshTimer: Timer?

    private var rigNode = SCNNode()
    private var cameraNode = SCNNode()
    private var animNode: SCNNode?
    private var innerMaterial: SCNMaterial?
    private var outerMaterial: SCNMaterial?
    private var innerNodeName = "mQHVkATpIwJRVQx"
    private var outerNodeName = "zaWsadDZpWAUDAX"

    // 폴백 프로시저럴 3D 모델용 피벗
    private var fallbackLeftPivot: SCNNode?
    private var fallbackRightPivot: SCNNode?
    private var usesV68Model = false

    private var displayedAngle: Double = 180
    private var targetAngle: Double = 180
    private var orbitYaw: CGFloat = -0.26
    private var orbitPitch: CGFloat = 0.14
    private var landscapeTilt = false
    private var lastResetToken = UUID()
    private var lastDragPoint: NSPoint?
    private var isOrbitDragging = false
    private var isTouchDragging = false

    private var innerScreenID: UInt32?
    private var outerScreenID: UInt32?

    override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        setupScene()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect, options: nil)
        setupScene()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        refreshTimer?.invalidate()
    }

    private static func locateV68USDZ() -> URL? {
        let fm = FileManager.default
        var candidates: [String] = [
            "/Applications/Xcode.app/Contents/SharedFrameworks/DeviceKit.framework/Versions/A/PlugIns/CoreDevicePopDeviceKitExtension.devicekitplugin/Contents/Resources/V68.usdz",
            "/Applications/Xcode.app/Contents/SharedFrameworks/DeviceKit.framework/Versions/A/Resources/V68.usdz",
            "/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Library/Developer/CoreSimulator/Profiles/DeviceTypes/iPhone 18 Duo.simdevicetype/Contents/Resources/V68.usdz"
        ]
        let devDir = WorkspaceCoordinator.shared.developerDir
        if devDir != "-" {
            let xapp = URL(fileURLWithPath: devDir).deletingLastPathComponent().deletingLastPathComponent().path
            candidates.insert("\(xapp)/Contents/SharedFrameworks/DeviceKit.framework/Versions/A/PlugIns/CoreDevicePopDeviceKitExtension.devicekitplugin/Contents/Resources/V68.usdz", at: 0)
        }
        return candidates.first { fm.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    private func setupScene() {
        wantsLayer = true
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        allowsCameraControl = false
        autoenablesDefaultLighting = false
        rendersContinuously = false

        let rootScene = SCNScene()
        self.scene = rootScene

        // 스튜디오 3점 조명
        let ambient = SCNNode()
        let ambLight = SCNLight()
        ambLight.type = .ambient
        ambLight.intensity = 420
        ambLight.temperature = 6400
        ambient.light = ambLight
        rootScene.rootNode.addChildNode(ambient)

        let keyLightNode = SCNNode()
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 900
        keyLight.temperature = 6200
        keyLightNode.light = keyLight
        keyLightNode.eulerAngles = SCNVector3(-0.55, 0.45, 0)
        rootScene.rootNode.addChildNode(keyLightNode)

        let rimNode = SCNNode()
        let rim = SCNLight()
        rim.type = .directional
        rim.intensity = 520
        rim.temperature = 7200
        rimNode.light = rim
        rimNode.eulerAngles = SCNVector3(0.4, -2.4, 0)
        rootScene.rootNode.addChildNode(rimNode)

        let cam = SCNCamera()
        cam.fieldOfView = 33
        cam.zNear = 0.5
        cam.zFar = 200
        cam.wantsHDR = false
        cameraNode.camera = cam
        cameraNode.position = SCNVector3(0, 0, 31)
        rootScene.rootNode.addChildNode(cameraNode)
        self.pointOfView = cameraNode

        rootScene.rootNode.addChildNode(rigNode)

        if let url = Self.locateV68USDZ(), let v68 = try? SCNScene(url: url, options: nil) {
            installV68(v68)
        } else {
            installProceduralFallback()
        }
        applyCameraAndPose()
    }

    private func installV68(_ loaded: SCNScene) {
        usesV68Model = true
        let container = SCNNode()
        for child in loaded.rootNode.childNodes {
            container.addChildNode(child.clone())
        }
        // V68 기본 자세는 XZ 평면에 누워 있으므로(+Y가 안쪽 화면 법선, -Z가 화면 위쪽) 카메라(+Z) 쪽으로 세운다.
        container.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        rigNode.addChildNode(container)

        if let animTarget = container.childNode(withName: "lycFlYvVKoCNYIe", recursively: true),
           let firstKey = animTarget.animationKeys.first,
           let player = animTarget.animationPlayer(forKey: firstKey),
           let copied = player.animation.copy() as? SCNAnimation {
            animTarget.removeAllAnimations()
            copied.usesSceneTimeBase = true
            copied.isRemovedOnCompletion = false
            animTarget.addAnimation(copied, forKey: "hinge")
            self.animNode = animTarget
        }

        if let innerMesh = container.childNode(withName: innerNodeName, recursively: true),
           let geo = innerMesh.geometry {
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = NSColor.black
            mat.isDoubleSided = false
            // V68 내부 화면 UV 정합
            geo.materials = [mat]
            self.innerMaterial = mat
        }

        if let outerMesh = container.childNode(withName: outerNodeName, recursively: true),
           let geo = outerMesh.geometry {
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = NSColor.black
            mat.isDoubleSided = false
            geo.materials = [mat]
            self.outerMaterial = mat
        }
    }

    private func installProceduralFallback() {
        usesV68Model = false
        let bodyMat = SCNMaterial()
        bodyMat.lightingModel = .physicallyBased
        bodyMat.diffuse.contents = NSColor(calibratedWhite: 0.16, alpha: 1)
        bodyMat.metalness.contents = 0.85
        bodyMat.roughness.contents = 0.24

        let innerMat = SCNMaterial()
        innerMat.lightingModel = .constant
        innerMat.diffuse.contents = NSColor.black
        self.innerMaterial = innerMat

        let outerMat = SCNMaterial()
        outerMat.lightingModel = .constant
        outerMat.diffuse.contents = NSColor.black
        self.outerMaterial = outerMat

        let panelW: CGFloat = 7.9, panelH: CGFloat = 11.4, panelD: CGFloat = 0.36
        let leftPivot = SCNNode()
        let leftBox = SCNBox(width: panelW, height: panelH, length: panelD, chamferRadius: 0.45)
        leftBox.materials = [innerMat, bodyMat, bodyMat, bodyMat, bodyMat, bodyMat]
        let leftNode = SCNNode(geometry: leftBox)
        leftNode.position = SCNVector3(-panelW / 2 - 0.05, 0, 0)
        leftPivot.addChildNode(leftNode)

        let rightPivot = SCNNode()
        let rightBox = SCNBox(width: panelW, height: panelH, length: panelD, chamferRadius: 0.45)
        rightBox.materials = [innerMat, bodyMat, outerMat, bodyMat, bodyMat, bodyMat]
        let rightNode = SCNNode(geometry: rightBox)
        rightNode.position = SCNVector3(panelW / 2 + 0.05, 0, 0)
        rightPivot.addChildNode(rightNode)

        rigNode.addChildNode(leftPivot)
        rigNode.addChildNode(rightPivot)
        self.fallbackLeftPivot = leftPivot
        self.fallbackRightPivot = rightPivot
    }

    func configure(model: AppModel) {
        self.model = model
        let deg = (model.hingePosition ?? 1.0) * 180.0
        displayedAngle = deg
        targetAngle = deg
        lastResetToken = model.fold3DResetToken
        startFrameLoop()
        sync(model: model)
    }

    func sync(model: AppModel) {
        self.model = model
        if model.controller?.session !== attachedSession {
            attachedSession = model.controller?.session
            resolveScreenIDs()
        }
        let deg = max(0, min(180, (model.hingePosition ?? 1.0) * 180.0))
        targetAngle = deg
        if landscapeTilt != model.fold3DLandscapeTilt {
            landscapeTilt = model.fold3DLandscapeTilt
            if landscapeTilt {
                orbitYaw = -0.32
                orbitPitch = 0.28
            }
        }
        if lastResetToken != model.fold3DResetToken {
            lastResetToken = model.fold3DResetToken
            orbitYaw = deg < 25 ? 0.0 : -0.24
            orbitPitch = deg < 25 ? 0.0 : 0.12
            landscapeTilt = false
        }
        applyCameraAndPose()
        refreshSurfaces()
    }

    private func resolveScreenIDs() {
        guard let displays = attachedSession?.integratedDisplays(), displays.count >= 2 else {
            innerScreenID = attachedSession?.currentScreenID()
            outerScreenID = nil
            return
        }
        let sorted = displays.sorted { ($0.pixelSize.width * $0.pixelSize.height) < ($1.pixelSize.width * $1.pixelSize.height) }
        outerScreenID = sorted.first?.screenID
        innerScreenID = sorted.last?.screenID
    }

    private func startFrameLoop() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func tick() {
        guard window != nil, !isHidden else { return }
        var dirty = false
        let diff = targetAngle - displayedAngle
        if abs(diff) > 0.25 {
            displayedAngle += diff * 0.26
            applyCameraAndPose()
            dirty = true
        } else if abs(diff) > 0.001 {
            displayedAngle = targetAngle
            applyCameraAndPose()
            dirty = true
        }
        if model?.isCurrentDeviceFrozen != true {
            refreshSurfaces()
            dirty = true
        }
        if dirty { needsDisplay = true }
    }

    private func applyCameraAndPose() {
        let clamped = max(0, min(180, displayedAngle))
        if usesV68Model {
            // V68 대칭 북 폴드 트랙: t=11.4167 (180° 평면) ~ t=16.4167 (0° 완전히 접힘)
            let t = 16.4167 - (clamped / 180.0) * 5.0
            self.sceneTime = t
            // 0°에 가까워질수록 바깥(커버) 화면이 정면(+Z)을 향하도록 자연스럽게 회전 보정
            let coverTurn = (1.0 - clamped / 180.0) * (Double.pi / 2.0)
            let landscapeRoll: CGFloat = landscapeTilt ? (.pi / 2.0) : 0
            rigNode.eulerAngles = SCNVector3(orbitPitch, orbitYaw - CGFloat(coverTurn), landscapeRoll)
            let dist: CGFloat = clamped < 50 ? 27.5 : 32.5
            cameraNode.position = SCNVector3(0, 0, dist)
        } else {
            let halfFold = CGFloat((180.0 - clamped) * .pi / 360.0)
            fallbackLeftPivot?.eulerAngles = SCNVector3(0, halfFold, 0)
            fallbackRightPivot?.eulerAngles = SCNVector3(0, -halfFold, 0)
            let landscapeRoll: CGFloat = landscapeTilt ? (.pi / 2.0) : 0
            rigNode.eulerAngles = SCNVector3(orbitPitch, orbitYaw, landscapeRoll)
            cameraNode.position = SCNVector3(0, 0, 30)
        }
    }

    private func refreshSurfaces() {
        guard let session = attachedSession else { return }
        if let innerID = innerScreenID, let surf = session.copyFramebufferSurface(forScreenID: innerID) {
            innerMaterial?.diffuse.contents = surf
            // 안쪽 화면은 가로 장착(nativeRotation 270)인 경우가 많으므로 UV 회전 정합
            if usesV68Model {
                innerMaterial?.diffuse.contentsTransform = SCNMatrix4MakeScale(1, 1, 1)
            }
        } else if let surf = session.copyFramebufferSurface() {
            innerMaterial?.diffuse.contents = surf
        }
        if let outerID = outerScreenID, let surf = session.copyFramebufferSurface(forScreenID: outerID) {
            outerMaterial?.diffuse.contents = surf
        }
    }

    // MARK: - 3D Orbit & Direct Screen Raycast Touch

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        lastDragPoint = pt
        let wantsOrbit = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
        if !wantsOrbit, let hit = raycastScreen(at: pt) {
            isTouchDragging = true
            isOrbitDragging = false
            sendTouch(.began, hit: hit)
        } else {
            isOrbitDragging = true
            isTouchDragging = false
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if isOrbitDragging, let prev = lastDragPoint {
            let dx = pt.x - prev.x
            let dy = pt.y - prev.y
            orbitYaw += dx * 0.008
            orbitPitch = max(-1.2, min(1.2, orbitPitch - dy * 0.008))
            lastDragPoint = pt
            applyCameraAndPose()
            needsDisplay = true
        } else if isTouchDragging, let hit = raycastScreen(at: pt) {
            sendTouch(.moved, hit: hit)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if isTouchDragging {
            if let hit = raycastScreen(at: pt) {
                sendTouch(.ended, hit: hit)
            } else {
                model?.submit3DTouch(phase: .ended, point: NPoint(0.5, 0.5))
            }
        }
        isOrbitDragging = false
        isTouchDragging = false
        lastDragPoint = nil
    }

    override func rightMouseDragged(with event: NSEvent) {
        orbitYaw += event.deltaX * 0.01
        orbitPitch = max(-1.2, min(1.2, orbitPitch + event.deltaY * 0.01))
        applyCameraAndPose()
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            // ⌥ 스크롤로 3D 힌지 각도 미세 조절
            let next = max(0, min(180, targetAngle + Double(event.scrollingDeltaY) * 0.6))
            model?.setHinge(next / 180.0)
        } else {
            orbitYaw += event.scrollingDeltaX * 0.006
            orbitPitch = max(-1.2, min(1.2, orbitPitch + event.scrollingDeltaY * 0.006))
            applyCameraAndPose()
            needsDisplay = true
        }
    }

    private func raycastScreen(at point: NSPoint) -> (screenID: UInt32?, uv: NPoint)? {
        let hits = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
        for h in hits {
            let name = h.node.name ?? ""
            if name == innerNodeName {
                let uv = h.textureCoordinates(withMappingChannel: 0)
                return (innerScreenID, NPoint(Double(uv.x), Double(1.0 - uv.y)).clamped)
            }
            if name == outerNodeName {
                let uv = h.textureCoordinates(withMappingChannel: 0)
                return (outerScreenID, NPoint(Double(uv.x), Double(1.0 - uv.y)).clamped)
            }
        }
        return nil
    }

    private func sendTouch(_ phase: TouchPhase, hit: (screenID: UInt32?, uv: NPoint)) {
        guard let model else { return }
        if let sid = hit.screenID, let session = attachedSession, session.currentScreenID() != sid {
            session.selectScreenID(sid)
        }
        model.submit3DTouch(phase: phase, point: hit.uv)
    }
}
