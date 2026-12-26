import AppKit
import CoreGraphics
import GestureKit

enum TrackpadMode: String {
    case off, seamless, focus
}

struct TrackpadMapping {
    struct Relative {
        let displayAnchor: NPoint
        let padAnchor: NPoint
        let padAspect: Double
    }

    let display: DisplayMapping
    var relative: Relative?
    var focusPadAspect: Double?

    func framebuffer(_ pad: NPoint) -> NPoint {
        let visual: NPoint
        if let relative {
            // Use the same scale along both physical axes for cursor-relative gestures.
            let scale = min(1 / relative.padAspect, display.displayAspect)
            visual = NPoint(
                relative.displayAnchor.x + (pad.x - relative.padAnchor.x) * scale * relative.padAspect,
                relative.displayAnchor.y - (pad.y - relative.padAnchor.y) * scale / display.displayAspect
            )
        } else if let focusPadAspect {
            // Fill the displayed screen at one physical scale, clamping overhang at its edges.
            let scale = max(1 / focusPadAspect, display.displayAspect)
            visual = NPoint(
                0.5 + (pad.x - 0.5) * scale * focusPadAspect,
                0.5 - (pad.y - 0.5) * scale / display.displayAspect
            )
        } else {
            // NSTouch starts at the lower-left, while simulator display coordinates start at the upper-left.
            visual = NPoint(pad.x, 1 - pad.y)
        }
        let bounded = NPoint(min(max(visual.x, 0), 1), min(max(visual.y, 0), 1))
        return display.toFramebuffer(display: bounded)
    }

    func edge(for pad: NPoint) -> ScreenEdge? {
        display.edge(forFramebuffer: framebuffer(pad))
    }
}

struct TrackpadContact {
    let id: AnyHashable
    let point: NPoint
}

struct TrackpadContactStream {
    private var contacts: [TrackpadContact] = []
    private var edge: ScreenEdge?
    var isActive: Bool { !contacts.isEmpty }

    mutating func update(active: [TrackpadContact], ended: [TrackpadContact] = [], edge: ScreenEdge? = nil) -> [TouchSample] {
        let current = Dictionary(active.map { ($0.id, $0.point) }, uniquingKeysWith: { first, _ in first })
        let last = Dictionary(ended.map { ($0.id, $0.point) }, uniquingKeysWith: { first, _ in first })
        var next = contacts.compactMap { previous in
            current[previous.id].map { TrackpadContact(id: previous.id, point: $0) }
        }
        let survivingIDs = Set(next.map(\.id))
        next.append(contentsOf: active.filter { !survivingIDs.contains($0.id) })
        // Indigo encodes a single phase per frame and assigns finger identities by array slot.
        next = Array(next.prefix(20))
        if contacts.map(\.id) == next.map(\.id) {
            guard isActive, contacts.map(\.point) != next.map(\.point) else { return [] }
            contacts = next
            return [sample(.moved)]
        }

        let continuing = isActive
        contacts = contacts.map { contact in
            TrackpadContact(id: contact.id, point: last[contact.id] ?? current[contact.id] ?? contact.point)
        }
        let end = cancel()
        contacts = next
        self.edge = continuing ? nil : edge
        return [end, isActive ? sample(.began) : nil].compactMap { $0 }
    }

    mutating func cancel() -> TouchSample? {
        guard isActive else { return nil }
        let end = sample(.ended)
        contacts.removeAll()
        edge = nil
        return end
    }

    private func sample(_ phase: TouchPhase) -> TouchSample {
        TouchSample(t: 0, phase: phase, points: contacts.map(\.point), edge: edge)
    }
}

struct TrackpadTarget: Equatable {
    let screenID: UInt32?
    let rotation: Int
    let framebufferAspect: Double

    var display: DisplayMapping {
        DisplayMapping(rect: .zero, rotation: rotation, framebufferAspect: framebufferAspect)
    }
}

private final class TrackpadCursorCapture {
    private let originalPosition: CGPoint
    private let hiddenDisplayID: CGDirectDisplayID?
    private var active = true

    init?(point: CGPoint, displayID: CGDirectDisplayID) {
        guard let originalPosition = CGEvent(source: nil)?.location,
              CGAssociateMouseAndMouseCursorPosition(0) == .success else { return nil }
        guard CGWarpMouseCursorPosition(point) == .success else {
            CGAssociateMouseAndMouseCursorPosition(1)
            return nil
        }
        self.originalPosition = originalPosition
        hiddenDisplayID = CGDisplayHideCursor(displayID) == .success ? displayID : nil
    }

    func restore(position: Bool) {
        guard active else { return }
        active = false
        if position { CGWarpMouseCursorPosition(originalPosition) }
        CGAssociateMouseAndMouseCursorPosition(1)
        if let hiddenDisplayID, CGDisplayShowCursor(hiddenDisplayID) != .success {
            CGDisplayShowCursor(CGMainDisplayID())
        }
    }

