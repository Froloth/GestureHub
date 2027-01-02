package import ABCore
internal import ABProtocol
internal import Foundation

/// What the status strip says about the gate.
package enum PortalGateLabel: Equatable, Sendable {
    case captcha
    case auth
    case otp
    case payment
    case cleared
    case page

    init(progress: GateProgress) {
        switch progress.liveGate?.kind {
        case .captcha: self = .captcha
        case .auth: self = .auth
        case .otp: self = .otp
        case .payment: self = .payment
        case nil: self = progress.gateCleared ? .cleared : .page
        }
    }

    package var title: String {
        switch self {
        case .captcha: "보안 확인 필요"
        case .auth: "로그인 필요"
        case .otp: "추가 인증 필요"
        case .payment: "결제 확인 필요"
        case .cleared: "인증 통과됨"
        case .page: "페이지 창"
        }
    }
}

/// Who controls the session, as a read of it says.
package enum PortalControl: Equatable, Sendable {
    case agent
    /// The agent asks for a person, in its own words when it gave any.
    case requested(String?)
    /// The owner of this portal.
    case holder
    case otherPerson

    init(_ control: ControlStatusResult) {
        self =
            switch control.state {
            case .agentControl: .agent
            case .handoffRequested: .requested(control.reasonText)
            case .humanControl: control.held == true ? .holder : .otherPerson
            }
    }
}

/// What a read of the session says to the window.
package struct PortalStatus: Equatable, Sendable {
    package var control = PortalControl.agent
    var label: PortalGateLabel
    /// The gate bounds seen now, in viewport CSS pixels. Nil without a gate.
    var region: ViewportRect?
    /// True when the page moved to another document or tab since the status before.
    var navigated = false
    /// The host of the active tab.
    var host: String
    /// The open JavaScript dialog. It says nothing while `isDialogKnown` is false: an answer of the person
    /// is still on its way, so what was read may be the dialog just answered.
    var dialog: PendingDialog?
    var isDialogKnown = true
}

extension PortalEnding {
    /// The session, its browser or the service ended. No later try finds it again.
    package var isSessionGone: Bool {
        guard case .failed(let error) = self else { return false }
        return [.sessionNotFound, .browserCrashed, .browserNotFound].contains(error.code)
    }

    package init(_ error: any Error) {
        self = switch error {
        case let known as ABError: .failed(known)
        case let usage as PortalUsageError: .failed(message: usage.message)
        default: .failed(message: error.localizedDescription)
        }
    }

    /// The refusal that the daemon gives to a second owner.
    package static var heldByAnother: Self { .failed(ControlLease.heldByAnother()) }

    /// The app quits or stopped: nobody closed the window, and nobody finished in it.
    package static let appEnded = Self.failed(
        ABError(
            .daemonUnreachable, "GestureHub ended the connection before the page window was done",
            hint: "read the page before you try again"))

    package static func failed(message: String) -> Self { .failed(ABError(.actionFailed, message)) }
}

/// Why the portal closes, and the exit status that says so.
package enum PortalEnding: Equatable, Sendable {
    /// The person closed the window.
    case closed
    /// The person pressed the hand-back button.
    case returned
    /// The gate the window was opened for is confirmed cleared.
    case gateCleared
    /// The lease went to someone else, or back to the agent, outside this window.
    case controlLost
    case parentExited
    case signal(Int32)
    case failed(ABError)

    package var exitCode: Int32 {
        switch self {
        case .closed, .returned, .gateCleared, .controlLost, .parentExited: ExitCode.success.rawValue
        case .signal(let number): 128 + number
        case .failed(let error): error.code.exitCode.rawValue
        }
    }

    /// The line for stderr: only a failure has one. The portal may share the terminal of the TUI that
    /// started it, so an ordinary end writes nothing.
    package var message: String? {
        guard case .failed(let error) = self else { return nil }
        return PortalText.describe(error)
    }

    /// The same for a window: without the word that marks an error in a terminal.
    package var reason: String? {
        guard case .failed(let error) = self else { return nil }
        return PortalText.reason(error)
    }
}

enum PortalText {
    static let appName = "BrowserHub"

    /// The host of a page URL, or an empty string for a URL without one (`about:blank`, a data URL).
    static func host(ofURL url: String) -> String {
        URLComponents(string: url)?.host ?? ""
    }

    static func windowTitle(host: String) -> String {
        host.isEmpty ? appName : "\(appName) · \(host)"
    }

