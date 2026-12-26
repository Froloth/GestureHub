import SwiftUI
import GestureKit

/// "기기 추가" 창: 새 기기 만들기, 런타임 내려받기, 기기 카탈로그.
struct DeviceLibraryView: View {
    @EnvironmentObject var model: DeviceLibraryModel

    var body: some View {
        Group {
            switch model.tab {
            case .device: NewDevicePane()
            case .runtime: RuntimePane()
            case .catalog: CatalogPane()
            }
        }
        .frame(minWidth: 640, minHeight: 460)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("보기", selection: $model.tab) {
                    ForEach(DeviceLibraryModel.Tab.allCases) { tab in
                        Text(tab.label).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        .navigationTitle("기기 추가")
        .confirmationDialog(downloadTitle, isPresented: downloadDialogShown, titleVisibility: .visible) {
            if let runtime = model.pendingDownload {
                Button("내려받기") { model.install(runtime) ; model.pendingDownload = nil }
            }
            Button("취소", role: .cancel) { model.pendingDownload = nil }
        } message: {
            Text("Apple 서버에서 내려받아 설치합니다. 내려받는 동안 이 창을 닫아도 계속됩니다.")
        }
    }

    private var downloadTitle: String {
        guard let r = model.pendingDownload else { return "" }
        return String(localized: "\(r.name)(\(r.sizeLabel))를 내려받을까요?")
    }

    private var downloadDialogShown: Binding<Bool> {
        Binding(get: { model.pendingDownload != nil }, set: { if !$0 { model.pendingDownload = nil } })
    }
}

// MARK: - 공용

extension DeviceFamily {
    var librarySymbol: String {
        switch self {
        case .phone: return "iphone"
        case .pad: return "ipad"
        case .watch: return "applewatch"
        case .tv: return "appletv"
        case .vision: return "visionpro"
        case .unknown: return "questionmark.square.dashed"
        }
    }
}

private struct NewBadge: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Text("새로 나옴")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(.white)
            .background(Capsule().fill(theme.accent))
            .accessibilityLabel("새로 나온 기기 종류")
    }
}

private struct FeatureChips: View {
    let features: [String]

    var body: some View {
        // 줄바꿈되는 칩 목록.
        FlowLayout(spacing: 6) {
            ForEach(features, id: \.self) { feature in
                Text(feature)
                    .font(.callout)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.quaternary))
            }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 새 기기

private struct NewDevicePane: View {
    @EnvironmentObject var model: DeviceLibraryModel

