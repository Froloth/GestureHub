import Foundation
import GestureCore

package protocol DeviceHelper: Sendable {
    func execute(_ request: Data, cancellation: Data, cancelled: @Sendable () -> Bool) throws -> Data
    func end(force: Bool)
}

/// Private progress frames on the helper pipe are distinct from JSON-RPC replies.
package enum HelperMovement {
    package static func starting(_ duration: Double) -> Data { Data("hinge \(duration)".utf8) }

    package static func deadline(_ frame: Data, now: DispatchTime = .now()) -> DispatchTime? {
        let prefix = "hinge ".utf8
        guard frame.count < 64, frame.starts(with: prefix),
              let duration = Double(String(decoding: frame.dropFirst(prefix.count), as: UTF8.self)),
              (0...SimulatorDefault.longestInputDuration).contains(duration) else { return nil }
        // The fallback display tool itself has duration + 10 s to answer.
        return now + duration + 10
    }
}
