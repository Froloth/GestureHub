import BrowserKit
import Combine
import Foundation

/// 고른 브라우저의 탭 목록과 그 일의 상태. 한 번에 한 가지 일만 하고, 브라우저를 바꾸면 앞의 일의 결과를 버린다.
@MainActor
final class OwnBrowserTabs: ObservableObject {
    typealias Read = @MainActor (OwnBrowser) async throws -> [BrowserTab]
    typealias Select = @MainActor (OwnBrowser, BrowserTab) async throws -> Void
    typealias Activate = @MainActor (OwnBrowser) -> Void

    @Published private(set) var tabs: [BrowserTab]?
    @Published var problem: OwnBrowserProblem?
    @Published private(set) var isLoading = false
    @Published var chosen: OwnBrowser? {
        didSet { if chosen != oldValue { forget() } }
    }

    private let read: Read
    private let select: Select
    private let activate: Activate
    private(set) var task: Task<Void, Never>?

    init(read: @escaping Read = { try await $0.tabs() }, select: @escaping Select = { try await $0.select($1) },
         activate: @escaping Activate = { $0.activate() }) {
        self.read = read
        self.select = select
        self.activate = activate
    }

    func load() {
        run { [read] in (try await read($0), nil) }
    }

    /// 탭 번호는 창의 순서다. 탭을 고르면 창의 순서가 바뀌므로 목록을 다시 읽는다.
    func show(_ tab: BrowserTab) {
        run { [read, select, activate] browser in
            let now = try await read(browser)
            guard now.contains(where: { $0.id == tab.id && $0.address == tab.address }) else {
                let text = String(localized: "탭의 자리가 바뀌어 목록을 새로 읽었습니다. 다시 고르세요.")
                return (now, OwnBrowserProblem(text: text))
            }
            // 브라우저가 답하는 사이 다른 브라우저를 골랐으면 이 브라우저를 앞으로 꺼내지도, 다시 읽지도 않는다.
            try Task.checkCancellation()
            try await select(browser, tab)
            try Task.checkCancellation()
            activate(browser)
            return (try await read(browser), nil)
        }
    }

    /// 창이 닫혔다. 읽은 목록은 두고, 하던 일만 그만둔다.
    func stop() {
        task?.cancel()
        isLoading = false
    }

    private func run(_ work: @escaping @MainActor (OwnBrowser) async throws -> ([BrowserTab], OwnBrowserProblem?)) {
        guard let chosen, !isLoading else { return }
        isLoading = true
        problem = nil
        task = Task {
            let result: Result<([BrowserTab], OwnBrowserProblem?), any Error>
            do { result = .success(try await work(chosen)) } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            isLoading = false
            switch result {
            case .success(let (found, note)): (tabs, problem) = (found, note)
            case .failure(let error):
                problem = error as? OwnBrowserProblem ?? OwnBrowserProblem(text: BrowserPanelText.reason(error))
            }
        }
    }

    private func forget() {
        stop()
        (tabs, problem) = (nil, nil)
    }
}
