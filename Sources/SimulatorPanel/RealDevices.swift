import GestureKit
import SwiftUI

/// 에이전트가 쓰는 실기기. 사람은 메뉴에서 보고, 쓰임을 끊거나 다시 허용한다. 앱이 먼저 묻거나 알리지 않는다.
@MainActor
package final class RealDevicesModel: ObservableObject {
    @Published package private(set) var uses: [PhysicalUse] = []
    /// 끊는 일은 나가고 있는 입력을 기다린다. 그동안 단추를 끈다.
    @Published package private(set) var acting: Set<PhysicalUse.ID> = []
    /// 저장하지 못해 다시 허용하지 못한 기기.
    @Published package private(set) var refused: Set<PhysicalUse.ID> = []

    /// 앱의 서버가 뜨기 전에는 없다.
    private let host: () -> PhysicalDeviceHost?
    private var asked: Set<PhysicalUse.ID> = []
    /// 읽기는 차례로 끝나야 나중 것이 남는다.
    private static let reads = DispatchQueue(label: "gesturehub.real-devices", qos: .utility)

    package init(host: @escaping () -> PhysicalDeviceHost?) { self.host = host }

    package func refresh() { Task { await update() } }

    package func update() async {
        guard let host = host() else { return }
        let next = await Self.run(on: Self.reads) { host.uses() }
        if next != uses { uses = next }
        let unknown = next.filter { $0.name == nil && !asked.contains($0.id) }.map(\.id)
        guard !unknown.isEmpty else { return }
        // 파일에는 이름이 없다. 한 번만 읽고, 읽지 못하면 UUID를 보인다.
        asked.formUnion(unknown)
        await Self.run(on: .global(qos: .utility)) { host.readNames() }
        await update()
    }

    package func stop(_ use: PhysicalUse) async {
        // 저장하지 못한 것은 다음 읽기가 `isUnsaved`로 보인다.
        await act(on: use) { try? $0.stop(use) }
    }

    package func allowAgain(_ use: PhysicalUse) async {
        let done = await act(on: use) { host in (try? host.allowAgain(use)) != nil }
        if done == false { refused.insert(use.id) } else { refused.remove(use.id) }
    }

    @discardableResult
    private func act<T: Sendable>(on use: PhysicalUse, _ work: @escaping @Sendable (PhysicalDeviceHost) -> T) async -> T? {
        guard let host = host(), acting.insert(use.id).inserted else { return nil }
        defer { acting.remove(use.id) }
        let result = await Self.run(on: .global(qos: .userInitiated)) { work(host) }
        await update()
        return result
    }

    private static func run<T: Sendable>(on queue: DispatchQueue, _ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { next in queue.async { next.resume(returning: work()) } }
    }
}

/// 기기마다 메뉴 하나. 시뮬레이터 임대와 같은 말과 모양을 쓴다.
/// 메뉴 항목은 `accessibilityLabel`을 버리므로, VoiceOver가 읽을 기기 이름을 제목에 쓴다.
package struct RealDeviceMenus: View {
    @ObservedObject var model: RealDevicesModel
    /// 시뮬레이터와 한 구역에 있으면 이름 앞에 실기기라고 쓴다.
    var isMixed: Bool

    package init(model: RealDevicesModel, isMixed: Bool = false) { (self.model, self.isMixed) = (model, isMixed) }

    package var body: some View {
        let names = Self.names(model.uses)
        ForEach(model.uses) { use in
            let name = names[use.id] ?? use.id
            let title = isMixed ? String(localized: "실기기 \(name)") : name
            if use.isRevoked {
                Menu("\(title) · 사용 중지됨") { revoked(use, name) }
            } else {
                Menu("\(title) · \(Self.holders(use))") { used(use, name) }
            }
        }
    }

    @ViewBuilder private func used(_ use: PhysicalUse, _ name: String) -> some View {
        ForEach(Array(use.agents.enumerated()), id: \.offset) { index, agent in
            if index > 0 { Divider() }
            // 숫자로 넣으면 천 단위 쉼표가 붙는다.
            Text("점유: \(agent.label) · PID \(String(agent.pid))")
            if let purpose = agent.purpose { Text("작업: \(purpose)") }
            Text("남은 시간: \(Self.time(agent.secondsLeft))")
        }
        if use.agents.isEmpty, let seconds = use.runnerSecondsLeft {
            Text("다음 작업을 기다리는 XCTest 실행기")
            Text("남은 시간: \(Self.time(seconds))")
        }
        Divider()
        Button("\(name) 사용 중지", role: .destructive) { Task { await model.stop(use) } }
            .disabled(model.acting.contains(use.id))
    }

    @ViewBuilder private func revoked(_ use: PhysicalUse, _ name: String) -> some View {
        Text("에이전트가 이 기기를 쓸 수 없습니다")
        if use.isUnsaved { Text("저장하지 못함: 앱을 다시 열면 중지가 풀립니다") }
        if model.refused.contains(use.id) { Text("저장하지 못해 다시 허용하지 않았습니다") }
        Divider()
        Button("\(name) 다시 허용") { Task { await model.allowAgain(use) } }
            .disabled(model.acting.contains(use.id))
    }

    /// 이름이 같거나 없는 기기만 식별자의 끝을 붙여 가른다. 대개 하드웨어가 다르고, UUID나 하드웨어 하나가 같은 때도 있다.
    package static func names(_ uses: [PhysicalUse]) -> [PhysicalUse.ID: String] {
        func shown(_ use: PhysicalUse) -> String {
            let name = use.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? use.device.uuidString : name
        }
        var names: [PhysicalUse.ID: String] = [:]
        for (name, same) in Dictionary(grouping: uses, by: shown) {
            let ends: [(PhysicalUse) -> String] = [{ String(($0.hardwareUDID ?? $0.device.uuidString).suffix(4)) },
                                                   { String($0.device.uuidString.suffix(4)) }, \.id]
            let end = ends.first { Set(same.map($0)).count == same.count } ?? \.id
            for use in same { names[use.id] = same.count == 1 ? name : "\(name) (\(end(use)))" }
        }
        // 덧붙인 이름이 다른 기기의 진짜 이름과 같을 수 있다. 전체 식별자는 늘 다르다.
        guard Set(names.values).count < uses.count else { return names }
        return Dictionary(uniqueKeysWithValues: uses.map { ($0.id, "\(shown($0)) (\($0.id))") })
    }

    package static func holders(_ use: PhysicalUse) -> String {
        use.agents.isEmpty ? String(localized: "실행기 대기") : use.agents.map(\.label).formatted(.list(type: .and))
    }

    /// 며칠이 될 수 있으므로 초나 분만으로 쓰지 않는다. 마지막 1분은 초로 쓴다.
    package static func time(_ seconds: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.days, .hours, .minutes]
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: .wide, maximumUnitCount: 2,
                                                          fractionalPart: .hide(rounded: .down)).locale(locale))
    }
}