    static func describe(_ error: ABError) -> String {
        "error: " + reason(error)
    }

    static func reason(_ error: ABError) -> String {
        error.message + (error.hint.map { " (\($0))" } ?? "")
    }
}

/// How long the frame loop waits before it reads the next frame.
///
/// About 30 frames a second while the person acts or the picture changes; slower once several reads in a
/// row brought the same frame and nothing is going on.
struct PortalFramePacer: Equatable, Sendable {
    static let activeInterval: Duration = .milliseconds(33)
    static let idleInterval: Duration = .milliseconds(180)
    /// Reads without a new frame before the loop slows down, so a page that changes now and then keeps its pace.
    static let unchangedReadsBeforeIdle = 3

    private(set) var unchangedReads = 0

    mutating func interval(frameAdvanced: Bool, isInteracting: Bool) -> Duration {
        guard !frameAdvanced, !isInteracting else {
            unchangedReads = 0
            return Self.activeInterval
        }
        unchangedReads = min(unchangedReads + 1, Self.unchangedReadsBeforeIdle)
        return unchangedReads >= Self.unchangedReadsBeforeIdle ? Self.idleInterval : Self.activeInterval
    }
}

/// When the lease, the gate and the dialog are read again beside the frames.
enum PortalStatusSchedule {
    static let interval: Duration = .milliseconds(1200)
    /// A held button puts the reads off, since the moves of a drag would wait behind them in the session's
    /// queue. A press whose release never arrived holds them back no longer than this.
    static let heldLimit: Duration = .seconds(5)
    /// How long after an input the person counts as acting.
    static let interactionWindow: Duration = .milliseconds(500)

    static func isDue(sinceLast: Duration, isRequested: Bool, isButtonHeld: Bool) -> Bool {
        if isButtonHeld { return sinceLast >= heldLimit }
        return isRequested || sinceLast >= interval
    }
}

/// A read that takes nothing: it does not count as a use of the session. The daemon removes the mark before it checks
/// the parameters. A request that is no such read has no mark, so an older daemon gets what it knows.
struct PortalRead<Params: Encodable>: Encodable {
    let params: Params
    let isWatching: Bool

    private enum Key: String, CodingKey { case watching }

    func encode(to encoder: any Encoder) throws {
        try params.encode(to: encoder)
        guard isWatching else { return }
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(true, forKey: .watching)
    }
}

/// The requests the portal sends to the daemon.
enum PortalRequests {
    static let maxFrameWidth = 1280
    static let maxFrameHeight = 800

    static func screencastStart(session: SessionID) -> ScreencastParams {
        var params = ScreencastParams(session: session, action: .start)
        params.maxWidth = maxFrameWidth
        params.maxHeight = maxFrameHeight
        return params
    }

    static func humanInput(for input: PortalInput, session: SessionID, owner: ControlOwner) -> HumanInputParams {
        var params = HumanInputParams(session: session, owner: owner, action: .mouseMove)
        switch input {
        case let .hover(x, y):
            (params.x, params.y) = (x, y)
        case let .mouseDown(x, y, tab):
            (params.action, params.x, params.y, params.tab) = (.mouseDown, x, y, tab)
        case let .dragMove(x, y, tab):
            (params.action, params.x, params.y, params.tab) = (.mouseDragMove, x, y, tab)
        case let .mouseUp(x, y, tab):
            (params.action, params.x, params.y, params.tab) = (.mouseUp, x, y, tab)
        case let .scroll(x, y, deltaY):
            (params.action, params.x, params.y, params.deltaY) = (.mouseScroll, x, y, deltaY)
        case .key(let key):
            (params.action, params.key) = (.press, key)
        case .insertText(let text):
            (params.action, params.text) = (.insertText, text)
        case .dialogAccept(let text):
            (params.action, params.text) = (.dialogAccept, text)
        case .dialogDismiss:
            params.action = .dialogDismiss
        }
        return params
    }

    /// True after an input that can change the gate, the dialog or the page: the status is read at once.
    static func changesPage(_ input: PortalInput) -> Bool {
        switch input {
        case .mouseUp, .key, .insertText, .dialogAccept, .dialogDismiss: true
        case .hover, .mouseDown, .dragMove, .scroll: false
        }
    }

    static func answersDialog(_ input: PortalInput) -> Bool {
        switch input {
        case .dialogAccept, .dialogDismiss: true
        default: false
        }
    }
}
