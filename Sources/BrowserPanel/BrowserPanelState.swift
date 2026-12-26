package import BrowserKit
import Foundation

/// 창 하나가 보여 주는 것. 창 제목, 창 복원, 메뉴가 이 값을 쓴다.
package enum BrowserPlace: Hashable, Sendable {
    case session(BrowserSession.ID)
    /// 사람이 쓰는 브라우저의 탭 목록.
    case ownBrowser

    /// 창 값은 글자다: `chromium/이름`, `webkit/이름`, `own`.
    package init?(_ value: String) {
        if value == "own" {
            self = .ownBrowser
            return
        }
        guard let id = BrowserSession.ID(value) else { return nil }
        self = .session(id)
    }

    package var value: String {
        switch self {
        case .ownBrowser: "own"
        case .session(let id): id.value
        }
    }
}

/// 브라우저 영역이 띄운 세션 하나.
package struct BrowserSession: Equatable, Identifiable, Sendable {
    package enum Backend: String, Sendable {
        case chromium, webkit

        /// 대기열에서 이 백엔드의 세션을 가리키는 이름의 앞부분.
        var resource: String {
            switch self {
            case .chromium: "browser:automated_chrome/"
            case .webkit: "browser:backend/webkit/"
            }
        }
    }

    package struct Key: Hashable, Sendable {
        package let backend: Backend
        package let name: String

        package init(backend: Backend, name: String) {
            self.backend = backend
            self.name = name
        }

        init?(_ value: String) {
            let parts = value.split(separator: "/", maxSplits: 1)
            guard parts.count == 2, let kind = Backend(rawValue: String(parts[0])) else { return nil }
            self.init(backend: kind, name: String(parts[1]))
        }

        package var value: String { "\(backend.rawValue)/\(name)" }
    }

    package enum Controller: Equatable, Sendable {
        /// 지금 차례를 쥔 에이전트.
        case agent(String)
        case person(String)
        /// 사람의 도움을 청했다. 차례를 쥔 에이전트가 있으면 그 이름이다.
        case awaitsPerson(agent: String?)
        case nobody

        var isHeld: Bool { self != .nobody && self != .awaitsPerson(agent: nil) }
    }

    package let id: Key
    /// 화면 표시 방식과 프로필. 백엔드가 준 말 그대로다.
    package let detail: String
    package let controller: Controller
    /// 차례를 기다리는 호출들. 순서대로다.
    package let waiters: [String]

    package init(id: Key, detail: String, controller: Controller, waiters: [String] = []) {
        self.id = id
        self.detail = detail
        self.controller = controller
        self.waiters = waiters
    }

    /// 앱의 창이 사람을 대신해 쓰는 이름.
    package static let person = "GestureHub"
}

/// 세션 목록에 없는 자원의 점유와 대기: 사람의 브라우저와 아직 열리지 않은 세션.
package struct BrowserUse: Equatable, Identifiable, Sendable {
    package let id: String
    package let holder: String?
    package let waiters: [String]

    package init(id: String, holder: String?, waiters: [String]) {
        self.id = id
        self.holder = holder
        self.waiters = waiters
    }
}

package struct BrowserAgent: Equatable, Sendable {
    package let label: String
    package let pid: Int32

    package init(label: String, pid: Int32) {
        self.label = label
        self.pid = pid
    }
}

/// 브라우저 영역의 한 순간. 창과 메뉴가 같은 값을 읽는다.
package struct BrowserPanelState: Equatable, Sendable {
    package var agents: [BrowserAgent] = []
    package var sessions: [BrowserSession] = []
    package var uses: [BrowserUse] = []

    package init() {}

    package init(
        agents: [SessionIdentity], rows: [BackendSessionRow], holders: [String: String], queues: [String: [String]]
    ) {
        self.agents = agents.sorted { $0.pid < $1.pid }.map { BrowserAgent(label: Self.oneLine($0.label), pid: $0.pid) }
        var listed: Set<String> = []
        sessions = rows.compactMap { row in
            guard let backend = BrowserSession.Backend(rawValue: row.backend) else { return nil }
            let resource = backend.resource + row.session
            listed.insert(resource)
            let controller: BrowserSession.Controller =
                if let person = row.person {
                    .person(person)
                } else if row.asksForPerson {
                    .awaitsPerson(agent: holders[resource].map(Self.oneLine))
                } else if let agent = holders[resource] {
                    .agent(Self.oneLine(agent))
                } else {
                    .nobody
                }
            return BrowserSession(
                id: .init(backend: backend, name: row.session), detail: row.detail, controller: controller,
                waiters: (queues[resource] ?? []).map(Self.oneLine))
        }
        uses = Set(holders.keys).union(queues.keys).subtracting(listed).sorted().map { resource in
            BrowserUse(
                id: resource.hasPrefix("browser:") ? String(resource.dropFirst("browser:".count)) : resource,
                holder: holders[resource].map(Self.oneLine), waiters: (queues[resource] ?? []).map(Self.oneLine))
        }
    }

    package var waiterCount: Int {
        sessions.reduce(0) { $0 + $1.waiters.count } + uses.reduce(0) { $0 + $1.waiters.count }
    }

    /// 에이전트나 사람이 쥔 자원의 수.
    package var heldCount: Int { sessions.count { $0.controller.isHeld } + uses.count { $0.holder != nil } }

    /// 사람이 쥔 세션 가운데 `held`는 이 앱의 창이 쥐었다.
    mutating func name(_ held: Set<BrowserSession.ID>) {
        sessions = sessions.map { session in
            guard held.contains(session.id), case .person = session.controller else { return session }
            return BrowserSession(
                id: session.id, detail: session.detail, controller: .person(BrowserSession.person),
                waiters: session.waiters)
        }
    }

    package func session(_ id: BrowserSession.ID) -> BrowserSession? { sessions.first { $0.id == id } }

    /// 이름은 바깥에서 온다. 줄을 바꾸는 글자가 목록을 흩뜨리지 않게 한다.
    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .controlCharacters).joined(separator: " ")
    }
}

/// 사람의 브라우저에 열린 탭 하나.
package struct BrowserTab: Equatable, Identifiable, Sendable {
    package let id: String
    /// 그 창에서 지금 보이는 탭.
    package let isShown: Bool
    package let title: String
    package let address: String

    /// `browser` 도구의 탭 목록을 읽는다. 한 줄은 `창.탭[ *] 제목 — 주소`다.
    package static func list(_ text: String) -> [Self] {
        text.split(separator: "\n").compactMap { line in
            guard let match = line.wholeMatch(of: /(\d+\.\d+)( \*)? (.*) — (.*)/) else { return nil }
            return Self(
                id: String(match.1), isShown: match.2 != nil, title: String(match.3), address: String(match.4))
        }
    }

    package init(id: String, isShown: Bool, title: String, address: String) {
        self.id = id
        self.isShown = isShown
        self.title = title
        self.address = address
    }

    /// 주소 전체에는 비밀 값이 있을 수 있다. 목록에는 사이트만 보인다.
    package var site: String { URLComponents(string: address)?.host ?? address }
}
