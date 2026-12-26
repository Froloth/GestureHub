package import ABCore

/// One thing the person did in the portal window, in viewport CSS pixels.
package enum PortalInput: Equatable, Sendable {
    case hover(x: Double, y: Double)
    /// The left button goes down. `tab` is the tab the gesture started on and stays on.
    case mouseDown(x: Double, y: Double, tab: TabID?)
    case dragMove(x: Double, y: Double, tab: TabID?)
    case mouseUp(x: Double, y: Double, tab: TabID?)
    case scroll(x: Double, y: Double, deltaY: Double)
    /// A key in the form `press` takes: `Enter`, `Shift+Tab`, `a`.
    case key(String)
    case insertText(Redacted<String>)
    case dialogAccept(Redacted<String>?)
    case dialogDismiss
}

/// The left button as the daemon last heard of it: down on `tab`, last seen at this point.
struct PortalHeldDrag: Equatable, Sendable {
    var tab: TabID?
    var x: Double
    var y: Double
}

/// The inputs waiting for the daemon. One is in flight at a time, so the daemon sees them in order.
///
/// A slow answer must not pile up pointer moves: a newer hover replaces a waiting one, a newer drag move
/// replaces the waiting one right before it, and wheel turns add up. A press, a release, a key, text and
/// a dialog answer are never dropped or reordered.
struct PortalInputQueue: Equatable, Sendable {
    private(set) var waiting: [PortalInput] = []
    private(set) var inFlight: PortalInput?
    /// Set once the press was sent, cleared when the daemon confirmed the release. A press whose answer
    /// was lost still counts, so leaving sends a release.
    private(set) var heldDrag: PortalHeldDrag?
    /// True from the press in the window until its release was answered, also while the press still waits.
    private(set) var isButtonHeld = false
    private(set) var isClosed = false

    var isIdle: Bool { inFlight == nil && waiting.isEmpty }

    mutating func enqueue(_ input: PortalInput) {
        guard !isClosed else { return }
        switch input {
        case .hover:
            waiting.removeAll(where: Self.isHover)
            waiting.append(input)
        case .dragMove(_, _, let tab):
            if case .dragMove(_, _, let waitingTab)? = waiting.last, waitingTab == tab { waiting.removeLast() }
            waiting.append(input)
        case let .scroll(x, y, deltaY):
            // A hover holds no state of the page, so a wheel turn joins the one before the waiting hovers.
            if let index = waiting.lastIndex(where: { !Self.isHover($0) }),
                case .scroll(_, _, let waitingDelta) = waiting[index] {
                waiting[index] = .scroll(x: x, y: y, deltaY: waitingDelta + deltaY)
            } else {
                waiting.append(input)
            }
        case .mouseDown:
            isButtonHeld = true
            waiting.append(input)
        case .mouseUp, .key, .insertText, .dialogAccept, .dialogDismiss:
            waiting.append(input)
        }
    }

    /// Takes the next input to send. Nil while one is in flight or nothing waits.
    mutating func next() -> PortalInput? {
        guard !isClosed, inFlight == nil, !waiting.isEmpty else { return nil }
        let input = waiting.removeFirst()
        inFlight = input
        switch input {
        case let .mouseDown(x, y, tab):
            heldDrag = PortalHeldDrag(tab: tab, x: x, y: y)
        case let .dragMove(x, y, _), let .mouseUp(x, y, _):
            heldDrag?.x = x
            heldDrag?.y = y
        default:
            break
        }
        return input
    }

    /// The daemon answered the input in flight, or failed to.
    mutating func finish(succeeded: Bool) {
        guard let input = inFlight else { return }
        inFlight = nil
        guard case .mouseUp = input else { return }
        isButtonHeld = false
        if succeeded { heldDrag = nil }
    }

    /// Stops taking inputs and drops the ones that wait. Returns the release still owed to the page: the
    /// held button at the last point the person moved it to.
    mutating func close() -> PortalHeldDrag? {
        guard !isClosed else { return nil }
        isClosed = true
        var owed = heldDrag
        for input in waiting {
            switch input {
            case let .dragMove(x, y, _), let .mouseUp(x, y, _):
                owed?.x = x
                owed?.y = y
            default:
                break
            }
        }
        waiting.removeAll()
        heldDrag = nil
        isButtonHeld = false
        return owed
    }

    private static func isHover(_ input: PortalInput) -> Bool {
        if case .hover = input { return true }
        return false
    }
}
