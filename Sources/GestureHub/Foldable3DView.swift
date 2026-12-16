import SwiftUI
import AppKit
import SceneKit
import QuartzCore
import CoreImage
import IOSurface
import simd
import GestureKit
import SimBridge

/// iPhone Duo 3D 힌지 스테이지.
/// 로컬 Xcode에 `V68.usdz`가 있으면 Apple의 31-본 플렉시블 OLED 힌지 애니메이션과 내·외부 화면 메시에
/// 실시간 `IOSurface` 프레임버퍼를 매핑해 렌더링하고, 골격 스키닝 행렬 기반 정밀 3D 레이캐스트로
/// 실제 기기와 동일한 화면 터치·시스템 엣지 스와이프·앱 내 스크롤·3D 물리 측면 버튼·시점 회전·위치 이동을 지원한다.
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
    private enum HardwareButton3D: Equatable {
        case power
        case volumeUp
        case volumeDown
        case cameraControl

        var title: String {
            switch self {
            case .power: return String(localized: "전원(잠금)")
            case .volumeUp: return String(localized: "볼륨 +")
            case .volumeDown: return String(localized: "볼륨 -")
            case .cameraControl: return String(localized: "카메라 제어")
            }
        }

        var usagePage: UInt32 {
            switch self {
            case .power, .volumeUp, .volumeDown: return 12
            case .cameraControl: return 0xFF00
            }
        }

        var usage: UInt32 {
            switch self {
            case .power: return 48
            case .volumeUp: return 233
            case .volumeDown: return 234
            case .cameraControl: return 0x66
            }
        }
    }

    private struct ScreenHit {
        let screenID: UInt32?
        /// 화면에 보이는 세로 기준 정규화 좌표 (0..1, 왼쪽 위 원점).
        let visual: NPoint
        /// 해당 화면의 nativeRotation이 반영된 프레임버퍼 디지타이저 좌표 (0..1).
        let framebuffer: NPoint
        let nativeRotation: Int
    }

    private enum Hit3D {
        case hardwareButton(HardwareButton3D)
        case screen(ScreenHit)
        case chassis
    }

    private enum ActiveDrag {
        case none
        case orbit(last: NSPoint)
        case pan(last: NSPoint)
        case hardwareButton(HardwareButton3D)
        case touch(screenID: UInt32?, nativeRotation: Int, centerPinch: Bool)
    }

    private weak var model: AppModel?
    private weak var attachedSession: GHDeviceSession?
    private var refreshTimer: Timer?
    private var trackingAreaRef: NSTrackingArea?

    private var pitchNode = SCNNode()
    private var rigNode = SCNNode()
    private var cameraNode = SCNNode()
    private var animNode: SCNNode?
    private var innerNode: SCNNode?
    private var outerNode: SCNNode?
    private var powerButtonNode: SCNNode?
    private var volumeUpButtonNode: SCNNode?
    private var volumeDownButtonNode: SCNNode?
    private var cameraControlButtonNode: SCNNode?
    private var innerMaterial: SCNMaterial?
    private var outerMaterial: SCNMaterial?
    private var innerNodeName = "mQHVkATpIwJRVQx"
    private var outerNodeName = "zaWsadDZpWAUDAX"

    // 폴백 프로시저럴 3D 모델용 피벗
    private var fallbackLeftPivot: SCNNode?
    private var fallbackRightPivot: SCNNode?
    private var fallbackInnerLeftNode: SCNNode?
    private var fallbackInnerRightNode: SCNNode?
    private var fallbackOuterNode: SCNNode?
    private var usesV68Model = false

    // 3D 카메라 상태 (즉각 조작 + 정면/기본 복귀 시 부드러운 스프링 보간)
    private var displayedAngle: Double = 180
    private var targetAngle: Double = 180
    private var orbitYaw: CGFloat = 0.0
    private var orbitPitch: CGFloat = 0.0
    private var panX: CGFloat = 0.0
    private var panY: CGFloat = 0.0
    private var cameraZoom: CGFloat = 1.0

    private var targetYaw: CGFloat = 0.0
    private var targetPitch: CGFloat = 0.0
    private var targetPanX: CGFloat = 0.0
    private var targetPanY: CGFloat = 0.0
    private var targetZoom: CGFloat = 1.0
    private var isAnimatingCameraReset = false

    private var landscapeTilt = false
    private var lastResetToken = UUID()
    private var activeDrag: ActiveDrag = .none
    private var rightDragStart: NSPoint?
    private var rightDragLast: NSPoint?
    private var rightDidPan = false
    private var hoveredHit: Hit3D?
    private var flags: NSEvent.ModifierFlags = []

    // 가장자리 시스템 제스처 판별 (탭과 가장자리 스와이프 구분)
    private var downEdge: ScreenEdge?
    private var pendingEdgeStart: (hit: ScreenHit, view: NSPoint, count: Int)?
    private var pendingEdgeTimer: Timer?
    private static let edgeDragThreshold: CGFloat = 6

    // 화면 위 두 손가락 스크롤 → 부드러운 60Hz 터치 스크롤
    private var scrollScreenHit: ScreenHit?
    private var scrollWheelTarget: NPoint?
    private var scrollWheelTimer: Timer?
    private var scrollWatchdog: Timer?
    private var wheelIdleSince: Date?

    // 우클릭 컨텍스트 메뉴용 좌표
    private var contextMenuScreenHit: ScreenHit?

    private var innerScreenID: UInt32?
    private var outerScreenID: UInt32?
    private var innerNativeRotation: Int = 270
    private var outerNativeRotation: Int = 0
    private var appliedInnerUVRotation: Int?
    private var appliedOuterUVRotation: Int?
    private var lastInnerSurfaceID: UInt32 = 0
    private var lastInnerSeed: UInt32 = 0
    private var lastOuterSurfaceID: UInt32 = 0
    private var lastOuterSeed: UInt32 = 0
    private var lastInnerActiveState: Bool?
    private var lastOuterActiveState: Bool?
    private static let fallbackCIContext = CIContext(options: [.cacheIntermediates: false])
    private static let cameraFOVDegrees: CGFloat = 33.0

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        model?.screenHasKeyboardFocus = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        model?.screenHasKeyboardFocus = false
        return super.resignFirstResponder()
    }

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
        pendingEdgeTimer?.invalidate()
        scrollWheelTimer?.invalidate()
        scrollWatchdog?.invalidate()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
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
        cam.fieldOfView = Self.cameraFOVDegrees
        // 줌 인/아웃(0.45x~2.8x) 범위 전체에서 클리핑 없이 1e-6 적층 메시 깊이 정밀도를 확보한다.
        cam.zNear = 3.5
        cam.zFar = 110.0
        cam.wantsHDR = false
        cameraNode.camera = cam
        cameraNode.position = SCNVector3(0, 0, 31)
        rootScene.rootNode.addChildNode(cameraNode)
        self.pointOfView = cameraNode

        pitchNode.addChildNode(rigNode)
        rootScene.rootNode.addChildNode(pitchNode)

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
        // 주의: child.clone()을 쓰면 복제된 메시의 SCNSkinner.bones가 원본 루트의 비활성 본 노드를 가리켜
        // 31-본 힌지 접힘 애니메이션이 작동하지 않는다. 새로 로드한 씬에서 노드를 직접 옮겨 스켈레톤 바인딩을 유지한다.
        for child in loaded.rootNode.childNodes {
            child.removeFromParentNode()
            container.addChildNode(child)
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

        fixV68USDMaterials(root: container)

        // 3D 물리 측면·상단 버튼 노드 캐시 (전원/잠금, 볼륨+, 볼륨-, 카메라 제어)
        self.powerButtonNode = container.childNode(withName: "eMjBYLfkSbgWYfC", recursively: true)
        self.volumeUpButtonNode = container.childNode(withName: "koDLxoGBdfDshrV", recursively: true)
        self.volumeDownButtonNode = container.childNode(withName: "CmYdOlPKmuMDoXR", recursively: true)
        self.cameraControlButtonNode = container.childNode(withName: "OLwRWbIGbztiQrw", recursively: true)

        if let innerMesh = container.childNode(withName: innerNodeName, recursively: true) {
            self.innerNode = innerMesh
            Self.installPlanarScreenUVs(node: innerMesh, isOuterFace: false, nativeRotation: innerNativeRotation)
            appliedInnerUVRotation = innerNativeRotation
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = NSColor(calibratedWhite: 0.035, alpha: 1)
            mat.isDoubleSided = false
            mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0012;"]
            innerMesh.geometry?.materials = [mat]
            innerMesh.skinner?.baseGeometry?.materials = [mat]
            innerMesh.renderingOrder = 6
            self.innerMaterial = mat
        }

        if let outerMesh = container.childNode(withName: outerNodeName, recursively: true) {
            self.outerNode = outerMesh
            Self.installPlanarScreenUVs(node: outerMesh, isOuterFace: true, nativeRotation: outerNativeRotation)
            appliedOuterUVRotation = outerNativeRotation
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = NSColor(calibratedWhite: 0.035, alpha: 1)
            mat.isDoubleSided = false
            mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0008;"]
            outerMesh.geometry?.materials = [mat]
            outerMesh.skinner?.baseGeometry?.materials = [mat]
            outerMesh.renderingOrder = 6
            self.outerMaterial = mat
        }
    }

    private static func mapVisualToFramebuffer(dx: Double, dy: Double, nativeRotation: Int) -> NPoint {
        let normRot = ((nativeRotation % 360) + 360) % 360
        switch normRot {
        case 270: return NPoint(dy, 1.0 - dx).clamped
        case 90: return NPoint(1.0 - dy, dx).clamped
        case 180: return NPoint(1.0 - dx, 1.0 - dy).clamped
        default: return NPoint(dx, dy).clamped
        }
    }

    private static func framebufferEdge(for p: NPoint, aspect: Double = 1.42) -> ScreenEdge? {
        let horizontalMargin = 0.032
        let verticalMargin = horizontalMargin / max(0.5, aspect)
        if p.y >= 1 - verticalMargin { return .bottom }
        if p.y <= verticalMargin { return .top }
        if p.x <= horizontalMargin { return .left }
        if p.x >= 1 - horizontalMargin { return .right }
        return nil
    }

    /// V68.usdz의 화면 메시 기본 texcoord(st)는 방사형 마스크 UV이므로,
    /// 기본 자세(XZ 평면) 정점 좌표로부터 평면 프레임버퍼 UV를 생성해 SCNSkinner와 함께 재결합한다.
    private static func installPlanarScreenUVs(node: SCNNode, isOuterFace: Bool, nativeRotation: Int) {
        let baseGeo = node.skinner?.baseGeometry ?? node.geometry
        guard let baseGeo, let posSrc = baseGeo.sources(for: .vertex).first else { return }

        func readPos(_ i: Int) -> (Float, Float, Float) {
            let ptr = posSrc.data.withUnsafeBytes { $0.baseAddress! + posSrc.dataOffset + i * posSrc.dataStride }
            let f = ptr.assumingMemoryBound(to: Float.self)
            return (f[0], f[1], f[2])
        }

        var minX: Float = .infinity, maxX: Float = -.infinity
        var minZ: Float = .infinity, maxZ: Float = -.infinity
        for i in 0..<posSrc.vectorCount {
            let p = readPos(i)
            minX = min(minX, p.0); maxX = max(maxX, p.0)
            minZ = min(minZ, p.2); maxZ = max(maxZ, p.2)
        }
        let spanX = max(1e-5, maxX - minX)
        let spanZ = max(1e-5, maxZ - minZ)

        var uvArray = [Float](repeating: 0, count: posSrc.vectorCount * 2)
        for i in 0..<posSrc.vectorCount {
            let p = readPos(i)
            let dy = Double((p.2 - minZ) / spanZ)
            let dx = Double(isOuterFace ? ((maxX - p.0) / spanX) : ((p.0 - minX) / spanX))
            let fb = mapVisualToFramebuffer(dx: dx, dy: dy, nativeRotation: nativeRotation)
            uvArray[i * 2] = Float(fb.x)
            uvArray[i * 2 + 1] = Float(fb.y)
        }

        let uvData = uvArray.withUnsafeBufferPointer { Data(buffer: $0) }
        let newUVSrc = SCNGeometrySource(
            data: uvData,
            semantic: .texcoord,
            vectorCount: posSrc.vectorCount,
            usesFloatComponents: true,
            componentsPerVector: 2,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<Float>.size * 2
        )

        var sources = baseGeo.sources.filter { $0.semantic != .texcoord }
        sources.append(newUVSrc)
        let elements = (0..<baseGeo.elementCount).map { baseGeo.element(at: $0) }
        let newGeo = SCNGeometry(sources: sources, elements: elements)
        newGeo.materials = baseGeo.materials

        if let sk = node.skinner {
            let newSkinner = SCNSkinner(
                baseGeometry: newGeo,
                bones: sk.bones,
                boneInverseBindTransforms: sk.boneInverseBindTransforms,
                boneWeights: sk.boneWeights,
                boneIndices: sk.boneIndices
            )
            newSkinner.skeleton = sk.skeleton
            newSkinner.baseGeometryBindTransform = sk.baseGeometryBindTransform
            node.geometry = newGeo
            node.skinner = newSkinner
        } else {
            node.geometry = newGeo
        }
    }

    private static func fastCGImage(from surf: IOSurfaceRef) -> CGImage? {
        let pf = IOSurfaceGetPixelFormat(surf)
        if pf == 0x42475241, IOSurfaceGetPlaneCount(surf) == 0 {
            IOSurfaceLock(surf, .readOnly, nil)
            let base = IOSurfaceGetBaseAddress(surf)
            let w = IOSurfaceGetWidth(surf)
            let h = IOSurfaceGetHeight(surf)
            let bpr = IOSurfaceGetBytesPerRow(surf)
            let retained = Unmanaged.passRetained(surf)
            if let provider = CGDataProvider(
                dataInfo: retained.toOpaque(),
                data: base,
                size: bpr * h,
                releaseData: { info, _, _ in
                    guard let info else { return }
                    let s = Unmanaged<IOSurfaceRef>.fromOpaque(info).takeRetainedValue()
                    IOSurfaceUnlock(s, .readOnly, nil)
                }
            ),
            let cs = CGColorSpace(name: CGColorSpace.sRGB),
            let img = CGImage(
                width: w,
                height: h,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bpr,
                space: cs,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            ) {
                return img
            } else {
                retained.release()
                IOSurfaceUnlock(surf, .readOnly, nil)
            }
        }
        let ci = CIImage(ioSurface: surf)
        return fallbackCIContext.createCGImage(ci, from: ci.extent)
    }

    private func fixV68USDMaterials(root: SCNNode) {
        root.enumerateChildNodes { node, _ in
            guard let geo = node.geometry else { return }
            let nodeName = node.name ?? ""

            if nodeName == "LDpxsgpnxhMtwzT" {
                node.renderingOrder = 8
            }
            if nodeName == "ziLQEzhdDIefaCH" || nodeName == "gwEFDWwUqHQWRTv" {
                node.isHidden = true
            }

            for mat in geo.materials {
                let mName = mat.name ?? ""
                switch mName {
                case "BBLNZRRdjKKJgyV":
                    mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0025;"]
                case "tDyevDmZRbbFVYk":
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
                    mat.transparencyMode = .rgbZero
                    mat.transparency = 0.16
                    mat.writesToDepthBuffer = false
                    mat.isDoubleSided = false
                    mat.cullMode = .back
                    mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0035;"]
                    node.renderingOrder = 10
                case "HCGQGgQPyxtjDwz", "cVTxCUWyGoaEFOH":
                    mat.lightingModel = .physicallyBased
                    mat.diffuse.contents = NSColor(calibratedWhite: 0.08, alpha: 1)
                    mat.metalness.contents = 0.15
                    mat.roughness.contents = 0.05
                    mat.transparency = 0.12
                    mat.writesToDepthBuffer = false
                    mat.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.0022;"]
                    node.renderingOrder = 22
                case "czSdVuSmHDUPduw":
                    mat.transparency = 0.24
                    mat.writesToDepthBuffer = false
                    node.renderingOrder = 18
                case "KIZQkZTTouAhXpd":
                    mat.transparencyMode = .rgbZero
                    mat.transparency = 0.28
                    mat.writesToDepthBuffer = false
                    node.renderingOrder = 16
                case "UzUzwPKtObjRjQN":
                    mat.transparency = 0.38
                    mat.writesToDepthBuffer = false
                    node.renderingOrder = 14
                default:
                    if nodeName == "LDpxsgpnxhMtwzT" {
                        mat.writesToDepthBuffer = false
                    } else if nodeName == "bmdskBnACQHmBns" {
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
        leftBox.materials = [innerMat, bodyMat, outerMat, bodyMat, bodyMat, bodyMat]
        let leftNode = SCNNode(geometry: leftBox)
        leftNode.name = "fallbackLeft"
        leftNode.position = SCNVector3(-panelW / 2 - 0.05, 0, 0)
        leftPivot.addChildNode(leftNode)
        self.fallbackInnerLeftNode = leftNode
        self.fallbackOuterNode = leftNode

        let rightPivot = SCNNode()
        let rightBox = SCNBox(width: panelW, height: panelH, length: panelD, chamferRadius: 0.45)
        rightBox.materials = [innerMat, bodyMat, bodyMat, bodyMat, bodyMat, bodyMat]
        let rightNode = SCNNode(geometry: rightBox)
        rightNode.name = "fallbackRight"
        rightNode.position = SCNVector3(panelW / 2 + 0.05, 0, 0)
        rightPivot.addChildNode(rightNode)
        self.fallbackInnerRightNode = rightNode

        rigNode.addChildNode(leftPivot)
        rigNode.addChildNode(rightPivot)
        self.fallbackLeftPivot = leftPivot
        self.fallbackRightPivot = rightPivot
    }

    private func inferredHingeDegrees(for model: AppModel) -> Double {
        if let pos = model.hingePosition {
            return max(0, min(180, pos * 180.0))
        }
        if let outerID = outerScreenID, attachedSession?.currentScreenID() == outerID {
            return 0.0
        }
        return 180.0
    }

    /// 지금 실제 켜져 있는 디스플레이가 바깥 커버 화면인지 판정한다.
    private var isOuterScreenLit: Bool {
        if let outerID = outerScreenID, let cur = attachedSession?.currentScreenID() {
            if cur == outerID { return true }
            if let innerID = innerScreenID, cur == innerID { return false }
        }
        return displayedAngle < 45.0
    }

    func configure(model: AppModel) {
        self.model = model
        attachedSession = model.controller?.session
        resolveScreenIDs()
        let deg = inferredHingeDegrees(for: model)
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
            lastInnerSurfaceID = 0
            lastInnerSeed = 0
            lastOuterSurfaceID = 0
            lastOuterSeed = 0
            lastInnerActiveState = nil
            lastOuterActiveState = nil
            resolveScreenIDs()
        }
        let deg = inferredHingeDegrees(for: model)
        targetAngle = deg
        if landscapeTilt != model.fold3DLandscapeTilt {
            landscapeTilt = model.fold3DLandscapeTilt
            if landscapeTilt {
                targetYaw = -0.28
                targetPitch = 0.22
                isAnimatingCameraReset = true
            }
        }
        if lastResetToken != model.fold3DResetToken {
            lastResetToken = model.fold3DResetToken
            animateCameraToFront()
        }
        applyCameraAndPose(publishState: false)
        _ = refreshSurfaces(force: true)
        needsDisplay = true
    }

    /// 회전·위치 이동·줌을 부드러운 애니메이션으로 정면 중앙(기본 시점)으로 되돌린다.
    func animateCameraToFront() {
        landscapeTilt = false
        targetYaw = 0.0
        targetPitch = 0.0
        targetPanX = 0.0
        targetPanY = 0.0
        targetZoom = 1.0
        // 여러 바퀴 돌려 둔 경우 가장 가까운 한 바퀴(-π~π) 각도로 정규화해 빙글빙글 되감기지 않고 바로 정면으로 오게 한다.
        let twoPi = CGFloat.pi * 2.0
        orbitYaw = orbitYaw.truncatingRemainder(dividingBy: twoPi)
        if orbitYaw > .pi { orbitYaw -= twoPi }
        if orbitYaw < -.pi { orbitYaw += twoPi }
        isAnimatingCameraReset = true
        needsDisplay = true
    }

    private func syncDisplacedFlag() {
        guard let model else { return }
        let displaced = abs(orbitYaw) > 0.015
            || abs(orbitPitch) > 0.015
            || hypot(panX, panY) > 0.06
            || abs(cameraZoom - 1.0) > 0.02
            || landscapeTilt
        if model.is3DCameraDisplaced != displaced {
            model.is3DCameraDisplaced = displaced
        }
    }

    private func resolveScreenIDs() {
        guard let displays = attachedSession?.integratedDisplays(), displays.count >= 2 else {
            innerScreenID = attachedSession?.currentScreenID()
            outerScreenID = nil
            innerNativeRotation = Int(attachedSession?.currentNativeRotation ?? 0)
            outerNativeRotation = 0
            syncScreenUVRotationsIfNeeded()
            return
        }
        let sorted = displays.sorted { ($0.pixelSize.width * $0.pixelSize.height) < ($1.pixelSize.width * $1.pixelSize.height) }
        outerScreenID = sorted.first?.screenID
        innerScreenID = sorted.last?.screenID
        outerNativeRotation = Int(sorted.first?.nativeRotation ?? 0)
        innerNativeRotation = Int(sorted.last?.nativeRotation ?? 270)
        syncScreenUVRotationsIfNeeded()
    }

    private func syncScreenUVRotationsIfNeeded() {
        guard usesV68Model else { return }
        if let innerNode, appliedInnerUVRotation != innerNativeRotation {
            Self.installPlanarScreenUVs(node: innerNode, isOuterFace: false, nativeRotation: innerNativeRotation)
            if let innerMaterial {
                innerNode.geometry?.materials = [innerMaterial]
                innerNode.skinner?.baseGeometry?.materials = [innerMaterial]
            }
            appliedInnerUVRotation = innerNativeRotation
        }
        if let outerNode, appliedOuterUVRotation != outerNativeRotation {
            Self.installPlanarScreenUVs(node: outerNode, isOuterFace: true, nativeRotation: outerNativeRotation)
            if let outerMaterial {
                outerNode.geometry?.materials = [outerMaterial]
                outerNode.skinner?.baseGeometry?.materials = [outerMaterial]
            }
            appliedOuterUVRotation = outerNativeRotation
        }
    }

    private func startFrameLoop() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func tick() {
        guard window != nil, !isHidden else { return }
        var dirty = false

        let diffAngle = targetAngle - displayedAngle
        if abs(diffAngle) > 0.2 {
            displayedAngle += diffAngle * 0.22
            dirty = true
        } else if abs(diffAngle) > 0.001 {
            displayedAngle = targetAngle
            dirty = true
        }

        if isAnimatingCameraReset {
            let ease: CGFloat = 0.24
            orbitYaw += (targetYaw - orbitYaw) * ease
            orbitPitch += (targetPitch - orbitPitch) * ease
            panX += (targetPanX - panX) * ease
            panY += (targetPanY - panY) * ease
            cameraZoom += (targetZoom - cameraZoom) * ease

            let done = abs(targetYaw - orbitYaw) < 0.0015
                && abs(targetPitch - orbitPitch) < 0.0015
                && hypot(targetPanX - panX, targetPanY - panY) < 0.004
                && abs(targetZoom - cameraZoom) < 0.0015
            if done {
                orbitYaw = targetYaw
                orbitPitch = targetPitch
                panX = targetPanX
                panY = targetPanY
                cameraZoom = targetZoom
                isAnimatingCameraReset = false
            }
            dirty = true
        }

        if dirty {
            applyCameraAndPose()
        }

        if model?.isCurrentDeviceFrozen != true {
            if refreshSurfaces(force: false) {
                dirty = true
            }
        }
        if dirty { needsDisplay = true }
    }

    private func currentCameraDistance() -> CGFloat {
        let clamped = max(0, min(180, displayedAngle))
        let foldRatio = 1.0 - (clamped / 180.0)
        let baseDist: CGFloat = usesV68Model ? CGFloat(32.5 - 5.0 * foldRatio) : 30.0
        return baseDist / max(0.35, cameraZoom)
    }

    /// 화면 뷰의 1pt 이동이 기기 평면(z=0)에서 몇 월드 유닛인지 계산한다(어떤 줌 배율에서도 커서와 1:1 이동).
    private func worldUnitsPerPoint() -> CGFloat {
        let dist = currentCameraDistance()
        let fovRad = Self.cameraFOVDegrees * .pi / 180.0
        let visibleWorldHeight = 2.0 * dist * tan(fovRad * 0.5)
        return visibleWorldHeight / max(120.0, bounds.height)
    }

    private func applyCameraAndPose(publishState: Bool = true) {
        let clamped = max(0, min(180, displayedAngle))
        let landscapeRoll: CGFloat = landscapeTilt ? (.pi / 2.0) : 0
        let dist = currentCameraDistance()
        if usesV68Model {
            // V68 대칭 북 폴드 트랙: t=11.0 (180° 평면) ~ t=16.0 (0° 완전히 접힘)
            let foldRatio = 1.0 - (clamped / 180.0)
            let t = 11.0 + foldRatio * 5.0
            self.sceneTime = t
            // 0°로 접힐수록 바깥 커버 화면(x=0.51..8.25, 중심 +4.38)이 정면 중앙(x=0)에 오도록 -4.38 보정하고,
            // 사용자가 옮긴 위치(panX, panY)를 기기 피벗에 더해 이동한 자리에서도 기기 자체 중심을 축으로 회전하게 한다.
            let coverTurn = foldRatio * (Double.pi / 2.0)
            pitchNode.position = SCNVector3(CGFloat(-4.38 * foldRatio) + panX, panY, 0)
            pitchNode.eulerAngles = SCNVector3(orbitPitch, 0, landscapeRoll)
            rigNode.eulerAngles = SCNVector3(0, orbitYaw + CGFloat(coverTurn), 0)
            cameraNode.position = SCNVector3(0, 0, dist)
        } else {
            let halfFold = CGFloat((180.0 - clamped) * .pi / 360.0)
            fallbackLeftPivot?.eulerAngles = SCNVector3(0, halfFold, 0)
            fallbackRightPivot?.eulerAngles = SCNVector3(0, -halfFold, 0)
            pitchNode.position = SCNVector3(panX, panY, 0)
            pitchNode.eulerAngles = SCNVector3(orbitPitch, 0, landscapeRoll)
            rigNode.eulerAngles = SCNVector3(0, orbitYaw, 0)
            cameraNode.position = SCNVector3(0, 0, dist)
        }
        if publishState {
            syncDisplacedFlag()
        }
    }

    @discardableResult
    private func refreshSurfaces(force: Bool) -> Bool {
        guard let session = attachedSession else { return false }
        var updated = false
        let outerLit = isOuterScreenLit
        let innerLit = !outerLit

        // 실제 접는 기기처럼 현재 꺼져 있는 반대쪽 화면은 매끄러운 검은 OLED 유리로 표시한다.
        if lastInnerActiveState != innerLit {
            lastInnerActiveState = innerLit
            if !innerLit {
                innerMaterial?.diffuse.contents = NSColor(calibratedWhite: 0.035, alpha: 1)
                lastInnerSurfaceID = 0
                lastInnerSeed = 0
                updated = true
            }
        }
        if lastOuterActiveState != outerLit {
            lastOuterActiveState = outerLit
            if !outerLit {
                outerMaterial?.diffuse.contents = NSColor(calibratedWhite: 0.035, alpha: 1)
                lastOuterSurfaceID = 0
                lastOuterSeed = 0
                updated = true
            }
        }

        if innerLit {
            let innerSurf: IOSurfaceRef? = innerScreenID.flatMap { session.copyFramebufferSurface(forScreenID: $0) }
                ?? session.copyFramebufferSurface()
            if let surf = innerSurf {
                let sid = IOSurfaceGetID(surf)
                let seed = IOSurfaceGetSeed(surf)
                if force || sid != lastInnerSurfaceID || seed != lastInnerSeed {
                    if let cg = Self.fastCGImage(from: surf) {
                        innerMaterial?.diffuse.contents = cg
                        lastInnerSurfaceID = sid
                        lastInnerSeed = seed
                        updated = true
                    }
                }
            }
        }

        if outerLit, let outerID = outerScreenID, let surf = session.copyFramebufferSurface(forScreenID: outerID) {
            let sid = IOSurfaceGetID(surf)
            let seed = IOSurfaceGetSeed(surf)
            if force || sid != lastOuterSurfaceID || seed != lastOuterSeed {
                if let cg = Self.fastCGImage(from: surf) {
                    outerMaterial?.diffuse.contents = cg
                    lastOuterSurfaceID = sid
                    lastOuterSeed = seed
                    updated = true
                }
            }
        }
        return updated
    }

    // MARK: - Skinned 3D Analytic Raycaster (Screens, Chassis Occlusion & Physical Side Buttons)

    private static func mulPoint(_ p: SIMD3<Float>, _ m: SCNMatrix4) -> SIMD3<Float> {
        SIMD3<Float>(
            p.x * Float(m.m11) + p.y * Float(m.m21) + p.z * Float(m.m31) + Float(m.m41),
            p.x * Float(m.m12) + p.y * Float(m.m22) + p.z * Float(m.m32) + Float(m.m42),
            p.x * Float(m.m13) + p.y * Float(m.m23) + p.z * Float(m.m33) + Float(m.m43)
        )
    }

    private static func mulDir(_ d: SIMD3<Float>, _ m: SCNMatrix4) -> SIMD3<Float> {
        SIMD3<Float>(
            d.x * Float(m.m11) + d.y * Float(m.m21) + d.z * Float(m.m31),
            d.x * Float(m.m12) + d.y * Float(m.m22) + d.z * Float(m.m32),
            d.x * Float(m.m13) + d.y * Float(m.m23) + d.z * Float(m.m33)
        )
    }

    private static func skinMatrix(for skinner: SCNSkinner, boneIndex: Int) -> SCNMatrix4? {
        guard boneIndex < skinner.bones.count,
              let ibms = skinner.boneInverseBindTransforms,
              boneIndex < ibms.count else { return nil }
        let ibm = ibms[boneIndex].scnMatrix4Value
        let boneWorld = skinner.bones[boneIndex].presentation.worldTransform
        return SCNMatrix4Mult(SCNMatrix4Mult(skinner.baseGeometryBindTransform, ibm), boneWorld)
    }

    private static func intersectRayQuad(
        rayOrigin: SIMD3<Float>,
        rayDir: SIMD3<Float>,
        localOrigin: SIMD3<Float>,
        localU: SIMD3<Float>,
        localV: SIMD3<Float>,
        localNormal: SIMD3<Float>,
        matrix: SCNMatrix4
    ) -> (t: Float, u: Double, v: Double)? {
        let p0 = mulPoint(localOrigin, matrix)
        let uVec = mulDir(localU, matrix)
        let vVec = mulDir(localV, matrix)
        let nRaw = mulDir(localNormal, matrix)
        let nLen = simd_length(nRaw)
        guard nLen > 1e-6 else { return nil }
        let n = nRaw / nLen
        let denom = simd_dot(rayDir, n)
        // 카메라를 마주 보는 앞면만 터치를 허용한다(뒷면에서 투과 터치 원천 차단).
        guard denom < -0.05 else { return nil }
        let t = simd_dot(p0 - rayOrigin, n) / denom
        guard t > 0 else { return nil }
        let hit = rayOrigin + t * rayDir
        let rel = hit - p0
        let uLenSq = simd_length_squared(uVec)
        let vLenSq = simd_length_squared(vVec)
        guard uLenSq > 1e-6, vLenSq > 1e-6 else { return nil }
        let u = simd_dot(rel, uVec) / uLenSq
        let v = simd_dot(rel, vVec) / vLenSq
        guard u >= 0, u <= 1, v >= 0, v <= 1 else { return nil }
        return (t, Double(u), Double(v))
    }

    private static func intersectRayOBB(
        rayOrigin: SIMD3<Float>,
        rayDir: SIMD3<Float>,
        minLocal: SIMD3<Float>,
        maxLocal: SIMD3<Float>,
        matrix: SCNMatrix4
    ) -> Float? {
        let centerLocal = 0.5 * (minLocal + maxLocal)
        let halfLocal = 0.5 * (maxLocal - minLocal)
        let centerWorld = mulPoint(centerLocal, matrix)

        let rawX = mulDir(SIMD3<Float>(1, 0, 0), matrix)
        let rawY = mulDir(SIMD3<Float>(0, 1, 0), matrix)
        let rawZ = mulDir(SIMD3<Float>(0, 0, 1), matrix)
        let sx = simd_length(rawX), sy = simd_length(rawY), sz = simd_length(rawZ)
        guard sx > 1e-6, sy > 1e-6, sz > 1e-6 else { return nil }

        let axes = [rawX / sx, rawY / sy, rawZ / sz]
        let extents = [halfLocal.x * sx, halfLocal.y * sy, halfLocal.z * sz]
        let delta = centerWorld - rayOrigin

        var tMin: Float = 0.0
        var tMax: Float = .greatestFiniteMagnitude

        for i in 0..<3 {
            let e = simd_dot(axes[i], delta)
            let f = simd_dot(axes[i], rayDir)
            if abs(f) > 1e-6 {
                var t1 = (e - extents[i]) / f
                var t2 = (e + extents[i]) / f
                if t1 > t2 { swap(&t1, &t2) }
                tMin = max(tMin, t1)
                tMax = min(tMax, t2)
                if tMin > tMax || tMax < 0 { return nil }
            } else if -e - extents[i] > 0 || -e + extents[i] < 0 {
                return nil
            }
        }
        return tMin > 0 ? tMin : tMax
    }

    private func raycast3DDevice(at point: NSPoint) -> Hit3D? {
        let nearSCN = unprojectPoint(SCNVector3(point.x, point.y, 0.0))
        let farSCN = unprojectPoint(SCNVector3(point.x, point.y, 1.0))
        let rayOrigin = SIMD3<Float>(Float(nearSCN.x), Float(nearSCN.y), Float(nearSCN.z))
        let farVec = SIMD3<Float>(Float(farSCN.x), Float(farSCN.y), Float(farSCN.z)) - rayOrigin
        let rayLen = simd_length(farVec)
        guard rayLen > 1e-6 else { return nil }
        let rayDir = farVec / rayLen

        if usesV68Model, let innerSk = innerNode?.skinner, innerSk.bones.count >= 23 {
            let leftWingMat = Self.skinMatrix(for: innerSk, boneIndex: 21)
            let rightWingMat = Self.skinMatrix(for: innerSk, boneIndex: 22)
            let outerWingMat = outerNode?.skinner.flatMap { Self.skinMatrix(for: $0, boneIndex: 0) } ?? leftWingMat

            // 1) 두 불투명 바디 날개(좌·우 티타늄 프레임 및 백플레이트)와의 차폐 거리 측정
            var nearestChassisT: Float = .greatestFiniteMagnitude
            if let lm = leftWingMat,
               let t = Self.intersectRayOBB(
                   rayOrigin: rayOrigin, rayDir: rayDir,
                   minLocal: SIMD3<Float>(-8.28, -0.274, -5.88),
                   maxLocal: SIMD3<Float>(0.02, 0.248, 5.88),
                   matrix: lm
               ) {
                nearestChassisT = min(nearestChassisT, t)
            }
            if let rm = rightWingMat,
               let t = Self.intersectRayOBB(
                   rayOrigin: rayOrigin, rayDir: rayDir,
                   minLocal: SIMD3<Float>(-0.02, -0.31, -5.88),
                   maxLocal: SIMD3<Float>(8.28, 0.248, 5.88),
                   matrix: rm
               ) {
                nearestChassisT = min(nearestChassisT, t)
            }

            // 2) 3D 물리 측면·상단 하드웨어 버튼 레이캐스트 (마우스로 누르기 편하도록 약간의 히트 여유 부여)
            let buttonSpecs: [(SCNNode?, HardwareButton3D, SIMD3<Float>, SIMD3<Float>)] = [
                (powerButtonNode, .power, SIMD3<Float>(8.02, -0.34, -2.65), SIMD3<Float>(8.52, 0.34, -0.55)),
                (cameraControlButtonNode, .cameraControl, SIMD3<Float>(8.02, -0.34, 1.62), SIMD3<Float>(8.52, 0.34, 3.58)),
                (volumeUpButtonNode, .volumeUp, SIMD3<Float>(4.95, -0.34, -6.16), SIMD3<Float>(6.26, 0.34, -5.70)),
                (volumeDownButtonNode, .volumeDown, SIMD3<Float>(3.62, -0.34, -6.16), SIMD3<Float>(4.92, 0.34, -5.70))
            ]
            var bestButton: (t: Float, btn: HardwareButton3D)?
            for (bNode, btn, bMin, bMax) in buttonSpecs {
                if let sk = bNode?.skinner, let bm = Self.skinMatrix(for: sk, boneIndex: 0),
                   let t = Self.intersectRayOBB(rayOrigin: rayOrigin, rayDir: rayDir, minLocal: bMin, maxLocal: bMax, matrix: bm),
                   t <= nearestChassisT + 0.38 {
                    if bestButton == nil || t < bestButton!.t {
                        bestButton = (t, btn)
                    }
                }
            }
            if let bestButton {
                return .hardwareButton(bestButton.btn)
            }

            // 3) 현재 실제로 켜져 있고 카메라 정면을 향하며 반대쪽 날개에 가려지지 않은 디스플레이만 터치 대상으로 인정
            let outerLit = isOuterScreenLit
            var bestScreen: (t: Float, hit: ScreenHit)?

            if !outerLit {
                if let lm = leftWingMat,
                   let q = Self.intersectRayQuad(
                       rayOrigin: rayOrigin, rayDir: rayDir,
                       localOrigin: SIMD3<Float>(-7.8986, 0.251, -5.5412),
                       localU: SIMD3<Float>(7.8986, 0, 0),
                       localV: SIMD3<Float>(0, 0, 11.0824),
                       localNormal: SIMD3<Float>(0, 1, 0),
                       matrix: lm
                   ),
                   q.t <= nearestChassisT + 0.04 {
                    let dx = q.u * 0.5
                    let dy = q.v
                    let fb = Self.mapVisualToFramebuffer(dx: dx, dy: dy, nativeRotation: innerNativeRotation)
                    bestScreen = (q.t, ScreenHit(screenID: innerScreenID, visual: NPoint(dx, dy).clamped, framebuffer: fb, nativeRotation: innerNativeRotation))
                }
                if let rm = rightWingMat,
                   let q = Self.intersectRayQuad(
                       rayOrigin: rayOrigin, rayDir: rayDir,
                       localOrigin: SIMD3<Float>(0.0, 0.251, -5.5412),
                       localU: SIMD3<Float>(7.8986, 0, 0),
                       localV: SIMD3<Float>(0, 0, 11.0824),
                       localNormal: SIMD3<Float>(0, 1, 0),
                       matrix: rm
                   ),
                   q.t <= nearestChassisT + 0.04 {
                    if bestScreen == nil || q.t < bestScreen!.t {
                        let dx = 0.5 + q.u * 0.5
                        let dy = q.v
                        let fb = Self.mapVisualToFramebuffer(dx: dx, dy: dy, nativeRotation: innerNativeRotation)
                        bestScreen = (q.t, ScreenHit(screenID: innerScreenID, visual: NPoint(dx, dy).clamped, framebuffer: fb, nativeRotation: innerNativeRotation))
                    }
                }
            } else if let om = outerWingMat,
                      let q = Self.intersectRayQuad(
                          rayOrigin: rayOrigin, rayDir: rayDir,
                          localOrigin: SIMD3<Float>(-0.2339, -0.277, -5.6150),
                          localU: SIMD3<Float>(-7.7386, 0, 0),
                          localV: SIMD3<Float>(0, 0, 11.2300),
                          localNormal: SIMD3<Float>(0, -1, 0),
                          matrix: om
                      ),
                      q.t <= nearestChassisT + 0.04 {
                let dx = q.u
                let dy = q.v
                let fb = Self.mapVisualToFramebuffer(dx: dx, dy: dy, nativeRotation: outerNativeRotation)
                bestScreen = (q.t, ScreenHit(screenID: outerScreenID, visual: NPoint(dx, dy).clamped, framebuffer: fb, nativeRotation: outerNativeRotation))
            }

            if let bestScreen {
                return .screen(bestScreen.hit)
            }
            if nearestChassisT < .greatestFiniteMagnitude {
                return .chassis
            }
            return nil
        }

        // 폴백 프로시저럴 3D 모델
        let hits = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
        if let first = hits.first {
            let n = SIMD3<Float>(Float(first.worldNormal.x), Float(first.worldNormal.y), Float(first.worldNormal.z))
            if simd_dot(rayDir, n) < -0.05 {
                let uv = first.textureCoordinates(withMappingChannel: 0)
                let vis = NPoint(Double(uv.x), Double(uv.y)).clamped
                let outerLit = isOuterScreenLit
                let sid = outerLit ? outerScreenID : innerScreenID
                let rot = outerLit ? outerNativeRotation : innerNativeRotation
                let fb = Self.mapVisualToFramebuffer(dx: vis.x, dy: vis.y, nativeRotation: rot)
                return .screen(ScreenHit(screenID: sid, visual: vis, framebuffer: fb, nativeRotation: rot))
            }
            return .chassis
        }
        return nil
    }

    // MARK: - Cursor & Live Hover Feedback

    private func updateHoverAndCursor(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
        flags = modifiers.intersection([.shift, .option, .command, .control])
        let hit = raycast3DDevice(at: point)
        hoveredHit = hit
        guard let model else { return }

        // 드래그 중 커서
        switch activeDrag {
        case .pan, .orbit:
            NSCursor.closedHand.set()
            return
        case .hardwareButton:
            NSCursor.pointingHand.set()
            return
        case .touch:
            ScreenNSView.touchCursor.set()
            return
        case .none:
            break
        }

        switch model.fold3DMode {
        case .pan:
            NSCursor.openHand.set()
            model.live.hover = nil
            model.live.hoverEdge = nil
            model.live.hint = String(localized: "위치 이동 모드 · 드래그·두 손가락 스크롤: 기기 위치 이동 · 빈 곳 더블클릭: 정면 복귀")
            return
        case .orbit:
            NSCursor.openHand.set()
            model.live.hover = nil
            model.live.hoverEdge = nil
            model.live.hint = String(localized: "회전 모드 · 드래그·스크롤: 360° 회전 · ⇧스크롤·우클릭 드래그: 위치 이동 · 빈 곳 더블클릭: 정면 복귀")
            return
        case .touch:
            break
        }

        if flags.contains(.shift) {
            NSCursor.openHand.set()
            model.live.hint = String(localized: "⇧ 드래그·스크롤: 기기 위치 이동")
            return
        }

        switch hit {
        case .hardwareButton(let btn):
            NSCursor.pointingHand.set()
            model.live.hover = nil
            model.live.hoverEdge = nil
            let holdNote = btn == .power ? String(localized: " · 길게 누르기: Siri / 전원 메뉴") : ""
            model.live.hint = String(localized: "클릭: \(btn.title) 버튼\(holdNote)")
        case .screen(let sHit):
            if flags.contains(.command) {
                NSCursor.openHand.set()
                model.live.hint = String(localized: "⌘ 드래그: 시점 회전 · ⌘ 스크롤: 확대·축소")
            } else {
                ScreenNSView.touchCursor.set()
                model.live.hover = sHit.visual
                let aspect = isOuterScreenLit ? 1.45 : 0.71
                let edge = (model.edgeGestures && flags.isDisjoint(with: [.control, .option]) && model.directFingers == 1)
                    ? Self.framebufferEdge(for: sHit.framebuffer, aspect: aspect)
                    : nil
                if model.live.hoverEdge != edge { model.live.hoverEdge = edge }
                if flags.contains(.option) {
                    model.live.hint = String(localized: "⌥ 드래그: 화면 핀치·회전 · ⌥ 스크롤: 힌지 각도 조절")
                } else {
                    model.live.hint = ""
                }
            }
        case .chassis, nil:
            NSCursor.openHand.set()
            if model.live.hover != nil { model.live.hover = nil }
            if model.live.hoverEdge != nil { model.live.hoverEdge = nil }
            model.live.hint = ""
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateHoverAndCursor(at: pt, modifiers: event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        hoveredHit = nil
        model?.live.hover = nil
        model?.live.hoverEdge = nil
        if model?.fold3DMode == .touch {
            model?.live.hint = ""
        }
        NSCursor.arrow.set()
    }

    override func flagsChanged(with event: NSEvent) {
        if let win = window {
            let pt = convert(win.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(pt) {
                updateHoverAndCursor(at: pt, modifiers: event.modifierFlags)
            }
        }
        let isCapsLock = event.keyCode == 57
        if !(isCapsLock && model?.syncInputSource == true), model?.ax.picking != true {
            _ = forwardKey(event)
            if isCapsLock, let udid = model?.controller?.udid { KeyboardStateCache.shared.forget(udid: udid) }
        }
        super.flagsChanged(with: event)
    }

    // MARK: - Multi-Finger & Edge Touch Helpers

    private func touchPoints(for hit: ScreenHit, centerPinch: Bool) -> [NPoint] {
        let count = max(1, model?.directFingers ?? 1)
        if centerPinch {
            let n = max(2, count)
            let cx = 0.5, cy = 0.5
            let dx = hit.visual.x - cx, dy = hit.visual.y - cy
            let radius = max(0.03, hypot(dx, dy))
            let baseAngle = atan2(dy, dx)
            return (0..<n).map { i in
                let theta = baseAngle + Double(i) * 2.0 * .pi / Double(n)
                let vx = min(max(cx + cos(theta) * radius, 0), 1)
                let vy = min(max(cy + sin(theta) * radius, 0), 1)
                return Self.mapVisualToFramebuffer(dx: vx, dy: vy, nativeRotation: hit.nativeRotation)
            }
        }
        guard count > 1 else { return [hit.framebuffer] }
        let spacing = model?.directSpacing ?? 0.10
        return (0..<count).map { i in
            let offset = (Double(i) - Double(count - 1) * 0.5) * spacing
            let vx = min(max(hit.visual.x + offset, 0), 1)
            return Self.mapVisualToFramebuffer(dx: vx, dy: hit.visual.y, nativeRotation: hit.nativeRotation)
        }
    }

    private func selectScreenIfNeeded(_ screenID: UInt32?) {
        if let sid = screenID, let session = attachedSession, session.currentScreenID() != sid {
            session.selectScreenID(sid)
        }
    }

    private func startPendingEdgeTouch(asEdge: Bool) {
        pendingEdgeTimer?.invalidate()
        pendingEdgeTimer = nil
        guard let pending = pendingEdgeStart else { return }
        pendingEdgeStart = nil
        if !asEdge { downEdge = nil }
        selectScreenIfNeeded(pending.hit.screenID)
        let pts = touchPoints(for: pending.hit, centerPinch: false)
        model?.submit3DTouches(phase: .began, points: pts, edge: downEdge)
    }

    // MARK: - Mouse Down / Drag / Up (Touch, 3D Buttons, Pan & Orbit)

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        let mods = event.modifierFlags.intersection([.shift, .option, .command, .control])
        flags = mods
        isAnimatingCameraReset = false
        downEdge = nil
        pendingEdgeTimer?.invalidate()
        pendingEdgeStart = nil

        guard let model else { return }
        let hit = raycast3DDevice(at: pt)

        // 빈 공간(또는 바디) 더블클릭 → 정면 시점으로 부드럽게 복귀 (⌥ 더블클릭은 기본 상태 전체 초기화)
        if event.clickCount == 2 {
            let isScreenTouch = (model.fold3DMode == .touch && !mods.contains(.command) && !mods.contains(.shift))
                && ({ if case .screen = hit { return true } else { return false } }())
                && ({ if case .hardwareButton = hit { return false } else { return true } }())
            if !isScreenTouch {
                if mods.contains(.option) {
                    model.resetDeviceToDefaultState()
                } else {
                    model.reset3DFoldView()
                }
                return
            }
        }

        // 명시적 위치 이동 / 회전 모드
        switch model.fold3DMode {
        case .pan:
            activeDrag = .pan(last: pt)
            NSCursor.closedHand.set()
            return
        case .orbit:
            if mods.contains(.shift) {
                activeDrag = .pan(last: pt)
            } else {
                activeDrag = .orbit(last: pt)
            }
            NSCursor.closedHand.set()
            return
        case .touch:
            break
        }

        // ⇧ 드래그 → 어디서든 즉시 기기 위치 이동 (Pan)
        if mods.contains(.shift) && !mods.contains(.option) {
            activeDrag = .pan(last: pt)
            NSCursor.closedHand.set()
            return
        }

        // ⌘ 드래그 → 시점 회전 (Orbit)
        if mods.contains(.command) {
            activeDrag = .orbit(last: pt)
            NSCursor.closedHand.set()
            return
        }

        switch hit {
        case .hardwareButton(let btn):
            activeDrag = .hardwareButton(btn)
            SimulatorFreezeManager.shared.thawIfNeeded(udid: model.selectedUDID ?? "")
            model.sendHID(page: btn.usagePage, usage: btn.usage, down: true)
            NSCursor.pointingHand.set()

        case .screen(let sHit):
            selectScreenIfNeeded(sHit.screenID)
            let usePinch = mods.contains(.option)
            activeDrag = .touch(screenID: sHit.screenID, nativeRotation: sHit.nativeRotation, centerPinch: usePinch)
            let count = max(1, model.directFingers)
            if !usePinch && count == 1 && model.edgeGestures && !mods.contains(.control) {
                let aspect = isOuterScreenLit ? 1.45 : 0.71
                downEdge = Self.framebufferEdge(for: sHit.framebuffer, aspect: aspect)
            }
            if downEdge != nil {
                pendingEdgeStart = (sHit, pt, count)
                let timer = Timer(timeInterval: 0.28, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.startPendingEdgeTouch(asEdge: false) }
                }
                RunLoop.main.add(timer, forMode: .common)
                pendingEdgeTimer = timer
            } else {
                model.submit3DTouches(phase: .began, points: touchPoints(for: sHit, centerPinch: usePinch), edge: nil)
            }
            ScreenNSView.touchCursor.set()

        case .chassis, nil:
            activeDrag = .orbit(last: pt)
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        switch activeDrag {
        case .none, .hardwareButton:
            return

        case .pan(let prev):
            let scale = worldUnitsPerPoint()
            panX = max(-24.0, min(24.0, panX + (pt.x - prev.x) * scale))
            panY = max(-20.0, min(20.0, panY + (pt.y - prev.y) * scale))
            targetPanX = panX
            targetPanY = panY
            activeDrag = .pan(last: pt)
            applyCameraAndPose()
            needsDisplay = true

        case .orbit(let prev):
            let dx = pt.x - prev.x
            let dy = pt.y - prev.y
            orbitYaw += dx * 0.0085
            orbitPitch = max(-1.42, min(1.42, orbitPitch - dy * 0.0085))
            targetYaw = orbitYaw
            targetPitch = orbitPitch
            activeDrag = .orbit(last: pt)
            applyCameraAndPose()
            needsDisplay = true

        case .touch(let screenID, let nativeRot, let centerPinch):
            if let pending = pendingEdgeStart {
                guard hypot(pt.x - pending.view.x, pt.y - pending.view.y) >= Self.edgeDragThreshold else { return }
                startPendingEdgeTouch(asEdge: true)
            }
            if case .screen(let sHit) = raycast3DDevice(at: pt) {
                model?.live.hover = sHit.visual
                model?.submit3DTouches(phase: .moved, points: touchPoints(for: sHit, centerPinch: centerPinch), edge: downEdge)
            } else if let lastVis = model?.live.hover {
                // 드래그 중 화면 모서리 밖으로 살짝 나가도 가장자리 클램프 좌표로 끊김 없이 이어 준다(홈 바 스와이프 등).
                let clampedHit = ScreenHit(
                    screenID: screenID,
                    visual: lastVis.clamped,
                    framebuffer: Self.mapVisualToFramebuffer(dx: lastVis.x, dy: lastVis.y, nativeRotation: nativeRot),
                    nativeRotation: nativeRot
                )
                model?.submit3DTouches(phase: .moved, points: touchPoints(for: clampedHit, centerPinch: centerPinch), edge: downEdge)
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        switch activeDrag {
        case .none, .pan, .orbit:
            break

        case .hardwareButton(let btn):
            model?.sendHID(page: btn.usagePage, usage: btn.usage, down: false)

        case .touch(_, let nativeRot, let centerPinch):
            if pendingEdgeStart != nil {
                startPendingEdgeTouch(asEdge: false)
            }
            if case .screen(let sHit) = raycast3DDevice(at: pt) {
                model?.submit3DTouches(phase: .ended, points: touchPoints(for: sHit, centerPinch: centerPinch), edge: downEdge)
            } else if let lastTouches = model?.live.touches, !lastTouches.isEmpty {
                model?.submit3DTouches(phase: .ended, points: lastTouches, edge: downEdge)
            } else {
                let mid = Self.mapVisualToFramebuffer(dx: 0.5, dy: 0.5, nativeRotation: nativeRot)
                model?.submit3DTouch(phase: .ended, point: mid, edge: downEdge)
            }
        }
        activeDrag = .none
        downEdge = nil
        updateHoverAndCursor(at: pt, modifiers: event.modifierFlags)
    }

    // 가운데(휠) 버튼 드래그 → 언제나 1:1 기기 위치 이동 (Pan)
    override func otherMouseDown(with event: NSEvent) {
        isAnimatingCameraReset = false
        activeDrag = .pan(last: convert(event.locationInWindow, from: nil))
        NSCursor.closedHand.set()
    }

    override func otherMouseDragged(with event: NSEvent) {
        mouseDragged(with: event)
    }

    override func otherMouseUp(with event: NSEvent) {
        activeDrag = .none
        let pt = convert(event.locationInWindow, from: nil)
        updateHoverAndCursor(at: pt, modifiers: event.modifierFlags)
    }

    // 우클릭: 끌면 1:1 기기 위치 이동 (Pan), 제자리 클릭이면 빠른 조작 메뉴
    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isAnimatingCameraReset = false
        let pt = convert(event.locationInWindow, from: nil)
        rightDragStart = pt
        rightDragLast = pt
        rightDidPan = false
    }

    override func rightMouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let start = rightDragStart, !rightDidPan, hypot(pt.x - start.x, pt.y - start.y) >= 3.5 {
            rightDidPan = true
            NSCursor.closedHand.set()
        }
        if rightDidPan {
            let prev = rightDragLast ?? pt
            let scale = worldUnitsPerPoint()
            panX = max(-24.0, min(24.0, panX + (pt.x - prev.x) * scale))
            panY = max(-20.0, min(20.0, panY + (pt.y - prev.y) * scale))
            targetPanX = panX
            targetPanY = panY
            rightDragLast = pt
            applyCameraAndPose()
            needsDisplay = true
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let wasPan = rightDidPan
        rightDragStart = nil
        rightDragLast = nil
        rightDidPan = false
        updateHoverAndCursor(at: pt, modifiers: event.modifierFlags)
        if !wasPan, let menu = buildContextMenu(at: pt) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    // MARK: - Pinch Zoom & Smart Two-Finger Scroll (In-App Scroll vs Pan vs Orbit vs Hinge)

    override func magnify(with event: NSEvent) {
        isAnimatingCameraReset = false
        cameraZoom = max(0.45, min(2.8, cameraZoom * (1.0 + event.magnification)))
        targetZoom = cameraZoom
        applyCameraAndPose()
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard let model else { return }
        let mods = event.modifierFlags.intersection([.shift, .option, .command, .control])

        // 1) ⌥ 스크롤 → 3D 힌지 각도 (0°~180°) 부드럽게 접고 펼치기
        if mods.contains(.option) {
            if !event.momentumPhase.isEmpty { return }
            let next = max(0, min(180, targetAngle + Double(event.scrollingDeltaY) * 0.6))
            model.setHinge(next / 180.0)
            return
        }

        // 2) ⌘ 스크롤 → 3D 확대·축소 (마우스 휠 사용자도 핀치 없이 줌 가능)
        if mods.contains(.command) {
            isAnimatingCameraReset = false
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 0.004 : 0.035
            cameraZoom = max(0.45, min(2.8, cameraZoom * (1.0 + event.scrollingDeltaY * factor)))
            targetZoom = cameraZoom
            applyCameraAndPose()
            needsDisplay = true
            return
        }

        // 3) ⇧ 스크롤 또는 [위치 이동] 모드 → 3D 기기 위치 이동 (Pan)
        if mods.contains(.shift) || model.fold3DMode == .pan {
            isAnimatingCameraReset = false
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 8.0
            let scale = worldUnitsPerPoint()
            panX = max(-24.0, min(24.0, panX + event.scrollingDeltaX * factor * scale))
            panY = max(-20.0, min(20.0, panY - event.scrollingDeltaY * factor * scale))
            targetPanX = panX
            targetPanY = panY
            applyCameraAndPose()
            needsDisplay = true
            return
        }

        // 4) [터치] 모드에서 커서가 켜진 화면 위에 있으면 실제 기기처럼 iOS 앱 내부 목록·웹을 스크롤한다!
        let pt = convert(event.locationInWindow, from: nil)
        if model.fold3DMode == .touch {
            if scrollScreenHit != nil {
                handleInScreenScroll(event: event, hit: scrollScreenHit!)
                return
            }
            if case .screen(let sHit) = raycast3DDevice(at: pt) {
                handleInScreenScroll(event: event, hit: sHit)
                return
            }
        }

        // 5) 화면 바깥(베젤·뒷면·배경) 또는 [회전] 모드 스크롤 → 3D 시점 회전 (Orbit)
        isAnimatingCameraReset = false
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? 0.006 : 0.035
        orbitYaw += event.scrollingDeltaX * factor
        orbitPitch = max(-1.42, min(1.42, orbitPitch + event.scrollingDeltaY * factor))
        targetYaw = orbitYaw
        targetPitch = orbitPitch
        applyCameraAndPose()
        needsDisplay = true
    }

    private func handleInScreenScroll(event: NSEvent, hit: ScreenHit) {
        guard let model, model.controller != nil, !model.isRunning else { return }
        if !event.momentumPhase.isEmpty { return }
        selectScreenIfNeeded(hit.screenID)

        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        let screenPxHeight = Double(max(240.0, bounds.height * 0.62 * cameraZoom))
        let screenPxWidth = screenPxHeight * (isOuterScreenLit ? 0.69 : 1.41)
        let dx = Double(event.scrollingDeltaX) * factor / screenPxWidth
        let dy = Double(event.scrollingDeltaY) * factor / screenPxHeight

        if event.phase.isEmpty {
            // 일반 마우스 휠: 60Hz 보간으로 부드럽게 손가락 이동
            if scrollScreenHit == nil {
                scrollScreenHit = hit
                scrollWheelTarget = hit.visual
                model.submit3DTouch(phase: .began, point: hit.framebuffer)
            }
            if let target = scrollWheelTarget {
                scrollWheelTarget = NPoint(target.x + dx, target.y + dy).clamped
            }
            startWheelFollow()
            return
        }

        stopWheelFollow()
        if event.phase.contains(.began) {
            scrollScreenHit = hit
            model.submit3DTouch(phase: .began, point: hit.framebuffer)
            armScrollWatchdog()
        } else if let cur = scrollScreenHit {
            armScrollWatchdog()
            let nextVis = NPoint(cur.visual.x + dx, cur.visual.y + dy).clamped
            let nextFB = Self.mapVisualToFramebuffer(dx: nextVis.x, dy: nextVis.y, nativeRotation: cur.nativeRotation)
            let updated = ScreenHit(screenID: cur.screenID, visual: nextVis, framebuffer: nextFB, nativeRotation: cur.nativeRotation)
            scrollScreenHit = updated
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                model.submit3DTouch(phase: .ended, point: nextFB)
                scrollScreenHit = nil
            } else {
                model.submit3DTouch(phase: .moved, point: nextFB)
            }
        }
    }

    private func startWheelFollow() {
        scrollWatchdog?.invalidate()
        scrollWatchdog = nil
        wheelIdleSince = nil
        guard scrollWheelTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.wheelStep() }
        }
        RunLoop.main.add(timer, forMode: .common)
        scrollWheelTimer = timer
    }

    private func wheelStep() {
        guard let model, let cur = scrollScreenHit, let target = scrollWheelTarget else {
            stopWheelFollow()
            return
        }
        let gapX = target.x - cur.visual.x
        let gapY = target.y - cur.visual.y
        let dist = hypot(gapX, gapY)
        if dist < 0.0005 {
            if wheelIdleSince == nil { wheelIdleSince = Date() }
            if let since = wheelIdleSince, Date().timeIntervalSince(since) >= 0.15 {
                model.submit3DTouch(phase: .ended, point: cur.framebuffer)
                scrollScreenHit = nil
                stopWheelFollow()
            }
            return
        }
        wheelIdleSince = nil
        let step = min(dist, max(dist * 0.35, 0.006))
        let nextVis = NPoint(cur.visual.x + gapX / dist * step, cur.visual.y + gapY / dist * step).clamped
        let nextFB = Self.mapVisualToFramebuffer(dx: nextVis.x, dy: nextVis.y, nativeRotation: cur.nativeRotation)
        scrollScreenHit = ScreenHit(screenID: cur.screenID, visual: nextVis, framebuffer: nextFB, nativeRotation: cur.nativeRotation)
        model.submit3DTouch(phase: .moved, point: nextFB)
    }

    private func stopWheelFollow() {
        scrollWheelTimer?.invalidate()
        scrollWheelTimer = nil
        scrollWheelTarget = nil
        wheelIdleSince = nil
    }

    private func armScrollWatchdog(after interval: TimeInterval = 0.6) {
        scrollWatchdog?.invalidate()
        scrollWatchdog = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let cur = self.scrollScreenHit else { return }
                self.model?.submit3DTouch(phase: .ended, point: cur.framebuffer)
                self.scrollScreenHit = nil
            }
        }
    }

    // MARK: - Hardware Keyboard Forwarding (Mac 키보드 → 3D 시뮬레이터 한글/영문 즉시 입력)

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let model, !model.pins.isEmpty {
            model.clearPins()
            return
        }
        if !forwardKey(event) {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if !forwardKey(event) {
            super.keyUp(with: event)
        }
    }

    private func forwardKey(_ event: NSEvent) -> Bool {
        guard let model, let controller = model.controller, model.forwardKeyboard else { return false }
        if event.modifierFlags.contains(.command) { return false }
        if event.type == .keyDown, !model.claimInput() { return true }
        if controller.keyboardNeedsHelperNow, let usage = Keyboard.hidUsage(macKeyCode: event.keyCode) {
            switch event.type {
            case .keyDown: return (try? controller.key(usage, down: true)) != nil
            case .keyUp: return (try? controller.key(usage, down: false)) != nil
            case .flagsChanged:
                if event.keyCode == 57 {
                    try? controller.key(usage, down: true)
                    return (try? controller.key(usage, down: false)) != nil
                }
                return (try? controller.key(usage, down: Self.modifierIsDown(event))) != nil
            default: return false
            }
        }
        return (try? controller.session.sendKeyboardEvent(event)) != nil
    }

    private static func modifierIsDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 0x38, 0x3C: return event.modifierFlags.contains(.shift)
        case 0x3B, 0x3E: return event.modifierFlags.contains(.control)
        case 0x3A, 0x3D: return event.modifierFlags.contains(.option)
        case 0x37, 0x36: return event.modifierFlags.contains(.command)
        default: return false
        }
    }

    // MARK: - 3D Context Menu (제자리 우클릭)

    private func buildContextMenu(at point: NSPoint) -> NSMenu? {
        guard let model, model.controller != nil else { return nil }
        let menu = NSMenu()
        func addItem(_ title: String, _ symbol: String, _ action: Selector, enabled: Bool = true) {
            let mi = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            mi.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            mi.target = self
            menu.addItem(mi)
        }

        if case .screen(let sHit) = raycast3DDevice(at: point) {
            contextMenuScreenHit = sHit
            addItem(String(localized: "여기를 탭"), "hand.tap", #selector(ctxTapHere))
            addItem(String(localized: "여기를 두 번 탭"), "hand.tap.fill", #selector(ctxDoubleTapHere))
            addItem(String(localized: "여기를 길게 누르기"), "hand.point.up.braille", #selector(ctxLongPressHere))
            addItem(String(localized: "좌표 복사"), "doc.on.doc", #selector(ctxCopyCoord))
            menu.addItem(.separator())
        } else {
            contextMenuScreenHit = nil
        }

        addItem(String(localized: "정면 시점으로 복귀"), "viewfinder", #selector(ctxResetCamera))
        addItem(String(localized: "기본 상태로 되돌리기 (⌘0)"), "arrow.counterclockwise", #selector(ctxResetAllDefault))
        menu.addItem(.separator())
        addItem(String(localized: "펼침 (180°)"), "book", #selector(ctxHingeOpen))
        addItem(String(localized: "반쯤 펼침 (100°)"), "book.closed", #selector(ctxHingeBook))
        addItem(String(localized: "닫힘 · 커버 화면 (0°)"), "iphone", #selector(ctxHingeClosed))
        return menu
    }

    private func runContextGesture(_ kind: GestureKind, taps: Int = 1) {
        guard let model, let hit = contextMenuScreenHit else { return }
        selectScreenIfNeeded(hit.screenID)
        var spec = GestureSpec(kind: kind)
        spec.center = hit.framebuffer
        spec.taps = taps
        spec.fingers = max(1, model.directFingers)
        model.runGesture(spec)
    }

    @objc private func ctxTapHere() { runContextGesture(.tap) }
    @objc private func ctxDoubleTapHere() { runContextGesture(.tap, taps: 2) }
    @objc private func ctxLongPressHere() { runContextGesture(.longPress) }
    @objc private func ctxCopyCoord() {
        guard let hit = contextMenuScreenHit else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(format: "%.3f %.3f", hit.visual.x, hit.visual.y), forType: .string)
        model?.showToast(String(localized: "좌표를 복사했습니다"))
    }
    @objc private func ctxResetCamera() { model?.reset3DFoldView() }
    @objc private func ctxResetAllDefault() { model?.resetDeviceToDefaultState() }
    @objc private func ctxHingeOpen() { model?.setHinge(1.0) }
    @objc private func ctxHingeBook() { model?.setHinge(100.0 / 180.0) }
    @objc private func ctxHingeClosed() { model?.setHinge(0.0) }
}