    deinit { restore(position: false) }
}

@MainActor
final class StageTrackpadInput {
    private struct Contact {
        let id: AnyHashable
        let device: AnyHashable
        let position: NPoint
        let aspect: Double
        let phase: NSTouch.Phase
    }

    private struct Gesture {
        let target: TrackpadTarget
        let mapping: TrackpadMapping
        let device: AnyHashable
        let minimumContacts: Int
    }

    private struct PendingFocusContact {
        let first: TrackpadContact
        let edge: ScreenEdge?
        var latest: TrackpadContact

        var beganEdgeSwipe: Bool {
            guard let edge else { return false }
            let x = latest.point.x - first.point.x
            let y = latest.point.y - first.point.y
            switch edge {
            case .left: return x >= 0.015
            case .right: return x <= -0.015
            case .top: return y >= 0.015
            case .bottom: return y <= -0.015
            }
        }
    }

    private weak var view: NSView?
    private weak var host: (any SimulatorStageHost)?
    private let targetAt: (CGPoint) -> (TrackpadTarget, NPoint)?
    private let focusPoint: () -> CGPoint?
    private let canInteract: () -> Bool
    private let prepare: () -> Void
    private var stream = TrackpadContactStream()
    private var gesture: Gesture?
    private var pendingFocusContact: PendingFocusContact?
    private var firstContactTimer: Timer?
    private var capture: TrackpadCursorCapture?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var localMonitor: Any?
    private var watchdog: Timer?
    private var hasContacts = false
    private var suppressUntilLifted = false
    private static weak var focusOwner: StageTrackpadInput?

    init(view: NSView, targetAt: @escaping (CGPoint) -> (TrackpadTarget, NPoint)?,
         focusPoint: @escaping () -> CGPoint?, canInteract: @escaping () -> Bool,
         prepare: @escaping () -> Void) {
        self.view = view
        self.targetAt = targetAt
        self.focusPoint = focusPoint
        self.canInteract = canInteract
        self.prepare = prepare
        for name in [NSApplication.willResignActiveNotification, NSApplication.didResignActiveNotification,
                     NSApplication.willTerminateNotification] {
            observe(NotificationCenter.default, name: name) { $0.interrupt(releasePendingFocus: true) }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.screensDidSleepNotification] {
            observe(workspace, name: name) { $0.interrupt(releasePendingFocus: true) }
        }
        observe(DistributedNotificationCenter.default(), name: Notification.Name("com.apple.screenIsLocked")) {
            $0.interrupt(releasePendingFocus: true)
        }
        observe(NotificationCenter.default, name: NSWindow.didBecomeKeyNotification) { input in
            input.update()
        }
    }

    deinit {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        watchdog?.invalidate()
        firstContactTimer?.invalidate()
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    private func observe(_ center: NotificationCenter, name: Notification.Name,
                         action: @escaping @MainActor (StageTrackpadInput) -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        observers.append((center, observer))
    }

    func bind(to host: (any SimulatorStageHost)?) {
        if self.host !== host {
            interrupt()
            self.host = host
            if let host {
                // SwiftUI may be updating its represented view when the host is first bound.
                Task { @MainActor [weak self, weak host] in
                    guard let self, let host, self.host === host else { return }
                    host.trackpadInputDidAttach()
                    self.update()
                }
            }
        }
        update()
    }

    private var mode: TrackpadMode {
        TrackpadMode(rawValue: host?.trackpadModeRawValue ?? "") ?? .off
    }

    private var eligible: Bool {
        guard let view, let host, host.controller != nil, !host.isRunning, !host.ax.picking,
              host.pointerMode == .touch, view.window?.isKeyWindow == true,
              view.window?.occlusionState.contains(.visible) == true, !view.isHiddenOrHasHiddenAncestor,
              NSApp.isActive else { return false }
        return canInteract()
    }

    private var pointer: CGPoint? {
        guard let view, let window = view.window else { return nil }
        return view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
    }

    func update() {
        let mode = mode
        if mode == .off || !eligible {
            let wasCaptured = capture != nil
            interrupt()
            if mode == .focus, !wasCaptured, NSApp.isActive, view?.window?.isKeyWindow == true,
               view?.isHiddenOrHasHiddenAncestor == false {
                host?.exitTrackpadFocus()
            }
            return
        }
        if mode == .focus {
            if capture == nil {
                beginFocus()
            } else if let pointer, let (target, _) = targetAt(pointer) {
                if let gesture, gesture.target != target { cancelContacts() }
            } else {
                cancelContacts()
                if !movePointerToFocus() { interrupt() }
            }
        } else {
            if capture != nil {
                cancelContacts()
                releaseFocus()
            }
            pointerMoved()
        }
    }

    func pointerMoved() {
        guard mode == .seamless, hasContacts else { return }
        guard let pointer, let (target, _) = targetAt(pointer), eligible else {
            cancelContacts()
            return
        }
        if let gesture, gesture.target != target { cancelContacts() }
    }

    func pointerExited() {
        if mode == .seamless { cancelContacts() }
    }

    /// Deactivation also cancels Focus selected before the next view update installs cursor capture.
    func interrupt(releasePendingFocus: Bool = false) {
        cancelContacts()
        guard capture != nil || releasePendingFocus else { return }
        releaseFocus()
        if mode == .focus { host?.exitTrackpadFocus() }
    }

    func handleFocusEscape(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == 53, mode == .focus else { return false }
        interrupt(releasePendingFocus: true)
        return true
    }

    private func cancelContacts() {
        gesture = nil
        clearPendingFocusContact()
        suppressUntilLifted = hasContacts
        if let end = stream.cancel() { _ = host?.submitTrackpadTouch(end) }
    }

    private func beginFocus() {
        guard Self.focusOwner == nil, let (point, displayID) = focusDestination() else {
            host?.exitTrackpadFocus()
            return
        }
        cancelContacts()
        prepare()
        guard let capture = TrackpadCursorCapture(point: point, displayID: displayID) else {
            host?.exitTrackpadFocus()
            return
        }
        self.capture = capture
        Self.focusOwner = self
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                           .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                           .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            if self.mode != .focus { self.update() }
            guard self.capture != nil else { return event }
            if event.type == .keyDown { return self.handleFocusEscape(event) ? nil : event }
            return event.window === self.view?.window ? nil : event
        }
        guard localMonitor != nil else {
            interrupt()
            return
        }
        let watchdog = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(watchdog, forMode: .common)
        self.watchdog = watchdog
    }

