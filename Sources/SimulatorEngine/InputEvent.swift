import Foundation
import GestureCore

/// One input that a `DeviceController` sends to its device. Each case has one meaning: whether the event travels through
/// the helper process or through Indigo is not visible here.
package enum InputEvent: Equatable, Sendable {
    case touch(TouchSample), button(HardwareButton, down: Bool)
    case usage(page: UInt32, usage: UInt32, down: Bool), key(UInt32, down: Bool)
    case crown(Double), dial(Double), dialPress(down: Bool), hinge(position: Double, duration: Double)
    case visionCamera, visionHands(pinching: Bool), notification(String), keyboardSetting
}

/// Sees every event of one controller before it is delivered, in the order of delivery.
///
/// The controller calls it while it holds its input lock, from the thread that sends the event. It must not call back into
/// that controller. `false` stops the delivery only: the controller still counts the event as sent, so it lifts later what
/// the event pressed. The answer must be the same for a press and for its lift; otherwise the device keeps the key or gets
/// a lift without a press. An error stops the event and reaches the caller. A lift that got an error stays to be done:
/// `closeInput()` asks again.
package protocol InputSink: AnyObject, Sendable {
    /// false: do not deliver
    func willSend(_ event: InputEvent) throws -> Bool
}

/// What a controller can hold down.
enum InputHold: Hashable {
    case fingers, button(HardwareButton), usage(page: UInt32, usage: UInt32), key(UInt32), dialPress, pinch
}

extension InputEvent {
    /// What this event presses or lifts. nil for an event that leaves nothing pressed.
    var hold: InputHold? {
        switch self {
        case .touch: .fingers
        case .button(let button, _): .button(button)
        case .usage(let page, let usage, _): .usage(page: page, usage: usage)
        case .key(let usage, _): .key(usage)
        case .dialPress: .dialPress
        case .visionHands: .pinch
        case .crown, .dial, .hinge, .visionCamera, .notification, .keyboardSetting: nil
        }
    }

    /// The event that ends what this one presses. nil when it presses nothing.
    var lift: InputEvent? {
        switch self {
        case .touch(let sample) where sample.phase != .ended: .touch(TouchSample(t: 0, phase: .ended, points: sample.points))
        case .button(let button, down: true): .button(button, down: false)
        case .usage(let page, let usage, down: true): .usage(page: page, usage: usage, down: false)
        case .key(let usage, down: true): .key(usage, down: false)
        case .dialPress(down: true): .dialPress(down: false)
        case .visionHands(pinching: true): .visionHands(pinching: false)
        default: nil
        }
    }
}

extension CancellationFlag {
    /// For functions with a result: a cancelled one has none, so it throws.
    package func check() throws {
        if isCancelled { throw CancellationError() }
    }
}

/// For functions without a result: cancelled, they return like `GestureRunner.play` does.
func endingQuietly(_ cancel: CancellationFlag?, _ body: () throws -> Void) throws {
    do { try body() } catch is CancellationError where cancel?.isCancelled == true {}
}
