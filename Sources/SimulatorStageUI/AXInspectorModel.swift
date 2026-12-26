import SwiftUI
import GestureKit

// 접근성(AX) 검사 상태. 읽기(트리 새로 읽기·목록 선택·화면에서 선택)와 동작(탭·AX 동작·문자열 편집)을 나눈다.
// - 읽기는 기기를 조작하지 않는다. 임대도 잡지 않는다.

/// AX 트리 읽기 상태. 서로 배타적인 단계로 둔다(isLoading && error 같은 모순 상태를 만들지 않는다).
public enum AXTreeState: Equatable, Sendable {
    case idle
    case loading
    case loaded([SimulatorAXElement])
    case failed(String)
}

/// 마지막 동작 결과(목록 아래에 남긴다).
public struct AXOutcome: Equatable, Sendable {
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool) {
        self.text = text
        self.isError = isError
    }
}

@MainActor
public final class AXInspectorModel: ObservableObject {
    @Published public private(set) var state: AXTreeState = .idle
    /// 마지막으로 읽은 결과(앞 앱 pid, 보호 요소 포함).
    @Published public private(set) var inspection: SimulatorAXInspection?
    /// 읽은 뒤 화면을 직접 조작했거나 동작을 실행해 목록이 지금 화면과 다를 수 있다.
    @Published public private(set) var stale = false
    @Published public var selectedIndex: Int? {
        didSet {
            guard selectedIndex != oldValue else { return }
            draft = selected?.value ?? ""
        }
    }
    @Published public var filter = ""
    /// 화면에서 선택: 미러 클릭으로 요소를 고른다. 터치는 보내지 않는다. Esc로 끝낸다.
    @Published public var picking = false {
        didSet { if !picking { pickCandidates = [] } }
    }
    /// 화면에서 고른 지점을 덮는 요소들(깊은 요소부터).
    @Published public private(set) var pickCandidates: [Int] = []
    /// 미러 위 번호 상자.
    @Published public var showGuides = false
    /// 미러 위 격자.
    @Published public var showGrid = false
    /// 격자 간격(포인트).
    @Published public var gridStep: Double = 50
    /// 실행 중인 동작 이름.
    @Published public var busy: String?
    @Published public var outcome: AXOutcome?
    /// 문자열 편집 초안.
    @Published public var draft = ""
    /// 마지막 문자열 편집. 복원은 현재 값이 이 편집으로 넣은 값과 같을 때만 쓸 수 있다.
    @Published public var lastEdit: SimulatorAXTextEdit?

    private var generation = 0
    private let queue = DispatchQueue(label: "gesturestagekit.ax", qos: .userInitiated)

    public init() {}

    public var isLoading: Bool { if case .loading = state { return true } else { return false } }

    public var elements: [SimulatorAXElement] {
        if case .loaded(let list) = state { return list }
        return []
    }

    public var selected: SimulatorAXElement? {
        guard let selectedIndex else { return nil }
        return elements.first { $0.index == selectedIndex }
    }

    /// 거르기 글이 종류·이름·식별자·값 중 하나에 들어 있는 요소.
    public var filtered: [SimulatorAXElement] {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return elements }
        return elements.filter { e in
            [e.role, e.subrole, e.label, e.identifier, e.value].contains { !$0.isEmpty && $0.range(of: q, options: .caseInsensitive) != nil }
        }
    }

    /// 기기를 바꾸거나 연결이 끊기면 처음 상태로 돌린다.
    public func reset() {
        generation += 1
        state = .idle
        inspection = nil
        stale = false
        selectedIndex = nil
        picking = false
        busy = nil
        outcome = nil
        lastEdit = nil
        draft = ""
    }

    /// 트리를 새로 읽는다. 기기를 조작하지 않는다. 늦게 온 이전 결과는 버린다(세대 번호).
    public func refresh(controller: DeviceController?) {
        guard let controller else { state = .idle; return }
        generation += 1
        let token = generation
        let previous = selected
        state = .loading
        queue.async { [weak self] in
            let result = Result { try controller.axInspect() }
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                switch result {
                case .success(let inspection):
                    self.inspection = inspection
                    self.state = .loaded(inspection.snapshot.elements)
                    self.stale = false
                    // 고른 요소가 그대로 있으면 새 번호로 따라간다. 사라졌으면 선택을 푼다.
                    let kept = previous.flatMap { try? inspection.snapshot.resolve($0) }
                    if self.selectedIndex != kept?.index {
                        self.selectedIndex = kept?.index
                    } else {
                        // 같은 번호라도 값은 바뀌었을 수 있다.
                        self.draft = kept?.value ?? ""
                    }
                    self.pickCandidates = self.pickCandidates.filter { i in inspection.snapshot.elements.contains { $0.index == i } }
                case .failure(let error):
                    self.inspection = nil
                    self.state = .failed(error.localizedDescription)
                    self.selectedIndex = nil
                }
            }
        }
    }

    /// 화면에서 선택: 기기 화면 포인트를 덮는 요소를 고른다(터치 없음).
    public func pick(at point: CGPoint) {
        guard let inspection else { return }
        let hits = inspection.snapshot.hitCandidates(at: point)
        pickCandidates = hits.map(\.index)
        selectedIndex = hits.first?.index
    }

    public func markStale() {
        if case .loaded = state, !stale { stale = true }
    }

    /// 선택한 요소의 보이는 상태(색 말고 글로도 알린다).
    public func statusTags(for e: SimulatorAXElement) -> [String] {
        var tags: [String] = []
        if e.offScreen { tags.append(String(localized: "화면 밖")) } else if !e.inside { tags.append(String(localized: "일부만 보임")) }
        if inspection?.isProtected(e) == true { tags.append(String(localized: "보호")) }
        if e.enabled == false { tags.append(String(localized: "꺼짐")) }
        return tags
    }

    /// 선택한 위치 탭을 막는 이유. nil이면 탭할 수 있다.
    public func tapRefusal(for e: SimulatorAXElement) -> String? {
        if !e.isVisible { return String(localized: "화면에 보이지 않는 요소라 탭할 수 없습니다") }
        if !e.inside { return String(localized: "화면에 일부만 보이는 요소라 탭할 수 없습니다") }
        if e.enabled == false { return String(localized: "꺼진 요소라 탭할 수 없습니다") }
        return nil
    }

    /// 복원할 수 있는지: 마지막 편집 대상이 지금 고른 요소이고, 지금 값이 마지막 적용값 그대로일 때만.
    public var canRestore: Bool {
        guard let lastEdit, let selected, !stale else { return false }
        return lastEdit.canRestore(current: selected)
    }
}

public extension SimulatorAXAction {
    var title: String {
        switch self {
        case .press: return String(localized: "누르기")
        case .increment: return String(localized: "증가")
        case .decrement: return String(localized: "감소")
        case .escape: return String(localized: "취소")
        }
    }

    var symbol: String {
        switch self {
        case .press: return "hand.tap"
        case .increment: return "plus"
        case .decrement: return "minus"
        case .escape: return "escape"
        }
    }
}
