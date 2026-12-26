import AppKit
import GestureKit
import GestureStageKit

// 3D 뷰 검사 창 열기·닫기·무효화. 여는 것만 여기서 하고, 캡처·편집·복원은 검사 창의 버튼으로만 시작한다.

extension AppModel {
    /// 3D 뷰 검사를 열 수 있는지. 부팅된 iPhone·iPad 시뮬레이터에 연결돼 있어야 한다.
    package var canOpenViewInspector: Bool {
        guard controller != nil else { return false }
        return family == .phone || family == .pad
    }

    /// 고른 기기의 3D 뷰 검사 창을 연다. 캡처하지 않고, 디버거를 붙이지 않고, 앱을 멈추지 않는다.
    package func openViewInspector() {
        guard canOpenViewInspector, let controller else { return }
        if let open = viewInspector, open.host.udid == controller.udid, open.controller.isOpen {
            open.controller.open()
            return
        }
        closeViewInspector()
        let runtime = (devices.first { $0.udid == controller.udid })?.runtimeIdentifier ?? ""
        let host = SimulatorViewInspectorHost(controller: controller, runtimeIdentifier: runtime,
                                              presentation: deviceOrientation.rawValue)
        let session = ViewCaptureSession(resources: { try ViewInspectorResidentCache.resources() })
        let inspector = ViewInspectorIntegration.controller(host: host, backend: ViewInspectorBackend(session: session))
        host.onClose = { [weak self, weak inspector] in
            guard let self, let current = self.viewInspector, current.controller === inspector else { return }
            self.viewInspector = nil
        }
        host.onReport = { [weak self] message in self?.append(message, error: true) }
        viewInspector = (host, inspector)
        inspector.open()
    }

    /// 열린 검사 창을 닫고 편집 권한을 놓는다.
    func closeViewInspector() {
        guard let open = viewInspector else { return }
        viewInspector = nil
        open.controller.close()
    }

    /// 기기 방향이 바뀌면 검사 범위를 새 방향으로 바꾸고, 보이는 캡처는 읽기 전용으로 둔다.
    func viewInspectorPresentationChanged() {
        guard let open = viewInspector else { return }
        let value = deviceOrientation.rawValue
        guard open.host.presentation != value else { return }
        open.host.presentation = value
        open.controller.invalidate(reason: String(localized: "기기 방향이 바뀌었습니다. 새로 캡처하세요."))
    }
}
