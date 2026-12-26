package import Foundation
import HubCore
package import MacControl

package struct MacSession: Equatable, Identifiable, Sendable {
    package enum Activity: Equatable, Sendable {
        case idle
        case running(tool: String, target: String, since: Date)
        case waiting(resource: MacPanelState.Resource, position: Int, since: Date)
    }

    package let id: String
    package let label: String
    package let pid: Int32
    package let activity: Activity

    package init(id: String, label: String, pid: Int32, activity: Activity) {
        self.id = id
        self.label = label
        self.pid = pid
        self.activity = activity
    }
}

/// 한 자원을 쥔 세션과 기다리는 세션들.
package struct MacOccupancy: Equatable, Identifiable, Sendable {
    package struct Party: Equatable, Sendable {
        package let session: String
        package let label: String
        package let pid: Int32
        package let since: Date

        package init(session: String, label: String, pid: Int32, since: Date) {
            self.session = session
            self.label = label
            self.pid = pid
            self.since = since
        }
    }

    package let resource: MacPanelState.Resource
    package let holder: Party?
    package let waiters: [Party]
    package var id: MacPanelState.Resource { resource }

    package init(resource: MacPanelState.Resource, holder: Party?, waiters: [Party] = []) {
        self.resource = resource
        self.holder = holder
        self.waiters = waiters
    }
}

/// Mac 영역의 한 순간. 조정자가 준 값만 담고, 창과 메뉴가 같은 값을 읽는다.
package struct MacPanelState: Equatable, Sendable {
    package enum Resource: Hashable, Sendable {
        case focus, approval, tutor
        case app(String), browser(String), device(String)

        init(_ resource: CoordinationResource) {
            self = switch resource {
            case .desktopFocus: .focus
            case .device("approval"): .approval
            case .device(let id): .device(id)
            case .app(let key): .app(key)
            case .browser: .browser(String(resource.reportKey.dropFirst("browser:".count)))
            case .tutor: .tutor
            }
        }
    }

    package struct Mode: Equatable, Identifiable, Sendable {
        package let name: String
        package let values: [String]
        package let value: String
        package var id: String { name }

        package init(name: String, values: [String], value: String) {
            self.name = name
            self.values = values
            self.value = value
        }
    }

    package var sessions: [MacSession] = []
    package var occupancy: [MacOccupancy] = []
    package var modes: [Mode] = []
    /// 앱 이름과 단계("메모 · 1/3").
    package var tutor: String?
    package var allowedApps: [String] = []

    package init() {}

    package init(_ snapshot: MacAreaSnapshot) {
        let queues = snapshot.coordination.queues
        let rows = snapshot.status["sessions"] as? [[String: Any]] ?? []
        // 두 목록은 같은 세션 배열에서 만들어져 순서가 같다. 시작 시각은 앞의 것에만 있다.
        sessions = zip(snapshot.sessions, rows).compactMap { live, row in
            guard let id = row["id"] as? String else { return nil }
            let waiting = queues.lazy.compactMap { resource, waiters in
                waiters.firstIndex { $0.sessionID == id }.map { (Resource(resource), $0 + 1, waiters[$0].enqueuedAt) }
            }.first
            let activity: MacSession.Activity = if let current = live.current {
                .running(tool: current.tool, target: current.target, since: current.started)
            } else if let (resource, position, since) = waiting {
                .waiting(resource: resource, position: position, since: since)
            } else {
                .idle
            }
            return MacSession(id: id, label: live.label, pid: live.pid, activity: activity)
        }
        let holders = snapshot.coordination.holders
        occupancy = Set(holders.keys).union(queues.keys).sorted { $0.key < $1.key }.map { resource in
            MacOccupancy(
                resource: Resource(resource),
                holder: holders[resource].map { holder in
                    .init(session: holder.sessionID, label: holder.label, pid: holder.pid, since: holder.acquiredAt)
                },
                waiters: (queues[resource] ?? []).map { waiter in
                    .init(session: waiter.sessionID, label: waiter.label, pid: waiter.pid, since: waiter.enqueuedAt)
                }
            )
        }
        modes = MacMenu.modeChoices.map { choice in
            Mode(name: choice.name, values: choice.values, value: snapshot.modes[choice.name] ?? choice.values[0])
        }
        tutor = (snapshot.status["tutor"] as? String).map { text in
            text.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
        }
    }

    /// 사람이 끝낼 수 있는 포커스의 주인: Mac 도구의 세션. 브라우저 호출의 차례는 그 호출과 함께 끝난다.
    package func releasableSession(of entry: MacOccupancy) -> String? {
        guard entry.resource == .focus, let holder = entry.holder?.session else { return nil }
        return sessions.contains { $0.id == holder } ? holder : nil
    }

    package var waiterCount: Int { occupancy.reduce(0) { $0 + $1.waiters.count } }

    /// 그림으로 보여 줄 앱. 사슬이 쥔 앱이 먼저고, 없으면 지금 도는 호출의 대상이다.
    package var target: String? {
        for entry in occupancy where entry.holder != nil {
            if case .app(let key) = entry.resource { return key }
        }
        for tool in ["act", "get_app_state"] {
            for session in sessions {
                if case .running(tool, let target, _) = session.activity, !target.isEmpty { return target }
            }
        }
        return nil
    }
}

/// 창과 메뉴에서 사람이 할 수 있는 일. 모두 조정자의 동작을 부른다.
package enum MacPanelAction: Equatable, Sendable {
    case releaseFocus(session: String)
    case showTutor
    case endTutor
    case setMode(name: String, value: String)
    case showPicture
    case revealAllowedApps
}
