import SwiftUI
import GestureKit

// 다른 에이전트와 함께 쓰기(넘김 요청 배너)와 부팅 한도 안내.
// 배너는 캔버스 위에 떠 있는 크롬이라 유리 재질을 쓰고, 목록 행 안에는 재질을 쓰지 않는다.

/// 사람이 쥔 기기를 다른 에이전트가 달라고 할 때 띄우는 비모달 배너. 지금 넘기기와 사유를 적어 거절하기를 바로 고를 수 있다.
struct IncomingHandoffBanner: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let notice: HandoffNotice
    @State private var declining = false
    @State private var reason = ""
    @FocusState private var reasonFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(requester)이(가) 이 기기를 요청합니다").font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                .layoutPriority(1)
                if !declining {
                    Button("양보") { model.yieldHandoff() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .disabled(model.isActing)
                        .help("사람 임대를 풀고 요청한 에이전트에게 알립니다")
                    Button("거절…") {
                        declining = true
                        reasonFocused = true
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .help("사유를 적어 거절합니다. 기기는 계속 쓸 수 있습니다")
                }
            }
            if declining {
                HStack(spacing: 8) {
                    TextField("거절 사유(예: 테스트 녹화 중, 5분 뒤 넘김)", text: $reason)
                        .textFieldStyle(.roundedBorder)
                        .focused($reasonFocused)
                        .onSubmit(sendDecline)
                        .frame(minWidth: 220)
                        .accessibilityLabel(Text("거절 사유"))
                    Button("거절 보내기", action: sendDecline)
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                    Button("취소") { declining = false; reason = "" }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: declining)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("넘김 요청"))
    }

    private var requester: String { notice.counterpart?.label ?? String(localized: "에이전트") }

    private var detail: String {
        // 요청 메시지에 사유가 괄호로 붙어 온다. 시각은 고정폭 숫자로 짧게.
        let time = notice.at.formatted(date: .omitted, time: .shortened)
        return String(localized: "\(time) 요청 · 양보하면 이 기기의 직접 조작이 잠깁니다")
    }

    private func sendDecline() {
        model.declineHandoff(reason: reason)
        declining = false
        reason = ""
    }
}

/// 에이전트가 쓰는 기기에 양보를 요청하는 버튼과 사유 입력 팝오버.
struct HandoffRequestButton: View {
    @EnvironmentObject var model: AppModel
    @State private var showForm = false
    @State private var reason = ""

