import AppKit
import CryptoKit
import GestureKit
import ViewInspector

// MARK: - 3D 뷰 검사 (ViewInspector) 호스트
//
// 고른 부팅 기기 하나에 대해 검사 창만 연다. 창을 여는 것은 캡처하지 않고,
// LLDB를 붙이지 않고, 앱을 멈추지 않는다. 캡처·편집·복원은 검사 창의 버튼으로만 시작한다.
// 앞 앱 PID는 시뮬레이터 안 AX 번역(GestureKit axInspect)으로 읽는다. macOS 손쉬운 사용(TCC)이나
// 화면 기록 권한은 쓰지 않는다.

/// One booted Simulator device as the inspector's host. `inspectorScope()` and `inspectorFrontProcess()`
/// run on the inspector's background queues; the mutable state they read is behind `lock`.
public final class SimulatorViewInspectorHost: ViewInspectorHost {
    public let udid: String
    private let controller: DeviceController
    private let runtimeIdentifier: String
    private let lock = NSLock()
    private var presentationValue: String
    private var runtimeRootValue: URL?
    public var onClose: (() -> Void)?
    public var onReport: ((String) -> Void)?

    public init(controller: DeviceController, runtimeIdentifier: String, presentation: String) {
        self.controller = controller
        udid = controller.udid
        self.runtimeIdentifier = runtimeIdentifier
        presentationValue = presentation
    }

    /// Main thread. The inspector compares this with the scope it observes later, so a display switch
    /// between opening and capturing refuses the capture instead of inspecting the other screen.
    public var inspectorDeviceID: String { udid }
    public var inspectorDisplayID: String { Self.displayID(controller) }

    /// The host's orientation name. Host updates it on the main thread when the device rotates.
    public var presentation: String {
        get { lock.withLock { presentationValue } }
        set { lock.withLock { presentationValue = newValue } }
    }

    public func inspectorScope() throws -> ViewInspectionScope {
        try ViewInspectionHostLedger.shared.observe(
            deviceID: udid, displayID: Self.displayID(controller), presentation: presentation,
            runtimeIdentifier: runtimeIdentifier, runtimeRoot: try runtimeRoot())
    }

    public func inspectorFrontProcess() throws -> ViewInspectorFrontProcess {
        // 앞 앱 PID만 필요하므로 루트 요소 하나만 읽는다.
        let inspection = try controller.axInspect(maxDepth: 0, maxCount: 1)
        guard let pid = inspection.frontmostPID, pid > 0 else {
            throw GestureHubError(String(localized: "앞에 있는 앱의 프로세스를 확인하지 못했습니다."))
        }
        let name = inspection.snapshot.elements.first?.label ?? ""
        return ViewInspectorFrontProcess(pid: pid, label: name.isEmpty ? "PID \(pid)" : name)
    }

    public func inspectorDidClose() { onClose?() }
    public func inspectorReport(_ message: String) { onReport?(message) }

    /// Display identity the scope is bound to: `main` for single-display devices, the lit screen for foldables.
    public static func displayID(_ controller: DeviceController) -> String {
        controller.displays.count > 1 ? "screen-\(controller.session.currentScreenID())" : "main"
    }

    /// Runtime root of the device's runtime, read once from `simctl list runtimes`. Background.
    private func runtimeRoot() throws -> URL {
        if let cached = lock.withLock({ runtimeRootValue }) { return cached }
        let json = try Shell.run("/usr/bin/xcrun", ["simctl", "list", "runtimes", "--json"])
        guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let runtimes = object["runtimes"] as? [[String: Any]],
              let match = runtimes.first(where: { $0["identifier"] as? String == runtimeIdentifier }),
              let root = match["runtimeRoot"] as? String, root.hasPrefix("/") else {
            throw GestureHubError(String(localized: "시뮬레이터 런타임 위치를 찾지 못했습니다."))
        }
        let url = URL(fileURLWithPath: root, isDirectory: true)
        lock.withLock { runtimeRootValue = url }
        return url
    }
}

/// Builds the inspector's resident helper image once per helper and Xcode version, on the first explicit
/// capture (the inspector calls `resources` on its work queue, never when the window opens).
public enum ViewInspectorResidentCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var built: ViewCaptureResources?
    public nonisolated(unsafe) static var applicationSupportSubpath: String = "GestureHub/view-inspector"

    public static func resources() throws -> ViewCaptureResources {
        try lock.withLock {
            if let built { return built }
            let bundled = try ViewCaptureResources.locate()
            if bundled.isResidentBuilt { built = bundled; return bundled }
            let destination = try cacheRoot().appendingPathComponent("resident-\(try fingerprint(bundled.directory))")
            let ready = ViewCaptureResources(directory: destination)
            if !ready.isResidentBuilt {
                // 이전에 끊긴 빌드가 남긴 폴더는 지우고 새로 만든다(buildResident는 빈 경로만 받는다).
                try? FileManager.default.removeItem(at: destination)
                try bundled.buildResident(into: destination)
            }
            built = ready
            return ready
        }
    }

    private static func cacheRoot() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = support.appendingPathComponent(applicationSupportSubpath, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return root
    }

    /// Hash of every helper source file plus the selected Xcode, so a changed helper or Xcode builds anew.
    private static func fingerprint(_ directory: URL) throws -> String {
        var hasher = SHA256()
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        for name in names where !name.hasPrefix(".") {
            let file = directory.appendingPathComponent(name)
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            hasher.update(data: Data(name.utf8))
            hasher.update(data: try Data(contentsOf: file))
        }
        hasher.update(data: Data(((try? Shell.run("/usr/bin/xcrun", ["xcodebuild", "-version"])) ?? "").utf8))
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
