// User-priority input safety for foreground chains: event tagging, a pure arbiter that decides when the user has taken
// over, a listen-only session tap that feeds it, and ordered release of inputs mac-cu still holds down.
// The arbiter and the held-input tracker are pure so headless self-checks cover every branch without a live tap.
public import CoreGraphics
import Foundation

#if canImport(HubCore)
    import HubCore
#endif

/// Marks events mac-cu posts ("MACUEVNT"), so the tap can tell them apart from the user's own input.
public let macCuEventTag: Int64 = 0x4D41_4355_4556_4E54

public func makeMacCuEventSource() -> CGEventSource? {
    let source = CGEventSource(stateID: .privateState)
    source?.userData = macCuEventTag
    return source
}
func tagMacCuEvent(_ event: CGEvent) { event.setIntegerValueField(.eventSourceUserData, value: macCuEventTag) }

/// The app that gets the front back from a program that this one launches. The person can switch during the launch.
public struct LaunchReturn {
    private let front: () -> pid_t?
    private var last: pid_t?
    public init(front: @escaping () -> pid_t?) {
        self.front = front
        last = front()
    }

    /// Call it often during the launch. The result is the app to return to, while the launched one is in front.
    @discardableResult public mutating func look(launched: pid_t) -> pid_t? {
        let now = front()
        if now == launched { return last == launched ? nil : last }
        if let now { last = now }
        return nil
    }
}

// MARK: - Arbiter (pure)

/// How much pointer motion counts as the user taking control. Clicks, keys, scrolls and drags stop input in both.
public enum PointerTolerance: String, CaseIterable, Sendable {
    /// 3 motion events within 0.25 s, any distance.
    case standard
    /// For drifting pointers: 3 motion events within 0.5 s whose net travel (oldest to
    /// newest position in the window) is at least 48 pt, so jitter in place never stops a chain.
    case assistive
    var moveCount: Int { 3 }
    var moveWindow: TimeInterval { self == .assistive ? 0.5 : 0.25 }
    var minTravel: CGFloat { self == .assistive ? 48 : 0 }
}

/// The parts of one observed event the arbiter needs. Self-checks build these directly.
struct ObservedInput: Equatable {
    enum Kind: Equatable {
        case keyDown, keyUp, flagsChanged, mouseDown, mouseUp, mouseMoved, mouseDragged, scroll
    }
    var kind: Kind, time: TimeInterval, userData: Int64, keyCode: Int64?, location: CGPoint?, flags: UInt64?
    var isMacCu: Bool { userData == macCuEventTag }

    /// Device-independent modifier bits (caps lock, shift, control, option, command, fn). Side and coalescing bits are
    /// dropped so a remapper's virtual keyboard reporting the same modifiers counts as the same state.
    static let modifierMask: UInt64 = [
        CGEventFlags.maskAlphaShift, .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn
    ]
    .reduce(0) { $0 | $1.rawValue }

    static func kind(of type: CGEventType) -> Kind? {
        switch type {
        case .keyDown: return .keyDown
        case .keyUp: return .keyUp
        case .flagsChanged: return .flagsChanged
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: return .mouseDown
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: return .mouseUp
        case .mouseMoved: return .mouseMoved
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: return .mouseDragged
        case .scrollWheel: return .scroll
        default: return nil
        }
    }
    init(
        kind: Kind, time: TimeInterval, userData: Int64 = 0, keyCode: Int64? = nil, location: CGPoint? = nil,
        flags: UInt64? = nil
    ) {
        (self.kind, self.time, self.userData, self.keyCode, self.location, self.flags) = (
            kind, time, userData, keyCode, location, flags
        )
    }
    init?(type: CGEventType, event: CGEvent, time: TimeInterval) {
        guard let observed = Self.kind(of: type) else { return nil }
        let key = observed == .keyDown || observed == .keyUp
        self.init(
            kind: observed, time: time, userData: event.getIntegerValueField(.eventSourceUserData),
            keyCode: key ? event.getIntegerValueField(.keyboardEventKeycode) : nil,
            location: key || observed == .flagsChanged ? nil : event.location,
            flags: observed == .flagsChanged ? event.flags.rawValue & Self.modifierMask : nil)
    }
}

public enum InputDecision: Equatable {
    case ignore
    case killswitch(String)
    case userTakeover(String)
}

