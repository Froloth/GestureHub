import XCTest
import Darwin
@testable import ViewInspector

struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Runs `body` on a background queue and waits for it. Identity reads, admission and helper
/// supervision refuse to run on the main thread.
func offMain<T>(timeout: TimeInterval = 60, _ body: @escaping () throws -> T) throws -> T {
    let done = DispatchSemaphore(value: 0)
    var result: Result<T, Error> = .failure(TestFailure("background work produced no result"))
    DispatchQueue.global(qos: .userInitiated).async { result = Result(catching: body); done.signal() }
    guard done.wait(timeout: .now() + timeout) == .success else { throw TestFailure("background work timed out") }
    return try result.get()
}

/// A counter that is safe to touch from the queues a controller uses.
final class Counter {
    private let lock = NSLock(); private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

/// Synthetic data only. Nothing here names a real device, app or capture.
enum Fixture {
    static let device = "ABCDEFAB-1234-4567-89AB-ABCDEFABCDEF"
    static let appDirectory = "/Users/tester/Library/Developer/CoreSimulator/Devices/\(device)/data/Containers/Bundle/Application/11111111-2222-4333-8444-555555555555/Sample.app"
    static let appPath = appDirectory + "/Sample"
    static let bundleID = "dev.gesturehub.fixture.sample"

