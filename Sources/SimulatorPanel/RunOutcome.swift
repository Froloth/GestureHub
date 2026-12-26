import GestureKit
import SwiftUI

/// 몽키 테스트나 검증이 끝난 모습. 도중에 멈춘 실행은 실패가 없어도 통과가 아니다.
enum RunOutcome: Equatable {
    case passed, failed, cutShort

    init(_ report: MonkeyReport) {
        self = report.crashed ? .failed : report.cutShort ? .cutShort : .passed
    }

    /// `asked`는 실행하려던 항목 수다. 첫 항목 전에 멈추면 결과가 비어 있다.
    init(_ results: some Collection<LabTestResult>, asked: Int) {
        if results.contains(where: { !$0.passed && !$0.cutShort }) {
            self = .failed
        } else if results.count < asked || results.contains(where: \.cutShort) {
            self = .cutShort
        } else {
            self = .passed
        }
    }

    var symbol: String {
        switch self {
        case .passed: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .cutShort: "stop.circle.fill"
        }
    }

    func tint(_ theme: AppTheme) -> Color {
        switch self {
        case .passed: theme.success
        case .failed: theme.danger
        case .cutShort: .orange
        }
    }

    static func monkeyTitle(_ report: MonkeyReport) -> String {
        switch Self(report) {
        case .passed: String(localized: "\(report.executed)번 동안 정상")
        case .failed: String(localized: "\(report.executed)번째 제스처 뒤 앱 종료")
        case .cutShort: String(localized: "\(report.executed)번 뒤에 중단됨")
        }
    }
}
