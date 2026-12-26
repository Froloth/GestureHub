import Foundation
import Testing

/// The time of one tap from the call to its answer, on a fake device: 60 ms of it are the tap itself. Printed for the
/// report and compared with the same test on the code before the catalog. It has no limit, because the load of the Mac
/// decides it.
@Test func timeOfOneTap() throws {
    let call = OldCall(id: "tap time", list: "simulator", tool: "gesture", arguments: #"{"action":"tap","x":0.5,"y":0.5}"#)
    let times = try (0..<20).map { _ in try OldCallRun(call).recorded().elapsed * 1000 }.sorted()
    var load = [0.0, 0, 0]
    _ = getloadavg(&load, 3)
    print(String(format: "Tap ms: median %.2f, least %.2f, load %.1f", times[10], times[0], load[0]))
}
