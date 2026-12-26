import SwiftUI
import AppKit
import GestureKit

// MARK: - Turbo Lifecycle, Telemetry, 3D Hinge, Video Recording, Biometrics, Pairing & Web Hub

extension AppModel {
    package var isCurrentDeviceFrozen: Bool {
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
        perform(String(localized: "재시작")) { [weak self] in
            try SimulatorLifecycle.restart(udid: device.udid)
            DispatchQueue.main.async { [weak self] in
                self?.showToast(String(localized: "\(device.name) 재시작 완료"))
            }
        } completion: { [weak self] in
            guard let self else { return }
            self.reloadDevices()
            self.connect()
            self.pollTelemetryAndOrientationInBackground()
        }
    }

    // MARK: 3D Foldable Stage Controls

    func setHingePreset(degrees: Double, landscape: Bool = false) {
        fold3DLandscapeTilt = landscape
        setHinge(degrees / 180.0)
    }

    package func reset3DFoldView() {
        fold3DLandscapeTilt = false
        fold3DMode = .touch
        is3DCameraDisplaced = false
        fold3DResetToken = UUID()
    }

    /// 기기 방향·3D 카메라(회전·위치·줌)·터치 도구를 한 번에 기본 상태로 되돌린다 (⌘0).
    /// 폴더블 기기의 현재 힌지 접힘 각도(닫힘·반쯤 펼침·펼침)는 그대로 유지한다.
    package func resetDeviceToDefaultState() {
        if let udid = selectedUDID, isCurrentDeviceFrozen {
            SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
            frozenUDIDs = SimulatorFreezeManager.shared.frozenUDIDs()
            pollTelemetryAndOrientationInBackground()
        }
        clearPins()
        directFingers = 1
        pointerMode = .touch
        ax.picking = false
        ax.showGuides = false
        ax.showGrid = false
        showFrame = true
        showTouches = true
        reset3DFoldView()

        if deviceOrientation != .portrait {
            restorePortraitIfNeeded()
        }
        showToast(String(localized: "기본 상태로 되돌렸습니다"))
    }

    package func submit3DTouch(phase: TouchPhase, point: NPoint, edge: ScreenEdge? = nil) {
        submit3DTouches(phase: phase, points: [point.clamped], edge: edge)
    }

