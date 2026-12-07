import SwiftUI
import GestureKit

// 접근성 검사의 "동작" 쪽. 모두 사람 임대를 잡은 뒤(claimInput) 실행 큐(perform)에서 돌고,
// GestureKit의 verified API가 실행 직전에 앞 앱·대상·위치·보호 여부를 다시 확인한다. 끝나면 트리를 다시 읽는다(읽기만).

/// 백그라운드 작업 결과를 메인으로 옮기는 상자.
private final class AXActResult: @unchecked Sendable {
    var message: String?
    var error: String?
    var edit: SimulatorAXTextEdit?
}

extension AppModel {
    /// 선택한 요소의 보이는 가운데를 탭한다(실제 터치).
    func axTapSelected() {
        guard let target = ax.selected, let runner, let controller else { return }
        if let refusal = ax.tapRefusal(for: target) { ax.outcome = AXOutcome(text: refusal, isError: true); return }
        let pid = ax.inspection?.frontmostPID
        axAct(String(localized: "선택한 위치 탭")) { result in
            let fresh = try controller.axTapVerified(target, expectedPID: pid, runner: runner)
            result.message = String(localized: "[\(fresh.index)] 위치를 탭했습니다")
        }
    }

    /// 선택한 요소에 AX 동작을 보낸다(터치 없음). 요소가 그 동작을 알릴 때만.
    func axPerformSelected(_ action: SimulatorAXAction) {
        guard let target = ax.selected, let controller else { return }
        guard target.actions.contains(action.axName) else {
            ax.outcome = AXOutcome(text: String(localized: "이 요소는 \(action.axName) 동작을 알리지 않습니다"), isError: true)
            return
        }
        let pid = ax.inspection?.frontmostPID
        axAct(String(localized: "AX \(action.title)")) { result in
            let fresh = try controller.axPerformVerified(target, action: action, expectedPID: pid)
            result.message = String(localized: "[\(fresh.index)]에 \(action.axName)을(를) 보냈습니다")
        }
    }

    /// 초안을 선택한 입력란에 넣는다. 보호·보안 입력란은 거절한다.
    func axApplyDraft() {
        guard let target = ax.selected, let inspection = ax.inspection, let runner, let controller else { return }
        if let refusal = inspection.editRefusal(for: target) { ax.outcome = AXOutcome(text: refusal, isError: true); return }
        let before = target.value, newValue = ax.draft
        guard newValue != before else { return }
        let pid = inspection.frontmostPID
        axAct(String(localized: "문자열 적용")) { result in
            let edit = try controller.axReplaceText(target, expectedPID: pid, expectedValue: before, newValue: newValue, runner: runner)
            result.edit = edit
            switch edit.outcome {
            case .applied: result.message = String(localized: "[\(edit.target.index)] 값을 바꿨습니다")
            case .noChange: result.message = String(localized: "값이 같아 보내지 않았습니다")
            case .mismatch:
                result.error = String(localized: "입력은 보냈지만 다시 읽은 값이 다릅니다. 복원할 수 없습니다")
            }
        }
    }

    /// 마지막 편집을 되돌린다. 현재 값이 마지막 적용값과 같을 때만(실행 직전에 다시 확인한다).
    func axRestoreLastEdit() {
        guard ax.canRestore, let edit = ax.lastEdit, let current = ax.selected, let runner, let controller else { return }
        let pid = ax.inspection?.frontmostPID
        axAct(String(localized: "복원")) { result in
            let restored = try controller.axReplaceText(current, expectedPID: pid, expectedValue: edit.after, newValue: edit.before, runner: runner)
            guard restored.outcome != .mismatch else {
                result.error = String(localized: "복원 입력은 보냈지만 다시 읽은 값이 원래 값과 다릅니다")
                return
            }
            result.message = String(localized: "[\(restored.target.index)] 값을 되돌렸습니다")
        }
    }

    /// 사람 임대를 잡고(에이전트가 쓰면 거절) 실행 큐에서 돌린 뒤, 결과를 남기고 트리를 다시 읽는다.
    private func axAct(_ title: String, _ work: @escaping @Sendable (AXActResult) throws -> Void) {
        guard !isRunning, ax.busy == nil, claimInput() else { return }
        let result = AXActResult()
        let wasEdit = title == String(localized: "문자열 적용"), wasRestore = title == String(localized: "복원")
        ax.busy = title
        ax.outcome = nil
        perform(title, claim: false, {
            do { try work(result) } catch {
                result.error = error.localizedDescription
                throw error
            }
        }, completion: { [weak self] in
            guard let self else { return }
            self.ax.busy = nil
            if let error = result.error {
                self.ax.outcome = AXOutcome(text: error, isError: true)
            } else if let message = result.message {
                self.ax.outcome = AXOutcome(text: message, isError: false)
                self.append(message)
            }
            if wasEdit, let edit = result.edit { self.ax.lastEdit = edit.outcome == .applied ? edit : nil }
            if wasRestore, result.error == nil { self.ax.lastEdit = nil }
            // 화면이 바뀌었을 수 있으니 다시 읽는다(읽기만 한다).
            self.ax.refresh(controller: self.controller)
        })
    }
}