    /// A private directory next to the test products, so nothing is written to a temporary directory
    /// on another volume.
    static func scratch(_ name: String = "scratch") throws -> URL {
        let rawRoot = Bundle(for: ScratchAnchor.self).bundleURL.deletingLastPathComponent()
        let root: URL = {
            if let c = Darwin.realpath(rawRoot.path, nil) {
                defer { free(c) }
                return URL(fileURLWithPath: String(cString: c), isDirectory: true)
            }
            return rawRoot
        }()
        let folder = root.appendingPathComponent("view-inspector-tests-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// A `KERN_PROCARGS2` block: argc, executable path, padding, argv strings, then the environment.
    static func arguments(_ argv: [String] = ["fixture"], _ environment: [String] = ["SIMULATOR_UDID=\(device)"],
                          executable: String = "/fixture") -> [UInt8] {
        let count = UInt32(argv.count)
        return (0..<4).map { UInt8((count >> (8 * $0)) & 255) } + Array((executable + "\0\0").utf8)
            + (argv + environment).flatMap { Array($0.utf8) + [UInt8(0)] }
    }
    static func status(pid: UInt32 = 123, seconds: UInt64 = 41, microseconds: UInt64 = 42,
                       state: UInt32 = 2, flags: UInt32 = 0, uid: uid_t = 501) -> proc_bsdinfo {
        var info = proc_bsdinfo()
        info.pbi_pid = pid; info.pbi_start_tvsec = seconds; info.pbi_start_tvusec = microseconds
        info.pbi_status = state; info.pbi_flags = flags; info.pbi_uid = uid
        return info
    }
    /// Reads that return exactly the given sequence and fail on any extra or misdirected read.
    static func sequencedReads(statuses: [proc_bsdinfo] = [status(), status()], paths: [String] = ["/alias/target", "/alias/target"],
                               bytes: [UInt8] = arguments(), canonical: @escaping (String) throws -> String = { _ in "/native/target" }) -> ViewTargetIdentity.Reads {
        var statusIndex = 0, pathIndex = 0
        return ViewTargetIdentity.Reads(status: { pid in
            guard pid == 123, statusIndex < statuses.count else { throw TestFailure("extra or misdirected status read") }
            defer { statusIndex += 1 }; return statuses[statusIndex]
        }, path: { pid in
            guard pid == 123, pathIndex < paths.count else { throw TestFailure("extra or misdirected path read") }
            defer { pathIndex += 1 }; return paths[pathIndex]
        }, arguments: { pid in
            guard pid == 123 else { throw TestFailure("misdirected argument read") }; return bytes
        }, canonicalPath: canonical)
    }
    /// Reads that describe one unchanging process, however often they are called.
    static func stableReads(status: proc_bsdinfo = status(), path: String = appPath, bytes: [UInt8] = arguments()) -> ViewTargetIdentity.Reads {
        ViewTargetIdentity.Reads(status: { _ in status }, path: { _ in path }, arguments: { _ in bytes }, canonicalPath: { $0 })
    }
    /// Admission reads for a debug-signed app owned by uid 501 on an arm64 host, with every part replaceable.
    static func eligibilityReads(status: proc_bsdinfo = status(), path: String = appPath, cpu: cpu_type_t = CPU_TYPE_ARM64,
                                 info: [String: Any]? = ["CFBundleExecutable": "Sample", "CFBundleIdentifier": bundleID],
                                 entitlements: [String: Any]? = [ViewTargetEligibility.debugEntitlement: true],
                                 user: uid_t = 501, hostIsARM64: Bool = true, bundleReads: Counter = Counter()) -> ViewTargetEligibility.Reads {
        ViewTargetEligibility.Reads(
            identity: stableReads(status: status, path: path), cpuType: { _ in cpu },
            bundleInfo: { _ in
                bundleReads.increment()
                guard let info else { throw ViewTargetEligibility.Refusal.notAnInstalledApp }
                return info
            },
            entitlements: { _ in bundleReads.increment(); return entitlements },
            currentUser: { user }, hostIsARM64: { hostIsARM64 })
    }

    // MARK: Inspector snapshots

    static let context = ViewInspectorContext(deviceID: "synthetic-device", displayID: "display", targetID: "target", targetLabel: "Fixture", presentationRevision: 1)
    /// Test-authored one-pixel PNG.
    static let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="

    static func node(_ id: String, asset: String? = nil, hidden: Bool = false, alpha: Double = 1) -> [String: Any] {
        var d: [String: Any] = [
            "id": id, "sceneID": "synthetic-scene", "className": "UIView", "parentID": NSNull(), "children": [[String: Any]](),
            "hidden": hidden, "alpha": alpha, "editToken": "opaque-\(id)", "editableProperties": ["hidden", "alpha"],
            "geometry": ["coordinateSpace": "UIScreen.fixedCoordinateSpace points", "corners": [[0.0, 0.0], [100.0, 0.0], [100.0, 200.0], [0.0, 200.0]]]]
        if let asset { d["assetID"] = asset }
        return d
    }
    static func envelope(_ roots: [[String: Any]], capture: String = "capture", expiresAt: String = "2099-01-01T00:00:00Z") -> [String: Any] {
        ["captureID": capture, "capturedAt": "2026-11-09T00:00:00Z", "roots": roots, "capabilities": ["editableProperties": ["hidden", "alpha"]],
         "editing": ["inspectionID": "inspection", "ownerID": "owner", "targetEpoch": "epoch", "expiresAt": expiresAt, "registryState": "active"]]
    }
    static func asset(_ node: String, capture: String = "capture") -> [String: Any] {
        ["nodeID": node, "captureID": capture, "format": "png", "encoding": "base64", "pixelWidth": 1, "pixelHeight": 1, "data": png]
    }
    static func snapshot(_ ids: [String] = ["a", "b"], context: ViewInspectorContext = context, capture: String = "capture") throws -> ViewInspectorSnapshot {
        try ViewInspectorSnapshot.parse(envelope(ids.map { node($0) }, capture: capture), context: context)
    }

    static let scope: [String: Any] = ["deviceID": context.deviceID, "bootIdentity": "synthetic-boot", "displayID": context.displayID,
                                      "presentation": "synthetic-presentation", "generation": 1, "runtime": "synthetic-runtime"]
    /// Builds the SwiftUI section the helper emits: nodes in preorder, each naming its parent.
    /// `shape` lists `(parentIndex, childOrdinal)` per node; `nil` parent marks a root.
    static func swiftUIEnvelope(capture: String = "capture", shape: [(Int?, Int)] = [(nil, 0), (0, 0), (0, 1), (2, 0), (nil, 1)]) -> [String: Any] {
        let graph: [[String: Any]] = shape.enumerated().map { index, entry in
            ["id": "swiftui:\(capture):host:\(index)",
             "parentID": entry.0.map { "swiftui:\(capture):host:\($0)" as Any } ?? NSNull(),
             "childOrdinal": entry.1,
             "properties": [["id": 0, "attribute": ["type": "SYNTHETIC.Type\(index)", "readableType": "Synthetic Type \(index)", "name": "body"],
                             "value": "SYNTHETIC text \(index)"]]]
        }
        var d = envelope([node("host")], capture: capture)
        d["inspectionScope"] = scope; d["processLifetime"] = ["synthetic": true]
        d["swiftUI"] = ["schemaVersion": 1, "captureID": capture, "inspectionScope": scope, "hosts": [[
            "hostingNodeID": "host", "sceneID": "synthetic-scene", "status": "available", "reason": NSNull(), "graphStatus": "rootArray", "nodes": graph,
            "rendering": ["status": "unavailable", "representation": "hostingSubtreeComposite", "assetID": NSNull(),
                          "drawHierarchyReturned": NSNull(), "reason": "Synthetic no image"]]]]
        return d
    }
    static func alterHost(_ raw: [String: Any], _ change: (inout [String: Any]) -> Void) -> [String: Any] {
        var raw = raw, section = raw["swiftUI"] as! [String: Any], hosts = section["hosts"] as! [[String: Any]]
        change(&hosts[0]); section["hosts"] = hosts; raw["swiftUI"] = section
        return raw
    }

    /// An edit receipt as the helper reports it.
    static func receipt(operation: UUID, status: String = "success", outcome: String = "appliedObserved", before: Any = NSNull(),
                        requested: Any = NSNull(), observed: Any = NSNull(), undo: String? = "server-undo", needsRefresh: Bool = false) throws -> ViewEditReceipt {
        try ViewEditReceipt(["operationID": operation.uuidString, "status": status, "mutationOutcome": outcome, "before": before,
                             "requested": requested, "observed": observed, "undoToken": undo as Any? ?? NSNull(), "needsRefresh": needsRefresh,
                             "cleanup": ["detach": "success", "childrenReaped": true, "recovery": ["verified": true]]])
    }
}

private final class ScratchAnchor {}

/// One synthetic editable capture: a window with one child view, as the helper reports it.
struct EditableCapture {
    let target: ViewCaptureTarget
    let owner = UUID(), inspection = UUID(), epoch = UUID(), capture = UUID(), window = UUID(), child = UUID()

    /// The helper result: registry nodes, the DebugHierarchy response and the joins between them.
    func result(childAlpha: Double = 0.5) -> [String: Any] {
        let editing: [String: Any] = ["ownerID": owner.uuidString, "inspectionID": inspection.uuidString, "targetEpoch": epoch.uuidString,
                                      "expiresAt": Date().addingTimeInterval(120).timeIntervalSince1970, "registryState": "active"]
        let nodes: [[String: Any]] = [
            ["id": window.uuidString, "editToken": window.uuidString, "className": "UIWindow", "parentToken": NSNull(),
             "windowToken": window.uuidString, "hidden": false, "alpha": 1.0, "siblingIndex": 0],
            ["id": child.uuidString, "editToken": child.uuidString, "className": "UIView", "parentToken": window.uuidString,
             "windowToken": window.uuidString, "hidden": false, "alpha": childAlpha, "siblingIndex": 0]]
        let image: [String: Any] = ["propertyName": "snapshotImage", "propertyFormat": "image", "propertyRuntimeType": "UIImage", "fetchStatus": 4,
            "propertyValue": ["imageData": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a6cAAAAASUVORK5CYII=",
                              "metadata": ["width": 30, "height": 40]]]
        return ["schemaVersion": 2, "status": "success", "validationOnly": false, "target": target.json,
                "ownerID": owner.uuidString, "inspectionID": inspection.uuidString, "targetEpoch": epoch.uuidString,
                "captureID": capture.uuidString, "captureTime": "2026-11-09T00:00:00Z", "editing": editing, "editableNodes": nodes,
                "cleanup": ["childrenReaped": true, "detach": "success", "recovery": ["verified": true]],
                "hierarchy": ["topLevelGroups": ["com.apple.UIKit.UIWindow": ["debugHierarchyObjects": [
                    ["objectID": "0x1", "className": "UIWindow", "properties": [image], "childGroup": ["debugHierarchyObjects": [
                        ["objectID": "0x2", "className": "UIView", "properties": [image]]]]]]]]],
                "textureJoins": ["0x1": ["nodeToken": window.uuidString, "className": "UIWindow", "parentAddress": NSNull()],
                                 "0x2": ["nodeToken": child.uuidString, "className": "UIView", "parentAddress": "0x1"]],
                "textureCapture": ["sameOperationIdentity": true, "status": "collected"]]
    }
    /// What `ViewCaptureSession.capture` returns for that helper result.
    func captured(childAlpha: Double = 0.5) throws -> ViewCaptureResult {
        var content = result(childAlpha: childAlpha)
        content["snapshot"] = try ViewHierarchySnapshot.editable(result: content, target: target.json)
        return try ViewCaptureResult(content)
    }
    /// A typed mutation receipt for `operation`.
    func mutation(_ operation: UUID, status: String = "success", outcome: String = "appliedObserved", before: Any = NSNull(),
                  requested: Any = NSNull(), observed: Any = NSNull(), undo: UUID? = nil, needsRefresh: Bool = false) throws -> ViewMutationResult {
        try ViewMutationResult(["schemaVersion": 2, "status": status, "operationID": operation.uuidString, "mutationOutcome": outcome,
                                "before": before, "requested": requested, "observed": observed, "undoToken": undo?.uuidString as Any? ?? NSNull(),
                                "needsRefresh": needsRefresh, "registryReleased": true,
                                "cleanup": ["detach": "success", "childrenReaped": true, "recovery": ["verified": true]]], operationID: operation)
    }
}

extension XCTestCase {
    /// Asserts that `body` throws exactly `expected`.
    func assertThrows<E: Error & Equatable>(_ expected: E, _ message: String = "", file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        do { try body(); XCTFail("accepted: \(message)", file: file, line: line) }
        catch let actual as E { XCTAssertEqual(actual, expected, message, file: file, line: line) }
        catch { XCTFail("unexpected error \(error): \(message)", file: file, line: line) }
    }
    func assertRejects(_ message: String, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        do { try body(); XCTFail("accepted: \(message)", file: file, line: line) } catch {}
    }
    /// Spins the main run loop until `condition` holds, so main-queue completions can run.
    func waitUntil(_ message: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), "timed out: \(message)", file: file, line: line)
    }
}