    package func submit3DTouches(phase: TouchPhase, points: [NPoint], edge: ScreenEdge? = nil) {
        // 스크롤하는 도중 실행이 시작돼도 떼는 신호는 보낸다. 안 보내면 기기에 손가락이 눌린 채 남는다.
        guard controller != nil, !isRunning || phase == .ended else { return }
        SimulatorFreezeManager.shared.thawIfNeeded(udid: selectedUDID ?? "")
        directTouch(TouchSample(t: 0, phase: phase, points: points.map(\.clamped), edge: edge))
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

    /// 두 기기 가운데 하나라도 다른 쪽이 쓰고 있으면 거절된다. 이 창의 임대는 그대로 쓴다.
    func createWatchPair(watchUDID: String, phoneUDID: String) {
        let pairing = Pairing(person: humanLease)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                guard case .created(let id, _, _) = try pairing.run("create", watchUDID, phoneUDID) else { return }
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
        let pairing = Pairing(person: humanLease)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                _ = try pairing.run("unpair", pairUDID)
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
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let udid = selectedUDID else { return }
        // 이름은 일부만 맞아도 다른 기기의 페이지를 고를 수 있다.
        let query = WebInspectorQuery(device: udid, app: nil, page: targetRef)
        performBeside({
            do { return try WebInspectorClient().evaluateJS(script, awaitPromise: true, on: query) }
            catch { return "Error: \(error.localizedDescription)" }
        }, completion: { [weak self] output in self?.webEvalOutput = output })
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

    func copyExpiringWebShareLink(allowControl: Bool, ttlSeconds: TimeInterval = 1800) {
        // 기기를 정하지 않은 링크는 모든 시뮬레이터를 연다.
        guard let udid = selectedUDID else {
            showToast(String(localized: "공유할 시뮬레이터를 먼저 고르세요"), error: true)
            return
        }
        do {
            if !webHubStatus.running {
                webHubStatus = try GestureWebHub.shared.start(host: "0.0.0.0", port: 8080)
            }
            let link = try GestureWebHub.shared.createScopedLink(udid: udid, allowControl: allowControl, ttlSeconds: ttlSeconds)
            let url = link.lanURL ?? link.localURL
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url, forType: .string)
            showToast(allowControl
                      ? String(localized: "30분 제어 공유 링크를 복사했습니다")
                      : String(localized: "30분 읽기 전용 공유 링크를 복사했습니다"))
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    // MARK: Vision Neural-Engine Pixel OCR

    func runVisionOCR() {
        guard let controller, !isRunningOCR else { return }
        isRunningOCR = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let report = try SimulatorOCR.recognize(controller: controller)
                DispatchQueue.main.async {
                    self?.isRunningOCR = false
                    self?.ocrReport = report
                    self?.showToast(String(localized: "Vision OCR 완료: 텍스트 \(report.items.count)개 (\(String(format: "%.1f", report.elapsedMs))ms)"))
                }
            } catch {
                DispatchQueue.main.async {
                    self?.isRunningOCR = false
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    func tapOCRItem(_ item: SimulatorOCRItem) {
        var tapSpec = GestureSpec(kind: .tap)
        tapSpec.center = NPoint(item.centerX, item.centerY)
        run(.gesture(tapSpec))
        showToast(String(localized: "OCR 탭: \(item.text)"))
    }

    // MARK: Dual Foldable Screenshot (Cover + Inner)

    func captureDualFoldableScreenshot() {
        guard let controller, controller.isFoldable else { return }
        let folder = Self.screenshotFolder()
        let base = Self.screenshotBaseName(device: controller.name)
        let outURL = folder.appendingPathComponent(base + ".png")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let rep = try FoldableDualScreenshot.capture(controller: controller, baseOutputURL: outURL, settleSeconds: 1.1)
                DispatchQueue.main.async {
                    self?.append(String(localized: "듀얼 스크린샷 저장: \(rep.foldedPath), \(rep.unfoldedPath)"))
                    self?.showToast(String(localized: "커버+메인 듀얼 스크린샷 저장 완료"))
                }
            } catch {
                DispatchQueue.main.async {
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    // MARK: Simulator Process Tree (`ps`) & CPU Sampling Profiler (`Speedscope`)

    func refreshSimProcesses(filter: String? = nil) {
        guard let udid = selectedUDID else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let list = SimulatorProcessInspector.list(udid: udid, filter: filter, sortBy: .cpu)
            DispatchQueue.main.async {
                self?.simProcesses = list
            }
        }
    }

    func captureSpeedscopeProfile(target: String, seconds: Int = 3) {
        guard let udid = selectedUDID, !isProfilingCPU else { return }
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "SpringBoard" : target
        isProfilingCPU = true
        let folder = Self.screenshotFolder()
        let safeTarget = cleanTarget.replacingOccurrences(of: "/", with: "_")
        let outURL = folder.appendingPathComponent("Profile-\(safeTarget)-\(Int(Date().timeIntervalSince1970)).speedscope.json")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let rep = try SimulatorProfiler.sample(udid: udid, target: cleanTarget, seconds: seconds, format: .speedscope, outputURL: outURL)
                DispatchQueue.main.async {
                    self?.isProfilingCPU = false
                    self?.lastProfileReport = rep
                    self?.append(String(localized: "Speedscope 프로파일 저장: \(outURL.path)"))
                    self?.showToast(String(localized: "Speedscope 저장됨 · \(outURL.lastPathComponent)"))
                }
            } catch {
                DispatchQueue.main.async {
                    self?.isProfilingCPU = false
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    // MARK: Proxy-Free Network Capture & API Mocker

    func refreshNetState() {
        guard let udid = selectedUDID else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let mocks = SimulatorNetworkManager.shared.listMocks(udid: udid)
            let logs = SimulatorNetworkManager.shared.logs(udid: udid, limit: 80)
            let captured = SimulatorNetworkManager.shared.capturedBundles(udid: udid)
            DispatchQueue.main.async {
                self?.netMocks = mocks
                self?.netEvents = logs
                self?.capturedNetBundles = captured
            }
        }
    }

    /// Starts the app again to capture it. To stop, the app keeps running, and goes on recording until it ends.
    func setNetCapture(bundleID: String, enabled: Bool) {
        guard let udid = selectedUDID, !bundleID.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                _ = try SimulatorNetworkManager.shared.setCapture(udid: udid, bundleID: bundleID, enabled: enabled, relaunch: enabled)
                DispatchQueue.main.async {
                    self?.refreshNetState()
                    self?.showToast(enabled ? String(localized: "네트워크 캡처를 켜고 앱을 다시 실행했습니다: \(bundleID)")
                        : String(localized: "다음 실행부터 캡처하지 않습니다. 이미 캡처 중인 앱은 종료될 때까지 계속 기록합니다: \(bundleID)"))
                }
            } catch {
                DispatchQueue.main.async {
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    func addNetMock(url: String, status: Int, body: String?, latencyMs: Int?, fail: String?) {
        guard let udid = selectedUDID else { return }
        do {
            _ = try SimulatorNetworkManager.shared.addMock(udid: udid, url: url, status: status, body: body, latencyMs: latencyMs, fail: fail)
            refreshNetState()
            showToast(String(localized: "네트워크 Mock 규칙 추가됨"))
        } catch {
            showToast(error.localizedDescription, error: true)
        }
    }

    func clearNetMocks() {
        guard let udid = selectedUDID else { return }
        try? SimulatorNetworkManager.shared.clearMocks(udid: udid)
        refreshNetState()
        showToast(String(localized: "네트워크 Mock 규칙을 비웠습니다"))
    }

    // MARK: APFS CoW Saved Device Snapshots & Mach-O Smart Install & Fidelity

    func refreshSavedStates() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let list = SimulatorSavedStates.list(includeSizes: false)
            DispatchQueue.main.async {
                self?.savedStates = list
            }
        }
    }

    /// 같은 이름의 저장본이 있으면 저장하지 않고 `savedCopyToReplace`에 그 이름을 둔다. 사람이 답한 뒤에만 `replace`로 부른다.
    func saveCurrentDeviceState(name: String, replace: Bool = false) {
        guard let udid = selectedUDID, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if !replace {
            do {
                savedCopyToReplace = try SimulatorSavedStates.existingCopy(for: name)
            } catch {
                showToast(error.localizedDescription, error: true)
                return
            }
            guard savedCopyToReplace == nil else { return }
        }
        perform(String(localized: "상태 스냅샷 저장")) { [weak self] in
            let simHub = try SimulatorHub()
            _ = try SimulatorSavedStates.save(udid: udid, name: name, replace: replace, hub: simHub)
            DispatchQueue.main.async { [weak self] in
                self?.showToast(String(localized: "APFS CoW 스냅샷 저장 완료: \(name)"))
            }
        } completion: { [weak self] in
            self?.reloadDevices()
            self?.connect()
            self?.refreshSavedStates()
        }
    }

    func restoreSavedState(_ state: SimulatorSavedState) {
        let targetUDID = selectedUDID ?? state.sourceUDID
        guard claimInput() else { return }
        let token = humanLeaseToken
        perform(String(localized: "상태 스냅샷 복원"), claim: false) { [weak self] in
            let simHub = try SimulatorHub()
            _ = try SimulatorSavedStates.restore(name: state.name, targetDeviceNameOrUDID: targetUDID, token: token, replace: true, bootAfter: true, hub: simHub)
            DispatchQueue.main.async { [weak self] in
                self?.showToast(String(localized: "스냅샷 즉시 복원 완료: \(state.name)"))
            }
        } completion: { [weak self] in
            self?.reloadDevices()
            self?.connect()
        }
    }

    func deleteSavedState(_ state: SimulatorSavedState) {
        try? SimulatorSavedStates.delete(name: state.name)
        refreshSavedStates()
    }

    func chooseAndSmartInstallApp() {
        guard let udid = selectedUDID else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = String(localized: "빠른 설치")
        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let res = try MachOAppCache.installSmart(udid: udid, appURL: appURL, ifChanged: true)
                DispatchQueue.main.async {
                    let msg = res.skipped
                        ? String(localized: "재설치 생략 (Mach-O LC_UUID 동일 · \(String(format: "%.1f", res.elapsedMs))ms)")
                        : String(localized: "설치 완료 (\(res.fingerprint.bundleID) · \(String(format: "%.0f", res.elapsedMs))ms)")
                    self?.append(msg)
                    self?.showToast(msg)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.showToast(error.localizedDescription, error: true)
                }
            }
        }
    }

    func setDeviceFidelity(_ mode: String) {
        guard let udid = selectedUDID else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if let applied = try? SimulatorDeterministicTools.fidelity(udid: udid, mode: mode) {
                DispatchQueue.main.async {
                    self?.currentFidelity = applied
                    self?.showToast(String(localized: "그래픽 품질 모드: \(applied.uppercased())"))
                }
            }
        }
    }
}
