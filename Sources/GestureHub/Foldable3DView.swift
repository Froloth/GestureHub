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

        // 은은한 스튜디오 환경광 반사와 3점 조명(크림 백플레이트 클리핑을 막고 곡면 카메라 섬 음영과 유광 로고를 살린다)
        let envImage = NSImage(size: NSSize(width: 64, height: 32), flipped: false) { rect in
            let gradient = NSGradient(colors: [
                NSColor(calibratedWhite: 0.22, alpha: 1),
                NSColor(calibratedWhite: 0.55, alpha: 1),
                NSColor(calibratedWhite: 0.92, alpha: 1)
            ])
            gradient?.draw(in: rect, angle: 90)
            return true
        }
        rootScene.lightingEnvironment.contents = envImage
        rootScene.lightingEnvironment.intensity = 0.65

        let ambient = SCNNode()
        let ambLight = SCNLight()
        ambLight.type = .ambient
        ambLight.intensity = 260
        ambLight.temperature = 6400
        ambient.light = ambLight
        rootScene.rootNode.addChildNode(ambient)

        let keyLightNode = SCNNode()
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 680
        keyLight.temperature = 6200
        keyLightNode.light = keyLight
        keyLightNode.eulerAngles = SCNVector3(-0.55, 0.45, 0)
        rootScene.rootNode.addChildNode(keyLightNode)

        let rimNode = SCNNode()
        let rim = SCNLight()
        rim.type = .directional
        rim.intensity = 420
        rim.temperature = 7200
        rimNode.light = rim
        rimNode.eulerAngles = SCNVector3(0.4, -2.4, 0)
        rootScene.rootNode.addChildNode(rimNode)

        let cam = SCNCamera()
        cam.fieldOfView = 33
        // 카메라 거리(27~33)에 맞춰 near/far 비율을 좁혀 1e-6 단위의 V68 적층 메시 깊이 정밀도를 극대화한다.
        cam.zNear = 6.0
        cam.zFar = 70.0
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

        // SceneKit의 USDZ 로더는 RealityKit용 NodeGraphNodeAPI UsdPreviewSurface의 opacity(<1)와
        // 그레이스케일(R 채널) 투명도 텍스처를 불투명(transparency=1, writesToDepthBuffer=true)으로 잘못 가져오며,
        // V68의 모든 메시는 SCNSkinner 본 스키닝이 걸려 있어 node.position 오프셋이 무시된다.
        // 원본 USD 스펙의 투명도·클리어코트와 스키닝 이후 법선(.geometry) 미세 오프셋으로 카메라 섬 Z-fighting을 원천 제거한다.
        fixV68USDMaterials(root: container)

        if let innerMesh = container.childNode(withName: innerNodeName, recursively: true),
           let geo = innerMesh.geometry {
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = NSColor(calibratedWhite: 0.04, alpha: 1)
            mat.isDoubleSided = false
            // SCNSkinner 스키닝 이후 법선 방향으로 미세 오프셋해 내부 베젤(qXfwZgSygDFaUxy)과의 깊이 충돌을 막는다.
            mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0012;"]
            geo.materials = [mat]
            innerMesh.renderingOrder = 6
            self.innerMaterial = mat
        }

        if let outerMesh = container.childNode(withName: outerNodeName, recursively: true),
           let geo = outerMesh.geometry {
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = NSColor(calibratedWhite: 0.04, alpha: 1)
            mat.isDoubleSided = false
            // 외부 커버 베젤(rosddDJNfQNzYDB)과의 1.6µm 깊이 충돌을 스키닝 이후 법선 오프셋으로 해소한다.
            mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0008;"]
            geo.materials = [mat]
            outerMesh.renderingOrder = 6
            self.outerMaterial = mat
        }
    }

    private func fixV68USDMaterials(root: SCNNode) {
        root.enumerateChildNodes { node, _ in
            guard let geo = node.geometry else { return }
            let nodeName = node.name ?? ""

            // 동일 바운딩 박스에 겹쳐 있는 마이크 메쉬(LDpxsgpnxhMtwzT / XhnOHUdkrzzqCKv) 깊이 충돌 방지
            if nodeName == "LDpxsgpnxhMtwzT" {
                node.renderingOrder = 8
            }
            // 내부 카메라 마운트 칼라(ziLQEzhdDIefaCH, gwEFDWwUqHQWRTv) 외벽이 곡면 램프 필렛(FUbFMMtPtOsnLeV)과
            // 1e-6 간격으로 교차해 렌즈 아래 수직 체커보드 깨짐을 유발하므로 숨긴다(렌즈 내부는 금속 배럴이 감싼다).
            if nodeName == "ziLQEzhdDIefaCH" || nodeName == "gwEFDWwUqHQWRTv" {
                node.isHidden = true
            }

            for mat in geo.materials {
                let mName = mat.name ?? ""
                switch mName {
                case "BBLNZRRdjKKJgyV":
                    // 외장 매트 프로스티드 백플레이트(FUbFMMtPtOsnLeV): 내부 컬러 백킹(JBNAddbYcmZvwIX / uhTEuvYRMFRyHuJ)과의
                    // 곡면 램프 근접(1e-5) 깊이 충돌을 막기 위해 스키닝 이후 외측 법선으로 미세 분리한다.
                    mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0025;"]
                case "tDyevDmZRbbFVYk":
                    // USD: inputs:opacity = 0, clearcoat = 0.2 (카메라 섬 상단 유광 유리 jxiNarLZyykJtaR & 로고 XOQQgdDLCbpzbhM)
                    mat.lightingModel = .physicallyBased
                    if nodeName == "XOQQgdDLCbpzbhM" {
                        mat.diffuse.contents = NSColor(calibratedRed: 0.88, green: 0.86, blue: 0.82, alpha: 1.0)
                        mat.metalness.contents = 0.55
                        mat.roughness.contents = 0.14
                        mat.transparency = 0.42
                    } else {
                        mat.diffuse.contents = NSColor(calibratedRed: 1.0, green: 0.985, blue: 0.96, alpha: 1.0)
                        mat.metalness.contents = 0.05
                        mat.roughness.contents = 0.04
                        mat.transparency = 0.08
                    }
                    mat.writesToDepthBuffer = false
                    mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.003;"]
                    node.renderingOrder = 9
                case "cbPOUScIEwDvetK":
                    // USD: inputs:opacity = 0.2 + R-channel AO/유리 마스크(BHyNSjYfOEaVoiI 후면 유리 오버레이).
                    // 하부 백플레이트(FUbFMMtPtOsnLeV)와 1.1µm(1.1e-6) 간격이므로 depth write를 끄고 외측으로 미세 분리한다.
                    mat.transparencyMode = .rgbZero
                    mat.transparency = 0.16
                    mat.writesToDepthBuffer = false
                    mat.isDoubleSided = false
                    mat.cullMode = .back
                    mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0035;"]
                    node.renderingOrder = 10
                case "HCGQGgQPyxtjDwz", "cVTxCUWyGoaEFOH":
                    // USD: inputs:opacity = 0.01 (전·후면 사파이어 카메라 렌즈 커버 유리 — 내부 다중 렌즈 광학계가 비쳐 보이도록 복원)
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = NSColor(calibratedWhite: 0.08, alpha: 1)
                    mat.metalness.contents = 0.15
                    mat.roughness.contents = 0.05
                    mat.transparency = 0.12
                    mat.writesToDepthBuffer = false
                    mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0022;"]
                    node.renderingOrder = 22
                case "czSdVuSmHDUPduw":
                    // USD: inputs:opacity = 0.175 (내부 카메라 렌즈 광학 코팅)
                    mat.transparency = 0.24
                    mat.writesToDepthBuffer = false
                    node.renderingOrder = 18
                case "KIZQkZTTouAhXpd":
                    // USD: inputs:opacity = 0.2 + R-channel 디퓨저 텍스처 (True Tone 플래시 유리 커버)
                    mat.transparencyMode = .rgbZero
                    mat.transparency = 0.28
                    mat.writesToDepthBuffer = false
                    node.renderingOrder = 16
                case "UzUzwPKtObjRjQN":
                    // USD: inputs:opacity = 0.4 (측면 버튼 챔퍼 오버레이 — angCfuidNsLdRXd와 동일 평면)
                    mat.transparency = 0.38
                    mat.writesToDepthBuffer = false
                    node.renderingOrder = 14
                default:
                    if nodeName == "LDpxsgpnxhMtwzT" {
                        mat.writesToDepthBuffer = false
                    } else if nodeName == "bmdskBnACQHmBns" {
                        // 외부 커버 화면 우상단 전면 펀치홀 카메라 베젤 링이 커버 화면 위로 또렷이 보이도록 미세 오프셋
                        mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0018;"]
                        node.renderingOrder = 8
                    }
                }
            }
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