/// Decides what the user's input means while mac-cu holds the foreground. Tagged mac-cu events are ignored; Esc twice
/// within `escapeWindow` is the kill switch; any other key, click, scroll, drag or real modifier change is a takeover;
/// pointer motion is a takeover once it passes the `PointerTolerance` rule. A `flagsChanged` event whose modifier state
/// equals the last known one is ignored: keyboard remappers post such untagged events when the front app changes.
struct InputArbiter {
    static let escapeKeyCode: Int64 = 53
    var tolerance: PointerTolerance { didSet { moves.removeAll() } }
    var escapeWindow: TimeInterval = 1.0
    private(set) var lastEscape: TimeInterval?, lastFlags: UInt64
    private var moves: [(time: TimeInterval, location: CGPoint?)] = []

    /// `flags` is the modifier state when observation starts, so a held caps lock is not mistaken for a change.
    init(tolerance: PointerTolerance = .standard, flags: UInt64 = 0) {
        self.tolerance = tolerance
        lastFlags = flags & ObservedInput.modifierMask
    }

    mutating func reset(flags: UInt64 = 0) {
        lastEscape = nil
        moves.removeAll()
        lastFlags = flags & ObservedInput.modifierMask
    }

    mutating func observe(_ input: ObservedInput) -> InputDecision {
        if input.isMacCu { return .ignore }
        switch input.kind {
        case .keyUp, .mouseUp: return .ignore
        case .flagsChanged:
            guard let flags = input.flags.map({ $0 & ObservedInput.modifierMask }) else { return .ignore }
            defer { lastFlags = flags }
            return flags == lastFlags ? .ignore : .userTakeover("Stopped: user changed a modifier key.")
        case .keyDown where input.keyCode == Self.escapeKeyCode:
            return escape(at: input.time)
        case .keyDown: return .userTakeover("Stopped: user pressed a key.")
        case .mouseDown: return .userTakeover("Stopped: user clicked.")
        case .scroll: return .userTakeover("Stopped: user scrolled.")
        case .mouseDragged: return .userTakeover("Stopped: user dragged the pointer.")
        case .mouseMoved: return move(input)
        }
    }

    private mutating func escape(at time: TimeInterval) -> InputDecision {
        if let last = lastEscape, time >= last, time - last <= escapeWindow {
            lastEscape = nil
            return .killswitch("Stopped: Esc pressed twice.")
        }
        lastEscape = time
        return .userTakeover("Stopped: user pressed Esc.")
    }

    private mutating func move(_ input: ObservedInput) -> InputDecision {
        let interval = tolerance.moveWindow
        moves.removeAll { input.time < $0.time || input.time - $0.time > interval }
        moves.append((input.time, input.location))
        guard moves.count >= tolerance.moveCount else { return .ignore }
        if tolerance.minTravel > 0, let first = moves.first?.location, let last = input.location,
           hypot(last.x - first.x, last.y - first.y) < tolerance.minTravel {
            return .ignore
        }
        moves.removeAll()
        return .userTakeover("Stopped: user moved the pointer.")
    }
}

// MARK: - Listen-only tap

/// A listen-only session tap feeds the arbiter on main. When the
/// system refuses the tap, start returns false and
/// foreground chains keep working with the remaining focus checks. Start and stop on the main thread.
public final class InputEventTap {
    static let eventMask: CGEventMask =
        ([
            .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseUp, .rightMouseUp, .otherMouseUp, .mouseMoved, .leftMouseDragged, .rightMouseDragged,
            .otherMouseDragged,
            .scrollWheel
        ] as [CGEventType]).reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }

    private(set) var arbiter: InputArbiter
    public private(set) var failure: String?
    private var tap: CFMachPort?, source: CFRunLoopSource?
    private let onDecision: (InputDecision) -> Void
    private let onGap: () -> Void
    var isActive: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// `onGap`: macOS switched the tap off. It is on again, but nobody saw what the person did until then.
    public init(
        tolerance: PointerTolerance = .standard, onGap: @escaping () -> Void = {},
        onDecision: @escaping (InputDecision) -> Void
    ) {
        arbiter = InputArbiter(
            tolerance: tolerance, flags: CGEventSource.flagsState(.combinedSessionState).rawValue)
        self.onGap = onGap
        self.onDecision = onDecision
    }

    @discardableResult public func start() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard tap == nil else { return true }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                Unmanaged<InputEventTap>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
            }
            return Unmanaged.passUnretained(event)
        }
        let monitor = PermissionGate.shared.perform(.inputMonitoring) {
            CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: Self.eventMask, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let port = monitor,
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        else {
            failure = "The input tap is unavailable (grant Input Monitoring to stop on user input)."
            return false
        }
        (tap, source, failure) = (port, src, nil)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    public func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        (tap, source) = (nil, nil)
    }

    func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            onGap()
            return
        }
        guard tap != nil,
            let input = ObservedInput(type: type, event: event, time: ProcessInfo.processInfo.systemUptime)
        else { return }
        let decision = arbiter.observe(input)
        if decision != .ignore { onDecision(decision) }
    }
}

