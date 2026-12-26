import Foundation
import GestureKit

/// 앱 동작이 도는 동안 사람 임대를 붙잡는다. 그사이 다른 기기를 고르거나 창을 닫으면 놓는 일을 동작이 끝난 뒤로 미룬다.
/// 창보다 오래 살아야 하므로 모델이 아니라 앱이 하나 가진다.
@MainActor
package final class HumanLeaseHold {
    package static let shared = HumanLeaseHold(store: .shared)

    private let store: LeaseStore
    private var running: [String: Int] = [:]
    private var releaseLater: Set<String> = []
    private var timer: Timer?

    init(store: LeaseStore) { self.store = store }

    package func isRunning(_ token: String) -> Bool { running[token] != nil }

    /// 동작을 시작할 때마다 부른다. 돌려받은 토큰으로 end를 꼭 한 번 부른다.
    func begin(_ token: String?) {
        guard let token else { return }
        running[token, default: 0] += 1
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renew() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end(_ token: String?) {
        guard let token, let count = running[token] else { return }
        running[token] = count > 1 ? count - 1 : nil
        if running[token] == nil, releaseLater.remove(token) != nil { _ = try? store.release(token: token) }
        guard running.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }

    /// 도는 동작이 없으면 지금, 있으면 마지막 동작이 끝난 뒤에 푼다.
    func release(_ token: String) {
        if isRunning(token) { releaseLater.insert(token) } else { _ = try? store.release(token: token) }
    }

    /// 사람이 그 기기로 돌아왔다. 동작이 끝나도 임대를 풀지 않는다.
    func keep(_ token: String) { releaseLater.remove(token) }

    func renew() {
        for token in running.keys { _ = try? store.renew(token: token, ttl: 60) }
    }
}
