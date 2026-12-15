import SwiftUI
import GestureKit
import SimBridge

// MARK: - simbox-Style Pinned Telemetry Header + Contextual Hinge/Pair Cards + Disclosure Accordion

/// 우측 인스펙터 최상단 실시간 텔레메트리 요약표 (Memory, CPU, Up for, Screen, Processes, Buffers + 성능 측정).
struct InspectorTelemetryHeader: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var expanded = true

    var body: some View {
        if model.controller != nil {
            let m = model.currentMetrics
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Circle()
                                .fill(m.isFrozen ? Color.cyan : Color.green)
                                .frame(width: 7, height: 7)
                            Text(m.isFrozen ? "일시정지 (0% CPU)" : "실행 중")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if !expanded {
                        Text("· \(m.memoryLabel) · \(m.cpuLabel)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button {
                        model.runLiveBenchmark()
                    } label: {
                        HStack(spacing: 3) {
                            if model.isBenchmarking {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10))
                            }
                            Text("성능 측정")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(model.isBenchmarking)
                    .help("제로카피 IOSurface 캡처·인프로세스 AX 스냅샷 속도 실측")
                }

                if expanded {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        telemetryRow("메모리", m.memoryLabel)
                        telemetryRow("CPU", m.cpuLabel)
                        telemetryRow("가동 시간", m.uptime)
                        telemetryRow("화면", model.screenResolutionText)
                        telemetryRow("프로세스", "\(m.processCount)")
                        telemetryRow("버퍼", m.bufferMode)
                    }
                    .font(.system(size: 11.5))

                    if let bench = model.lastBenchmark {
                        HStack(spacing: 8) {
                            Label(String(format: "PNG %.1fms", bench.screenshotMedianMs), systemImage: "camera.metering.spot")
                            Text("·")
                            Text(String(format: "Stream %.1fms", bench.jpegStreamMedianMs))
                            Text("·")
                            Text(String(format: "AX %.1fms", bench.axSnapshotMs))
                        }
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(theme.accent.opacity(0.10)))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func telemetryRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

/// 접는 기기(iPhone Duo) 선택 시 우측 인스펙터 상단에 바로 노출되는 simbox 스타일 `⌄ Hinge` 카드.
struct InspectorContextualHingeCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var angle: Double = 180
    @State private var editing = false
    @State private var expanded = true

    var body: some View {
        if model.isFoldable && model.controller != nil {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            Text("힌지 (Hinge)")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text(hingeSummaryText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Toggle("3D", isOn: $model.fold3DEnabled)
                        .toggleStyle(.button)
                        .controlSize(.mini)
                        .help("V68 3D 힌지 스테이지 / 2D 정밀 멀티터치 뷰 전환")
                }

                if expanded {
                    Slider(
                        value: Binding(
                            get: { angle },
                            set: { newVal in
                                angle = (newVal / 2).rounded() * 2
                                model.hingePosition = angle / 180.0
                            }
                        ),
                        in: 0...180
                    ) { isEditing in
                        editing = isEditing
                        if !isEditing {
                            model.setHinge(angle / 180.0)
                        }
                    }
                    .controlSize(.small)

                    // 프리셋 칩: Closed | Half open | Half open, landscape | Open | Reset view
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            presetChip("닫힘", active: Int(angle) <= 10 && !model.fold3DLandscapeTilt) {
                                angle = 0
                                model.setHingePreset(degrees: 0, landscape: false)
                            }
                            presetChip("반쯤 펼침", active: (80...120).contains(Int(angle)) && !model.fold3DLandscapeTilt) {
                                angle = 100
                                model.setHingePreset(degrees: 100, landscape: false)
                            }
                            presetChip("반쯤 가로", active: (80...120).contains(Int(angle)) && model.fold3DLandscapeTilt) {
                                angle = 100
                                model.fold3DEnabled = true
                                model.setHingePreset(degrees: 100, landscape: true)
                            }
                        }
                        HStack(spacing: 5) {
                            presetChip("펼침", active: Int(angle) >= 170 && !model.fold3DLandscapeTilt) {
                                angle = 180
                                model.setHingePreset(degrees: 180, landscape: false)
                            }
                            if model.fold3DEnabled {
                                Button("시점 초기화") {
                                    model.reset3DFoldView()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .onAppear {
                if let pos = model.hingePosition { angle = pos * 180 }
            }
            .onChange(of: model.hingePosition) { _, pos in
                if !editing, let pos { angle = pos * 180 }
            }
        }
    }

    private var hingeSummaryText: String {
        let degText = model.hingePosition == nil ? "—°" : "\(Int(angle.rounded()))°"
        if let role = model.litDisplayRole {
            return "\(degText) · \(model.isMovingHinge ? String(localized: "전환 중") : role)"
        }
        return degText
    }

    private func presetChip(_ title: LocalizedStringKey, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .foregroundStyle(active ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? theme.accent : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Inspect & Simulate Disclosure Sections (For Device Tab)

struct InspectorDiagnosticsSections: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    @State private var showLogs = false
    @State private var logBundleID = "com.gesturehub.GestureLab"
    @State private var logFilter = ""

    @State private var showWebInspector = false
    @State private var selectedWebRef = ""
    @State private var jsExpression = "document.title"

    @State private var showBiometrics = true
    @State private var biometricKind: BiometricKind = .face

    @State private var showSimulate = false
    @State private var customLat = "37.5665"
    @State private var customLon = "126.9780"
    @State private var pushBundleID = "com.gesturehub.GestureLab"
    @State private var pushTitle = "GestureHub"
    @State private var pushBody = "테스트 푸시 알림입니다."
    @State private var statusBarPinned = false
    @State private var privacyService = "all"

    @State private var showPairing = false
    @State private var targetWatchUDID = ""
    @State private var targetPhoneUDID = ""

    var body: some View {
        // 1. 생체인증 (Face ID / Touch ID)
        Section {
            DisclosureGroup("생체인증 (Face ID · Touch ID)", isExpanded: $showBiometrics) {
                Picker("종류", selection: $biometricKind) {
                    ForEach(BiometricKind.allCases) { k in
                        Text(k.label).tag(k)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 6) {
                    Button("생체인증 등록") { model.triggerBiometric(.enroll, kind: biometricKind) }
                    Button("일치 ✓") { model.triggerBiometric(.match, kind: biometricKind) }
                        .tint(.green)
                    Button("불일치 ✕") { model.triggerBiometric(.noMatch, kind: biometricKind) }
                        .tint(.red)
                    Button("해제") { model.triggerBiometric(.unenroll, kind: biometricKind) }
                }
                .controlSize(.small)
            }
        } header: {
            Text("검사 · 시뮬레이션")
        }

        // 2. 위치 · 푸시 · 상태바 · 권한 시뮬레이션
        Section {
            DisclosureGroup("위치 · 푸시 · 상태바 · 권한", isExpanded: $showSimulate) {
                LabeledContent("빠른 위치") {
                    HStack(spacing: 4) {
                        Button("서울") {
                            customLat = "37.5665"; customLon = "126.9780"
                            model.simulateLocation(latitude: 37.5665, longitude: 126.9780, label: "서울")
                        }
                        Button("Cupertino") {
                            customLat = "37.3346"; customLon = "-122.0090"
                            model.simulateLocation(latitude: 37.3346, longitude: -122.0090, label: "Cupertino")
                        }
                        Button("초기화") { model.clearSimulatedLocation() }
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 6) {
                    TextField("위도", text: $customLat)
                        .textFieldStyle(.roundedBorder)
                    TextField("경도", text: $customLon)
                        .textFieldStyle(.roundedBorder)
                    Button("적용") {
                        if let lat = Double(customLat), let lon = Double(customLon) {
                            model.simulateLocation(latitude: lat, longitude: lon)
                        }
                    }
                    .controlSize(.small)
                }

                Toggle("상태바 9:41 고정", isOn: $statusBarPinned)
                    .onChange(of: statusBarPinned) { _, on in
                        model.applyCleanStatusBar(enable: on)
                    }

                VStack(alignment: .leading, spacing: 6) {
                    Text("푸시 알림 보내기").font(.caption).foregroundStyle(.secondary)
                    TextField("앱 번들 ID", text: $pushBundleID)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 6) {
                        TextField("제목", text: $pushTitle)
                            .textFieldStyle(.roundedBorder)
                        TextField("내용", text: $pushBody)
                            .textFieldStyle(.roundedBorder)
                        Button("전송") {
                            model.sendSimulatedPush(bundleID: pushBundleID, title: pushTitle, body: pushBody)
                        }
                        .controlSize(.small)
                        .disabled(pushBundleID.isEmpty)
                    }
                }

                LabeledContent("권한") {
                    HStack(spacing: 4) {
                        Picker("권한", selection: $privacyService) {
                            Text("전체").tag("all")
                            Text("위치").tag("location-always")
                            Text("사진").tag("photos")
                            Text("카메라").tag("camera")
                            Text("마이크").tag("microphone")
                        }
                        .labelsHidden()
                        .frame(width: 85)
                        Button("허용") { model.applyPrivacy(grant: true, service: privacyService, bundleID: pushBundleID) }
                        Button("취소") { model.applyPrivacy(grant: false, service: privacyService, bundleID: pushBundleID) }
                    }
                    .controlSize(.small)
                }
            }

            // 3. 실시간 앱 로그 (Logs)
            DisclosureGroup("앱 통합 로그 (Logs)", isExpanded: $showLogs) {
                HStack(spacing: 6) {
                    TextField("번들 ID (예: com.apple.Preferences)", text: $logBundleID)
                        .textFieldStyle(.roundedBorder)
                    Button(model.isFetchingAppLogs ? "읽는 중…" : "로그 읽기") {
                        model.fetchAppLogs(bundleID: logBundleID, filter: logFilter)
                    }
                    .controlSize(.small)
                    .disabled(model.isFetchingAppLogs || logBundleID.isEmpty)
                }
                TextField("필터 단어 (선택)", text: $logFilter)
                    .textFieldStyle(.roundedBorder)

                if model.liveAppLogs.isEmpty {
                    Text("번들 ID를 입력하고 로그 읽기를 누르면 최근 통합 로그를 스트리밍합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(model.liveAppLogs.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(height: 140)
                }
            }

            // 4. Web Inspector (WKWebView / Safari)
            DisclosureGroup("Web Inspector (WKWebView · JS)", isExpanded: $showWebInspector) {
                HStack {
                    Text("열린 웹 페이지 \(model.webTargets.count)개")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("새로고침") { model.refreshWebInspectorTargets() }
                        .controlSize(.mini)
                }
                if !model.webTargets.isEmpty {
                    Picker("대상", selection: $selectedWebRef) {
                        Text("자동(첫 페이지)").tag("")
                        ForEach(model.webTargets, id: \.ref) { t in
                            Text("\(t.appName) · \(t.title.isEmpty ? t.url : t.title)").tag(t.ref)
                        }
                    }
                }
                HStack(spacing: 6) {
                    TextField("JavaScript 식", text: $jsExpression)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .onSubmit {
                            model.evaluateWebJS(jsExpression, targetRef: selectedWebRef.isEmpty ? nil : selectedWebRef)
                        }
                    Button("실행") {
                        model.evaluateWebJS(jsExpression, targetRef: selectedWebRef.isEmpty ? nil : selectedWebRef)
                    }
                    .controlSize(.small)
                }
                if !model.webEvalOutput.isEmpty {
                    Text(model.webEvalOutput)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                }
            }
            .onChange(of: showWebInspector) { _, open in
                if open { model.refreshWebInspectorTargets() }
            }

            // 5. Watch ↔ iPhone 페어링
            if model.family == .watch || model.family == .phone {
                DisclosureGroup("Apple Watch 페어링 (Pair)", isExpanded: $showPairing) {
                    let watches = model.devices.filter { $0.productFamily == "Apple Watch" }
                    let phones = model.devices.filter { $0.productFamily == "iPhone" }
                    if watches.isEmpty || phones.isEmpty {
                        Text("페어링하려면 iPhone과 Apple Watch 시뮬레이터가 모두 있어야 합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Watch", selection: $targetWatchUDID) {
                            Text("Watch 선택").tag("")
                            ForEach(watches, id: \.udid) { w in Text(w.name).tag(w.udid) }
                        }
                        Picker("iPhone", selection: $targetPhoneUDID) {
                            Text("iPhone 선택").tag("")
                            ForEach(phones, id: \.udid) { p in Text(p.name).tag(p.udid) }
                        }
                        HStack {
                            Button("페어링 만들기") {
                                let w = targetWatchUDID.isEmpty ? (model.family == .watch ? (model.selectedUDID ?? "") : (watches.first?.udid ?? "")) : targetWatchUDID
                                let p = targetPhoneUDID.isEmpty ? (model.family == .phone ? (model.selectedUDID ?? "") : (phones.first?.udid ?? "")) : targetPhoneUDID
                                if !w.isEmpty && !p.isEmpty {
                                    model.createWatchPair(watchUDID: w, phoneUDID: p)
                                }
                            }
                            .controlSize(.small)
                            Spacer()
                            Button("목록 갱신") { model.refreshPairs() }
                                .controlSize(.mini)
                        }
                    }

                    ForEach(model.devicePairs) { pair in
                        HStack {
                            Circle()
                                .fill(pair.isActive ? Color.green : Color.secondary)
                                .frame(width: 6, height: 6)
                            Text("\(pair.watchName) ↔ \(pair.phoneName)")
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Button("해제", role: .destructive) {
                                model.removeWatchPair(pairUDID: pair.pairUDID)
                            }
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }
}