    var body: some View {
        HStack(spacing: 0) {
            TypeSidebar()
                .frame(width: 260)
            Divider()
            if let type = model.selectedType {
                NewDeviceDetail(type: type)
            } else {
                ContentUnavailableView(model.isLoading ? "기기 종류를 읽는 중" : "기기 종류가 없습니다",
                                       systemImage: model.family.librarySymbol,
                                       description: Text(model.lastError ?? String(localized: "왼쪽에서 기기군을 고르세요.")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct TypeSidebar: View {
    @EnvironmentObject var model: DeviceLibraryModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("기기군", selection: Binding(get: { model.family }, set: { model.selectFamily($0) })) {
                ForEach(model.families, id: \.self) { family in
                    Label(family.label, systemImage: family.librarySymbol)
                        .labelStyle(.iconOnly)
                        .help(family.label)
                        .tag(family)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            List(selection: $model.selectedTypeID) {
                Section(model.family.label) {
                    ForEach(model.typesForFamily) { type in
                        TypeRow(type: type, isNew: model.newTypeIDs.contains(type.identifier), supported: model.isSupported(type))
                            .tag(Optional(type.identifier))
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if model.isLoading { ProgressView().controlSize(.small) }
            }
        }
        .background(.background.secondary)
    }
}

private struct TypeRow: View {
    let type: SimDeviceTypeSummary
    let isNew: Bool
    let supported: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: type.family.librarySymbol)
                .frame(width: 18)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(type.name)
                    .lineLimit(1)
                Text(supported ? type.modelIdentifier : String(localized: "런타임 필요"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if isNew { NewBadge() }
        }
        .opacity(supported ? 1 : 0.55)
        .padding(.vertical, 1)
    }
}

private struct NewDeviceDetail: View {
    @EnvironmentObject var model: DeviceLibraryModel
    let type: SimDeviceTypeSummary

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: type.family.librarySymbol)
                            .font(.system(size: 30, weight: .regular))
                            .foregroundStyle(.tint)
                            .frame(width: 52, height: 52)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.tint.opacity(0.12)))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(type.name).font(.title3.weight(.semibold))
                                if model.newTypeIDs.contains(type.identifier) { NewBadge() }
                            }
                            Text(subtitle)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("새 기기") {
                    TextField("이름", text: Binding(get: { model.deviceName },
                                                  set: { model.deviceName = $0; model.nameChangedByUser() }))
                    if model.runtimesForSelectedType.isEmpty {
                        LabeledContent("런타임") {
                            HStack {
                                Text("설치된 런타임이 이 기기를 지원하지 않습니다")
                                    .foregroundStyle(.secondary)
                                Button("런타임 받기…") { model.tab = .runtime; model.loadDownloadable() }
                            }
                        }
                    } else {
                        Picker("런타임", selection: $model.selectedRuntimeID) {
                            ForEach(model.runtimesForSelectedType) { runtime in
                                Text("\(runtime.name) (\(runtime.build))").tag(Optional(runtime.identifier))
                            }
                        }
                    }
                    Toggle("만든 뒤 바로 켜기", isOn: $model.bootAfterCreate)
                }

                Section {
                    FeatureChips(features: type.features)
                        .padding(.vertical, 2)
                } header: {
                    Text("조작")
                } footer: {
                    Text(type.knownFamily
                         ? "기기 카탈로그로 정한 조작입니다. 새 기기도 카탈로그를 고치지 않고 바로 쓸 수 있습니다."
                         : "카탈로그에 없는 기기군이라 기본 조작(터치·키보드)만 씁니다. 기기 카탈로그를 업데이트하면 늘어납니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack(spacing: 10) {
                if let message = model.lastError {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else if let message = model.createdMessage {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .lineLimit(2)
                }
                Spacer()
                if model.isCreating { ProgressView().controlSize(.small) }
                Button("기기 만들기") { model.create() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canCreate)
            }
            .font(.callout)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var subtitle: String {
        var parts = [type.family.label]
        if !type.modelIdentifier.isEmpty { parts.append(type.modelIdentifier) }
        if !type.minRuntimeVersion.isEmpty { parts.append(String(localized: "\(type.minRuntimeVersion) 이상")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 런타임

private struct RuntimePane: View {
    @EnvironmentObject var model: DeviceLibraryModel

    var body: some View {
        Form {
            if let job = model.job {
                Section("진행 중") {
                    JobRow(job: job)
                }
            }

            Section("설치된 런타임") {
                if model.runtimes.isEmpty, model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                }
                ForEach(model.runtimes) { runtime in
                    HStack(spacing: 10) {
                        Image(systemName: runtime.platform?.symbol ?? "questionmark")
                            .frame(width: 20)
                            .foregroundStyle(.secondary)
                        Text(runtime.name)
                        Text(runtime.build)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        if runtime.isAvailable {
                            Text("기기 종류 \(runtime.supportedDeviceTypes.count)개")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            Label("쓸 수 없음", systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            Section {
                if model.isLoadingDownloadable {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Apple 목록을 읽는 중").foregroundStyle(.secondary)
                    }
                } else if let error = model.downloadableError {
                    HStack {
                        Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary)
                        Spacer()
                        Button("다시 시도") { model.loadDownloadable(force: true) }
                    }
                } else {
                    ForEach(model.visibleDownloadable) { runtime in
                        DownloadRow(runtime: runtime)
                    }
                }
            } header: {
                HStack {
                    Text("내려받을 수 있는 런타임")
                    Spacer()
                    Picker("플랫폼", selection: $model.platformFilter) {
                        Text("모든 플랫폼").tag(SimPlatform?.none)
                        ForEach(SimPlatform.allCases) { p in Text(p.rawValue).tag(Optional(p)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Toggle("베타", isOn: $model.includeBeta)
                        .toggleStyle(.checkbox)
                }
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text("런타임은 수 GB입니다. 설치가 끝나면 새 기기 종류가 바로 목록에 나타납니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("디스크 이미지 추가…") { model.addDiskImage() }
                        .disabled(model.isJobRunning)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.loadDownloadable() }
    }
}

private struct DownloadRow: View {
    @EnvironmentObject var model: DeviceLibraryModel
    let runtime: DownloadableRuntime

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: runtime.platform.symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            Text(runtime.name)
            if runtime.isBeta {
                Text("베타")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .foregroundStyle(.orange)
                    .background(Capsule().strokeBorder(.orange.opacity(0.6)))
            }
            Text(runtime.build)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Text(runtime.sizeLabel)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            if runtime.isInstalled {
                Label("설치됨", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.callout)
                    .foregroundStyle(.green)
            } else {
                Button("받기") { model.pendingDownload = runtime }
                    .disabled(model.isJobRunning)
            }
        }
    }
}

private struct JobRow: View {
    @EnvironmentObject var model: DeviceLibraryModel
    let job: DeviceLibraryModel.JobState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(job.title).font(.headline)
                Spacer()
                if job.running, let fraction = job.fraction {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if job.running {
                    Button("취소", role: .cancel) { model.cancelJob() }
                } else {
                    Button("닫기") { model.dismissJob() }
                }
            }
            if job.running {
                if let fraction = job.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            Label(job.message, systemImage: job.running ? "arrow.down.circle" : (job.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill"))
                .font(.callout)
                .foregroundStyle(job.running ? Color.secondary : (job.succeeded ? Color.green : Color.red))
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 카탈로그

private struct CatalogPane: View {
    /// The notes of the built-in catalog in the language of the app. The catalog itself has one language.
    private static let builtInNotes = [
        "바깥·안쪽 화면 두 개와 힌지가 있는 접는 iPhone. 힌지를 움직이면 켜진 화면을 따라 미러링한다.":
            String(localized: "바깥·안쪽 화면 두 개와 힌지가 있는 접는 iPhone. 힌지를 움직이면 켜진 화면을 따라 미러링한다."),
        "왼쪽 주황색 동작 버튼이 있는 모델.": String(localized: "왼쪽 주황색 동작 버튼이 있는 모델."),
    ]
    @EnvironmentObject var model: DeviceLibraryModel

    var body: some View {
        let status = model.catalogStatus
        Form {
            Section {
                LabeledContent("출처", value: status.source.label)
                LabeledContent("버전") {
                    Text("\(status.revision)") + Text(status.source == .downloaded ? "  (앱 기본값 \(status.builtinRevision))" : "")
                        .foregroundStyle(.secondary)
                }
                if let updated = status.updated { LabeledContent("고친 날", value: updated) }
                LabeledContent("프로필", value: String(localized: "\(status.profileCount)개"))
                LabeledContent("마지막 확인") {
                    if let checked = status.lastChecked {
                        Text(checked, format: .relative(presentation: .named))
                    } else {
                        Text("아직 없음").foregroundStyle(.secondary)
                    }
                }
                LabeledContent("원격 주소") {
                    Text(status.remoteURL.absoluteString)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("지금 쓰는 카탈로그")
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    if let message = model.catalogMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("기기군·기기 종류별 조작(크라운, 버튼 HID, 리모컨, 힌지)을 정합니다. 앱을 다시 켜지 않아도 곧바로 적용됩니다.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.isUpdatingCatalog { ProgressView().controlSize(.small) }
                    Button("기본값으로") { model.resetCatalog() }
                        .disabled(status.source == .builtin)
                    Button("지금 확인") { model.updateCatalog() }
                        .disabled(model.isUpdatingCatalog)
                }
            }

            Section("기기 종류별 프로필") {
                ForEach(model.catalogProfiles, id: \.id) { profile in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(profile.label ?? profile.id)
                            Spacer()
                            Text(profile.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        if let note = profile.note {
                            Text(Self.builtInNotes[note] ?? note).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .formStyle(.grouped)
    }
}