    var body: some View {
        Button(model.outgoingHandoff == nil ? "양보 요청" : "요청 보냄") { showForm = true }
            .buttonStyle(.glassProminent)
            .controlSize(.small)
            .disabled(model.outgoingHandoff != nil)
            .help("에이전트에게 기기를 풀어 달라고 요청합니다. 강제로 빼앗지 않습니다")
            .popover(isPresented: $showForm, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("양보 요청").font(.headline)
                    TextField("사유(선택)", text: $reason)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(send)
                        .accessibilityLabel(Text("양보 요청 사유"))
                    Text("에이전트가 풀어 주거나 사유를 적어 거절하면 이 배너에 표시됩니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("취소") { showForm = false }
                            .keyboardShortcut(.cancelAction)
                        Button("요청 보내기", action: send)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(16)
                .frame(width: 280)
            }
    }

    private func send() {
        model.requestHandoff(reason: reason)
        reason = ""
        showForm = false
    }
}

/// 부팅 한도에 걸렸을 때: 켜진 수와 한도, 기기마다 쓰는 쪽, 해결 방법(쓰지 않는 기기 끄기·한도 파일 열기·다시 시도).
struct BootBudgetSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let block: BootBudgetBlock

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(theme.danger)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("부팅 한도에 걸려 \(block.deviceName)을(를) 켜지 않았습니다")
                        .font(.headline)
                    HStack(spacing: 4) {
                        Text("켜진 기기")
                        Text("\(block.booted)/\(block.limit)대").monospacedDigit().fontWeight(.semibold)
                        Text("·")
                        Text(limitSource)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("켜져 있는 기기").font(.subheadline.weight(.semibold))
                if block.rows.isEmpty {
                    Text("켜진 기기를 찾지 못했습니다. 목록을 새로 고친 뒤 다시 시도하세요.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(block.rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                            Text(row.owners.isEmpty ? String(localized: "쓰는 곳 없음") : row.owners.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        if row.isIdle {
                            Button("종료") { model.shutdownForBudget(udid: row.udid) }
                                .controlSize(.small)
                                .disabled(model.isRunning)
                                .help("쓰는 곳이 없는 기기를 끕니다. 기기와 데이터는 그대로 남습니다")
                        } else {
                            Text("사용 중").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Divider()
                }
            }

            Text("쓰지 않는 기기를 끄거나, 에이전트에게 기기를 풀어 달라고 한 뒤 다시 시도하세요. 한도는 coordination/budget.json의 ceilingOverride로 바꿀 수 있습니다.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("budget.json 위치 보기") {
                    let url = block.policyURL
                    let target = FileManager.default.fileExists(atPath: url.path) ? url : url.deletingLastPathComponent()
                    NSWorkspace.shared.activateFileViewerSelecting([target])
                }
                Spacer()
                Button("닫기") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("다시 시도") {
                    guard let device = model.devices.first(where: { $0.udid == block.deviceUDID }) else { dismiss(); return }
                    dismiss()
                    model.boot(device)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isRunning)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var limitSource: String {
        if block.automatic {
            if let disk = block.freeDiskGiB {
                return String(localized: "RAM \(block.memoryGiB)GiB·남은 디스크 \(disk)GiB로 정한 한도")
            }
            return String(localized: "RAM \(block.memoryGiB)GiB로 정한 한도")
        }
        return String(localized: "budget.json으로 정한 한도")
    }
}

/// 기기 탭의 예산 요약: 켜진 수/한도, 유휴 종료 설정, 최근 종료 기록.
struct BudgetSection: View {
    @ObservedObject var budget: SimulatorBudgetMonitor

    var body: some View {
        Section {
            if let status = budget.status {
                LabeledContent("켜진 기기") {
                    Text("\(status.totalBooted)/\(status.ceiling)대").monospacedDigit()
                }
                LabeledContent("유휴 종료") {
                    if let seconds = status.idleShutdownSeconds {
                        Text("\(Int(seconds / 60))분 넘게 쓰지 않으면 종료").monospacedDigit()
                    } else {
                        Text("꺼짐").foregroundStyle(.secondary)
                    }
                }
                if let skip = status.skipReason {
                    Label(skip, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(budget.events, id: \.self) { event in
                    Text(event).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else {
                Text("예산을 읽는 중…").foregroundStyle(.secondary)
            }
        } header: {
            Text("시뮬레이터 예산")
        } footer: {
            Text("유휴 종료는 coordination/budget.json에 idleShutdownSeconds가 있을 때만 켜집니다. Previews·보호·임대 중·다른 도구가 쓰는 기기와 지금 보고 있는 기기는 끄지 않습니다.")
        }
    }
}

/// 현재 선택한 기기에 줄 서 있는 다음 에이전트 대기열 요약 배지.
struct QueueWaitersBadge: View {
    @Environment(\.theme) private var theme
    let waiters: [LeaseQueueEntry]

    var body: some View {
        if let first = waiters.first {
            HStack(spacing: 7) {
                Image(systemName: "clock.badge.questionmark")
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                Text("대기 \(waiters.count)명 · 1순위: \(first.label)")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: .capsule)
            .help(tooltip)
        }
    }

    private var tooltip: String {
        waiters.map { entry in
            let purpose = entry.purpose.map { " (\($0))" } ?? ""
            return "#\(entry.position) \(entry.label) · PID \(entry.pid)\(purpose)"
        }.joined(separator: "\n")
    }
}
