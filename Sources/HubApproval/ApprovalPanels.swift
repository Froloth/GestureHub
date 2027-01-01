import AppKit
public import Foundation

/// How a panel ended. `notShown` means that it did not stay where the person can see it, so nobody answered.
public enum PanelAnswer: Equatable, Sendable {
    case button(Int), cancelled, notShown
}

/// Shows one question after the other. The main thread stays free, so other connections go on during a question.
@MainActor
public final class ApprovalPanels {
    public static let shared = ApprovalPanels()

    private struct Request {
        let id: UUID
        let panel: ApprovalPanel
        let isCancelled: () -> Bool
        let reply: (PanelAnswer) -> Void
    }

    private var requests: [Request] = []
    /// A test shows nothing.
    var show: (ApprovalPanel) -> Void = { $0.appear() }
    var announce: (ApprovalPanel) -> Void = { $0.announce() }
    var isShown: (ApprovalPanel) -> Bool = { $0.isVisible && $0.isOnActiveSpace }
    var uncover: (ApprovalPanel) -> Void = { $0.stepOutFromUnder() }
    private var look: (any DispatchSourceTimer)?
    private var missing = 0
    static let looks = 10
    var interval = 0.5

    init() {}

    /// `isCancelled` is asked when the panel comes on the screen, which can be long after this.
    public func enqueue(id: UUID, question: ApprovalQuestion, isCancelled: @escaping () -> Bool,
                        reply: @escaping (PanelAnswer) -> Void) {
        let panel = ApprovalPanel(question)
        panel.answer = { [weak self] in self?.finish(id, .button($0)) }
        requests.append(Request(id: id, panel: panel, isCancelled: isCancelled, reply: reply))
        if requests.count == 1 { present() }
    }

    public func cancel(_ id: UUID) { finish(id, .cancelled) }

    private func present() {
        guard let request = requests.first else {
            look?.cancel()
            look = nil
            return
        }
        if request.isCancelled() {
            cancel(request.id)
            return
        }
        missing = 0
        if look == nil { startLook() }
        show(request.panel)
        announce(request.panel)
    }

    private func startLook() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.check() } }
        timer.resume()
        look = timer
    }

    /// A request never waits without a panel that the person can see. The panel comes back, or the request ends.
    func check() {
        guard let request = requests.first else { return }
        guard !isShown(request.panel) else {
            missing = 0
            uncover(request.panel)
            return
        }
        missing += 1
        if missing > Self.looks { finish(request.id, .notShown) } else { show(request.panel) }
    }

    private func finish(_ id: UUID, _ answer: PanelAnswer) {
        guard let index = requests.firstIndex(where: { $0.id == id }) else { return }
        let request = requests.remove(at: index)
        request.panel.orderOut(nil)
        request.reply(answer)
        if index == 0 { present() }
    }
}
