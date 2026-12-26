import AppKit

/// 앱이 끝나기 전에 창의 제어권이 돌아오기를 기다린다. 한 번만, 정해진 시간까지만 이어 간다.
@MainActor
final class ControlReturn {
    private var isDone = false
    private let then: @MainActor () -> Void

    /// `terminateLater`의 모달 루프에서는 메인 큐의 일이 돌지 않을 수 있다. 시한은 `HubTermination`처럼 런 루프로 온다.
    init(of work: Task<Void, Never>, limit: TimeInterval = 2, then: @escaping @MainActor () -> Void) {
        self.then = then
        let finish: @Sendable () -> Void = { [self] in
            RunLoop.main.perform(inModes: [.common, .modalPanel]) { MainActor.assumeIsolated { self.finish() } }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        Task.detached {
            await work.value
            finish()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: finish)
    }

    private func finish() {
        guard !isDone else { return }
        isDone = true
        then()
    }
}

/// 끝내기의 순서: 창의 제어권을 돌려준 다음 서버를 멈춘다. 끝내기를 거듭 청해도 돌려주는 일은 한 번이다.
@MainActor
final class QuitOrder {
    private enum Step { case first, returning, returned }
    private var step = Step.first

    func request(
        returning: () -> Task<Void, Never>?, limit: TimeInterval = 2,
        finish: @escaping @MainActor () -> NSApplication.TerminateReply, reply: @escaping @MainActor () -> Void
    ) -> NSApplication.TerminateReply {
        switch step {
        case .returning: return .terminateLater
        case .returned: return finish()
        case .first: break
        }
        guard let work = returning() else {
            step = .returned
            return finish()
        }
        step = .returning
        _ = ControlReturn(of: work, limit: limit) { [self] in
            step = .returned
            if finish() == .terminateNow { reply() }
        }
        return .terminateLater
    }
}
