import SwiftUI
import AppKit
import GestureKit
import SimBridge

// MARK: - Turbo Lifecycle, Telemetry, 3D Hinge, Video Recording, Biometrics, Pairing & Web Hub

extension AppModel {
    var isCurrentDeviceFrozen: Bool {
        guard let udid = selectedUDID else { return false }
        return frozenUDIDs.contains(udid.uppercased())
    }

    var currentMetrics: SimulatorDeviceMetrics {
        guard let udid = selectedUDID else { return SimulatorDeviceMetrics(udid: "") }
        return fleetSummary.byUDID[udid] ?? SimulatorDeviceMetrics(udid: udid, isFrozen: isCurrentDeviceFrozen)
    }

    var screenResolutionText: String {
        guard let controller else { return "—" }
        let px = controller.pixelSize
        let scale = controller.session.screenScale
        if scale > 0 {
            return "\(Int(px.width)) × \(Int(px.height)) px (@\(Int(scale))x)"
        }
        return "\(Int(px.width)) × \(Int(px.height)) px"
    }

    /// 백그라운드 큐에서 텔레메트리·인터페이스 방향·페어링 상태를 비동기로 갱신한다(메인 스레드 XPC 블로킹 제거).
    func pollTelemetryAndOrientationInBackground() {
        let devicesSnapshot = self.devices
        let bootedUDIDs = devicesSnapshot.filter(\.isBooted).map(\.udid)
        let activeController = self.controller
        let wantsAutoRotate = self.autoRotate
        let currentUDID = self.selectedUDID

        Self.telemetryQueue.async { [weak self] in
            let fleet = SimulatorTelemetry.shared.summary(bootedUDIDs: bootedUDIDs, maxAge: 1.0)
            let frozen = SimulatorFreezeManager.shared.frozenUDIDs()
            var nextRotation: Int?
            if wantsAutoRotate, let c = activeController, let currentUDID, !frozen.contains(currentUDID.uppercased()) {
                switch c.session.interfaceOrientation() {
                case 2: nextRotation = 180
                case 3: nextRotation = 90
                case 4: nextRotation = 270
                case 1: nextRotation = 0
                default: break
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.fleetSummary != fleet { self.fleetSummary = fleet }
                if self.frozenUDIDs != frozen { self.frozenUDIDs = frozen }
                if let nextRotation, self.controller === activeController, self.displayRotation != nextRotation {
                    self.displayRotation = nextRotation
                }
            }
        }
    }

    private static let telemetryQueue = DispatchQueue(label: "gesturehub.telemetry", qos: .utility)

    // MARK: Freeze / Thaw / Restart

    func toggleFreeze(udid target: String? = nil) {
        guard let udid = target ?? selectedUDID else { return }
        let currentlyFrozen = frozenUDIDs.contains(udid.uppercased())
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let report = currentlyFrozen
                    ? try SimulatorFreezeManager.shared.thaw(udid: udid)
                    : try SimulatorFreezeManager.shared.freeze(udid: udid)
                let frozen = SimulatorFreezeManager.shared.frozenUDIDs()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.frozenUDIDs = frozen
                    self.pollTelemetryAndOrientationInBackground()
                    let msg = report.frozen
                        ? String(localized: "일시정지됨 (0% CPU · \(String(format: "%.1f", report.elapsedMs))ms)")
                        : String(localized: "즉시 깨어남 (\(String(format: "%.1f", report.elapsedMs))ms)")
                    self.append(msg)
                    self.showToast(msg)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.append(error.localizedDescription, error: true)
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    func restartSelectedDevice() {
        guard let device = selectedDevice else { return }
        if isVideoRecording { stopVideoRecording() }
        perform(String(localized: "재시작")) {
            try SimulatorLifecycle.restart(udid: device.udid)
        } completion: { [weak self] in
            guard let self else { return }
            self.reloadDevices()
            self.connect()
            self.pollTelemetryAndOrientationInBackground()
            self.showToast(String(localized: "\(device.name) 재시작 완료"))
        }
    }

    // MARK: 3D Foldable Stage Controls

    func setHingePreset(degrees: Double, landscape: Bool = false) {
        fold3DLandscapeTilt = landscape
        setHinge(degrees / 180.0)
    }

    func reset3DFoldView() {
        fold3DLandscapeTilt = false
        fold3DResetToken = UUID()
    }

    func submit3DTouch(phase: TouchPhase, point: NPoint) {
        guard controller != nil, !isRunning else { return }
        SimulatorFreezeManager.shared.thawIfNeeded(udid: selectedUDID ?? "")
        directTouch(TouchSample(t: 0, phase: phase, points: [point.clamped]))
    }

    // MARK: Interactive Screen Video Recording

    func toggleVideoRecording() {
        if isVideoRecording {
            stopVideoRecording()
        } else {
            startVideoRecording()
        }
    }

    func startVideoRecording() {
        guard let controller else { return }
        let folder = Self.screenshotFolder()
        let base = Self.screenshotBaseName(device: controller.name)
        var url = folder.appendingPathComponent(base + ".mp4")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).mp4")
            n += 1
        }
        let display = controller.isFoldable ? controller.followLitDisplay().map { String($0) } : nil
        do {
            try videoRecorder.start(udid: controller.udid, outputURL: url, codec: "h264", display: display)
            isVideoRecording = true
            append(String(localized: "화면 비디오 녹화 시작: \(url.lastPathComponent)"))
            showToast(String(localized: "화면 비디오 녹화 중… 다시 누르면 저장됩니다"))
        } catch {
            append(error.localizedDescription, error: true)
            showToast(error.localizedDescription, error: true)
        }
    }