    private func releaseFocus() {
        watchdog?.invalidate()
        watchdog = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        capture?.restore(position: NSApp.isActive && view?.window?.isKeyWindow == true)
        capture = nil
        if Self.focusOwner === self { Self.focusOwner = nil }
    }

    private func focusDestination() -> (CGPoint, CGDirectDisplayID)? {
        guard let view, let window = view.window, let center = focusPoint(),
              view.visibleRect.contains(center), targetAt(center) != nil else { return nil }
        let windowPoint = view.convert(center, to: nil)
        guard let content = window.contentView else { return nil }
        let contentParentPoint = content.superview?.convert(windowPoint, from: nil) ?? windowPoint
        guard let hit = content.hitTest(contentParentPoint), hit === view || hit.isDescendant(of: view) else { return nil }
        let screenPoint = window.convertPoint(toScreen: windowPoint)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) }),
              let displayNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let id = displayNumber.uint32Value
        let display = CGDisplayBounds(id)
        return (CGPoint(x: display.minX + screenPoint.x - screen.frame.minX,
                        y: display.minY + screen.frame.maxY - screenPoint.y), id)
    }

    private func movePointerToFocus() -> Bool {
        guard let (point, _) = focusDestination() else { return false }
        return CGWarpMouseCursorPosition(point) == .success
    }

    func consumesMouseClick() -> Bool {
        if mode != .focus, capture != nil { update() }
        return capture != nil || stream.isActive
    }

    func consumesGesture(_ event: NSEvent) -> Bool {
        if consumesMouseClick() { return true }
        guard mode == .seamless, eligible, let view,
              event.type != .scrollWheel || event.hasPreciseScrollingDeltas else { return false }
        return targetAt(view.convert(event.locationInWindow, from: nil)) != nil
    }

    func touches(_ event: NSEvent, cancelled: Bool = false) -> Bool {
        guard let view else { return false }
        if mode != .focus, capture != nil { update() }
        let wasCaptured = capture != nil || gesture != nil
        if cancelled {
            hasContacts = false
            interrupt()
            return wasCaptured
        }
        let touching = contacts(from: event, matching: .touching, in: view)
        hasContacts = !touching.isEmpty
        if hasContacts, touching.allSatisfy({ $0.phase == .began }) {
            // A fresh AppKit sequence can follow a disconnect with no final event.
            cancelContacts()
            suppressUntilLifted = false
        }
        defer { if !hasContacts { suppressUntilLifted = false } }
        guard (capture != nil || mode == .seamless), eligible,
              let pointer, let (target, anchor) = targetAt(pointer) else {
            cancelContacts()
            return wasCaptured
        }
        if let gesture, gesture.target != target { cancelContacts() }
        guard !suppressUntilLifted else { return true }

        let isStarting = gesture == nil
        if isStarting, let first = touching.first {
            let minimum = capture == nil ? 2 : 1
            let sameDevice = touching.filter { $0.device == first.device }
            guard sameDevice.count >= minimum else { return true }
            let relative: TrackpadMapping.Relative?
            if capture == nil {
                let x = sameDevice.reduce(0) { $0 + $1.position.x } / Double(sameDevice.count)
                let y = sameDevice.reduce(0) { $0 + $1.position.y } / Double(sameDevice.count)
                relative = .init(displayAnchor: anchor, padAnchor: NPoint(x, y), padAspect: first.aspect)
            } else {
                relative = nil
            }
            prepare()
            let mapping = TrackpadMapping(display: target.display, relative: relative,
                                         focusPadAspect: capture != nil ? first.aspect : nil)
            gesture = Gesture(target: target, mapping: mapping, device: first.device, minimumContacts: minimum)
        }

        guard let gesture else { return hasContacts }
        let active = touching.filter { $0.device == gesture.device }
        let ended = contacts(from: event, matching: .ended, in: view).filter { $0.device == gesture.device }
        let activePoints = mapped(active, using: gesture.mapping)
        let endedPoints = mapped(ended, using: gesture.mapping)

        if isStarting, capture != nil, let first = activePoints.first, activePoints.count == 1 {
            let edge = host?.edgeGestures == true ? gesture.mapping.edge(for: active[0].position) : nil
            waitForFocusContact(first, edge: edge)
            return true
        }
        if var pending = pendingFocusContact {
            if activePoints.count == 1, let latest = activePoints.first, latest.id == pending.first.id {
                pending.latest = latest
                pendingFocusContact = pending
                if pending.beganEdgeSwipe {
                    flushPendingFocusContact(edge: pending.edge)
                } else if pending.edge == nil,
                          hypot(latest.point.x - pending.first.point.x, latest.point.y - pending.first.point.y) > 0.01 {
                    flushPendingFocusContact()
                }
                return true
            }
            if activePoints.isEmpty || endedPoints.contains(where: { $0.id == pending.first.id }) {
                flushPendingFocusContact()
            } else {
                clearPendingFocusContact()
            }
        }

        if active.count < gesture.minimumContacts {
            self.gesture = nil
            send(stream.update(active: [], ended: endedPoints + activePoints))
        } else {
            send(stream.update(active: activePoints, ended: endedPoints))
        }
        return true
    }

    private func waitForFocusContact(_ contact: TrackpadContact, edge: ScreenEdge?) {
        pendingFocusContact = PendingFocusContact(first: contact, edge: edge, latest: contact)
        let timer = Timer(timeInterval: edge == nil ? 0.035 : 0.12, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPendingFocusContact() }
        }
        RunLoop.main.add(timer, forMode: .common)
        firstContactTimer = timer
    }

    private func clearPendingFocusContact() {
        firstContactTimer?.invalidate()
        firstContactTimer = nil
        pendingFocusContact = nil
    }

    private func flushPendingFocusContact(edge: ScreenEdge? = nil) {
        guard let pending = pendingFocusContact else { return }
        clearPendingFocusContact()
        guard eligible, capture != nil, mode == .focus else { cancelContacts(); return }
        guard send(stream.update(active: [pending.first], edge: edge)) else { return }
        send(stream.update(active: [pending.latest]))
    }

    @discardableResult
    private func send(_ samples: [TouchSample]) -> Bool {
        for sample in samples {
            guard host?.submitTrackpadTouch(sample) == true else {
                // The host owns cleanup for frames rejected after a lease or controller transition.
                _ = stream.cancel()
                gesture = nil
                suppressUntilLifted = hasContacts
                return false
            }
        }
        return true
    }

    private func contacts(from event: NSEvent, matching phase: NSTouch.Phase, in view: NSView) -> [Contact] {
        event.touches(matching: phase, in: view).compactMap { touch -> Contact? in
            let position = touch.normalizedPosition
            let size = touch.deviceSize
            guard touch.type == .indirect, !touch.isResting, position.x.isFinite, position.y.isFinite,
                  let id = touch.identity as? AnyHashable, let device = touch.device as? AnyHashable else { return nil }
            let aspect = size.width > 0 && size.height > 0 ? Double(size.width / size.height) : 1
            return Contact(id: id, device: device, position: NPoint(position.x, position.y),
                           aspect: aspect.isFinite && aspect > 0 ? aspect : 1, phase: touch.phase)
        }.sorted { first, second in
            first.position.x == second.position.x ? first.position.y < second.position.y : first.position.x < second.position.x
        }
    }

    private func mapped(_ contacts: [Contact], using mapping: TrackpadMapping) -> [TrackpadContact] {
        contacts.map { TrackpadContact(id: $0.id, point: mapping.framebuffer($0.position)) }
    }
}