// MARK: - Held inputs (pure)

public enum InputDelivery: Equatable, Sendable {
    case hid
    case pid(Int32)
}

/// One button or key mac-cu pressed and has not released yet.
public struct HeldInput: Equatable {
    enum Control: Hashable {
        case mouse(button: Int64)
        case key(code: Int64)
    }
    let control: Control, location: CGPoint
    public let delivery: InputDelivery
    var isMouse: Bool {
        if case .mouse = control { return true }
        return false
    }
}

/// Records presses in order and plans their release: mouse buttons first (newest first), then keys in reverse press
/// order, each through the delivery route that pressed it.
public struct HeldInputTracker {
    public init() {}
    private(set) var held: [HeldInput] = []
    var isEmpty: Bool { held.isEmpty }

    static func control(type: CGEventType, keyCode: Int64, button: Int64) -> (HeldInput.Control, down: Bool)? {
        switch type {
        case .leftMouseDown, .leftMouseUp: return (.mouse(button: 0), type == .leftMouseDown)
        case .rightMouseDown, .rightMouseUp: return (.mouse(button: 1), type == .rightMouseDown)
        case .otherMouseDown, .otherMouseUp: return (.mouse(button: button), type == .otherMouseDown)
        case .keyDown, .keyUp: return (.key(code: keyCode), type == .keyDown)
        default: return nil
        }
    }

    mutating func record(
        type: CGEventType, keyCode: Int64 = 0, button: Int64 = 0, location: CGPoint = .zero,
        delivery: InputDelivery
    ) {
        guard let (control, down) = Self.control(type: type, keyCode: keyCode, button: button) else { return }
        if down {
            // A repeated press of a held control keeps its original place in the order.
            if !held.contains(where: { $0.control == control }) {
                held.append(HeldInput(control: control, location: location, delivery: delivery))
            }
        } else {
            held.removeAll { $0.control == control }
        }
    }
    public mutating func record(_ event: CGEvent, delivery: InputDelivery) {
        record(
            type: event.type, keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            button: event.getIntegerValueField(.mouseEventButtonNumber), location: event.location,
            delivery: delivery)
    }

    var releasePlan: [HeldInput] { held.filter(\.isMouse).reversed() + held.filter { !$0.isMouse }.reversed() }
    public mutating func drain() -> [HeldInput] {
        defer { held.removeAll() }
        return releasePlan
    }

    /// Tagged release events for `plan`; mouse buttons release where the pointer is now.
    public static func releaseEvents(for plan: [HeldInput], pointer: CGPoint?) -> [(CGEvent, InputDelivery)] {
        let source = makeMacCuEventSource()
        return plan.compactMap { input -> (CGEvent, InputDelivery)? in
            let event: CGEvent?
            switch input.control {
            case .key(let code):
                event = CGEvent(
                    keyboardEventSource: source, virtualKey: CGKeyCode(truncatingIfNeeded: code), keyDown: false)
            case .mouse(let button):
                let type: CGEventType = button == 0 ? .leftMouseUp : button == 1 ? .rightMouseUp : .otherMouseUp
                event = CGEvent(
                    mouseEventSource: source, mouseType: type, mouseCursorPosition: pointer ?? input.location,
                    mouseButton: CGMouseButton(rawValue: UInt32(truncatingIfNeeded: button)) ?? .center)
            }
            guard let event else { return nil }
            if case .mouse(let button) = input.control {
                event.setIntegerValueField(.mouseEventButtonNumber, value: button)
            }
            event.flags = []
            tagMacCuEvent(event)
            return (event, input.delivery)
        }
    }
}

/// Tag the recorder and live paths identically, including the releases after cancellation.
public func postMacEvent(
    _ event: CGEvent, via delivery: InputDelivery,
    recorder: ((CGEvent, InputDelivery) -> Void)?
) {
    tagMacCuEvent(event)
    if let recorder {
        recorder(event, delivery)
        return
    }
    switch delivery {
    case .hid: event.post(tap: .cghidEventTap)
    case .pid(let pid): event.postToPid(pid)
    }
}