    func stopVideoRecording() {
        guard isVideoRecording else { return }
        isVideoRecording = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let url = self?.videoRecorder.stop()
            DispatchQueue.main.async {
                guard let self else { return }
                if let url {
                    self.append(String(localized: "비디오 저장: \(url.path)"))
                    self.showToast(String(localized: "비디오 저장됨 · \(url.lastPathComponent)"))
                }
            }
        }
    }

    // MARK: Biometrics (Face ID / Touch ID)

    func triggerBiometric(_ action: BiometricAction, kind: BiometricKind = .face) {
        guard let controller else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try SimulatorBiometrics.perform(udid: controller.udid, session: controller.session, action: action, kind: kind)
                DispatchQueue.main.async {
                    let msg = "\(kind.label): \(action.label)"
                    self?.append(msg)
                    self?.showToast(msg)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.append(error.localizedDescription, error: true)
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    // MARK: Simulate (Location / Push / Status Bar / Privacy)

    func simulateLocation(latitude: Double, longitude: Double, label: String? = nil) {
        run(.location(latitude: latitude, longitude: longitude))
        if let label {
            showToast(String(localized: "위치 설정: \(label)"))
        }
    }

    func clearSimulatedLocation() {
        guard let udid = selectedUDID else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "location", udid, "clear"])
            DispatchQueue.main.async {
                self?.showToast(String(localized: "시뮬레이션 위치를 초기화했습니다"))
            }
        }
    }

    func sendSimulatedPush(bundleID: String, title: String, body: String) {
        let payloadObj: [String: Any] = [
            "aps": [
                "alert": ["title": title, "body": body],
                "sound": "default"
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payloadObj),
              let json = String(data: data, encoding: .utf8) else { return }
        run(.push(bundleID: bundleID, payload: json))
        showToast(String(localized: "\(bundleID)에 푸시 알림을 보냈습니다"))
    }

    func applyCleanStatusBar(enable: Bool) {
        run(.statusBarOverride(enable))
        showToast(enable ? String(localized: "상태바를 9:41로 고정했습니다") : String(localized: "상태바 고정을 해제했습니다"))
    }

    func applyPrivacy(grant: Bool, service: String, bundleID: String) {
        guard !bundleID.isEmpty else { return }
        run(.privacy(grant: grant, service: service, bundleID: bundleID))
        showToast(String(localized: "권한 적용: \(service)"))
    }

    // MARK: Watch <-> iPhone Pairing

    func refreshPairs() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let list = (try? SimulatorPairing.listPairs()) ?? []
            DispatchQueue.main.async {
                if self?.devicePairs != list { self?.devicePairs = list }
            }
        }
    }

    func createWatchPair(watchUDID: String, phoneUDID: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let id = try SimulatorPairing.pair(watchUDID: watchUDID, phoneUDID: phoneUDID)
                let list = (try? SimulatorPairing.listPairs()) ?? []
                DispatchQueue.main.async {
                    self?.devicePairs = list
                    self?.append(String(localized: "Watch 페어링 완료: \(id)"))
                    self?.showToast(String(localized: "Watch ↔ iPhone 페어링 완료"))
                }
            } catch {
                DispatchQueue.main.async {
                    self?.append(error.localizedDescription, error: true)
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    func removeWatchPair(pairUDID: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try SimulatorPairing.unpair(pairUDID: pairUDID)
                let list = (try? SimulatorPairing.listPairs()) ?? []
                DispatchQueue.main.async {
                    self?.devicePairs = list
                    self?.showToast(String(localized: "페어링을 해제했습니다"))
                }
            } catch {
                DispatchQueue.main.async {
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    // MARK: Benchmark & AX Audit & Web Inspector & Live App Logs

    func runLiveBenchmark() {
        guard let controller, !isBenchmarking else { return }
        isBenchmarking = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let report = try SimulatorBenchmark.run(controller: controller, samples: 5, includeFreezeThaw: false)
                DispatchQueue.main.async {
                    self?.isBenchmarking = false
                    self?.lastBenchmark = report
                    self?.showToast(String(localized: "벤치마크: PNG \(String(format: "%.1f", report.screenshotMedianMs))ms · AX \(String(format: "%.1f", report.axSnapshotMs))ms"))
                }
            } catch {
                DispatchQueue.main.async {
                    self?.isBenchmarking = false
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    func runAXAudit() {
        guard let controller else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let snap = try controller.axElements()
                let report = SimulatorAXAuditor.audit(elements: snap.elements, screenSize: snap.screenSize)
                DispatchQueue.main.async {
                    self?.axAuditReport = report
                    self?.ax.refresh(controller: controller)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    func refreshWebInspectorTargets() {
        let devName = selectedDevice?.name
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let listing = WebInspectorClient().listTargets(device: devName)
            DispatchQueue.main.async {
                self?.webTargets = listing.targets
            }
        }
    }

    func evaluateWebJS(_ script: String, targetRef: String?) {
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let query = WebInspectorQuery(device: selectedDevice?.name, app: nil, page: targetRef)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let out = try WebInspectorClient().evaluateJS(script, awaitPromise: true, on: query)
                DispatchQueue.main.async {
                    self?.webEvalOutput = out
                }
            } catch {
                DispatchQueue.main.async {
                    self?.webEvalOutput = "Error: \(error.localizedDescription)"
                }
            }
        }
    }

    func fetchAppLogs(bundleID: String, filter: String?) {
        guard let controller, !bundleID.trimmingCharacters(in: .whitespaces).isEmpty, !isFetchingAppLogs else { return }
        isFetchingAppLogs = true
        liveAppLogs.removeAll()
        let cleanFilter = filter?.isEmpty == true ? nil : filter
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = try? controller.streamAppLogs(bundleID: bundleID, filter: cleanFilter, seconds: 2.5, includeDebug: false) { line in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.liveAppLogs.append(line)
                    if self.liveAppLogs.count > 200 { self.liveAppLogs.removeFirst(self.liveAppLogs.count - 200) }
                }
            }
            DispatchQueue.main.async {
                self?.isFetchingAppLogs = false
            }
        }
    }

    // MARK: Embedded Cross-Platform Web Hub (Mac / Linux / Windows Browser Control)

    func toggleWebHub(lan: Bool) {
        if webHubStatus.running {
            GestureWebHub.shared.stop()
            webHubStatus = GestureWebHub.shared.status
            showToast(String(localized: "웹 허브를 중지했습니다"))
        } else {
            do {
                let host = lan ? "0.0.0.0" : "127.0.0.1"
                webHubStatus = try GestureWebHub.shared.start(host: host, port: 8080)
                let url = webHubStatus.lanURL ?? webHubStatus.localURL
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url, forType: .string)
                showToast(String(localized: "웹 허브 시작됨 · 주소를 클립보드에 복사했습니다"))
            } catch {
                showToast(error.localizedDescription, error: true)
            }
        }
    }
}
