import XCTest
import CryptoKit
import Darwin
@testable import ViewInspector

/// The bundled helper: where it is found, what its Python side accepts from the Swift side, and how
/// the real helper refuses a target. Python runs under the watchdog with `-I -B`; nothing attaches
/// to a process and no Simulator is involved.
final class HelperResourceTests: XCTestCase {
    private static let probe = #"""
    import json, sys
    sys.path.insert(0, sys.argv[1])
    import edit_backend, resident_protocol
    wires = json.loads(sys.argv[2])
    out = {"wireSize": resident_protocol.WIRE.size, "contracts": {}, "frames": {}, "entries": {}}
    for name, wire in wires.items():
        try:
            norm = edit_backend.contract(wire)
            out["contracts"][name] = "accepted"
            frame, digest = resident_protocol.encode(norm, "/image/gesturehub-resident-v2.dylib", "11111111-2222-4333-8444-555555555555")
            out["frames"][name] = {"hex": frame.hex(), "digest": digest}
        except Exception as error:
            out["contracts"][name] = "rejected: " + str(error)[:200]

    exe = "/Devices/D/data/Containers/Bundle/Application/A/Sample.app/Sample"
    rt = "/Library/Developer/CoreSimulator/Volumes/iOS/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS.simruntime/Contents/Resources/RuntimeRoot"
    fw = rt + "/System/Library/"
    kernel, cf = rt + "/usr/lib/system/libsystem_kernel.dylib", fw + "Frameworks/CoreFoundation.framework/CoreFoundation"
    uikit, gs = fw + "PrivateFrameworks/UIKitCore.framework/UIKitCore", fw + "PrivateFrameworks/GraphicsServices.framework/GraphicsServices"
    def f(name, module, **extra): return dict(function=name, module=module, **extra)
    idle = [f("mach_msg2_trap", kernel), f("mach_msg2_internal", kernel), f("mach_msg_overwrite", kernel), f("mach_msg", kernel),
            f("__CFRunLoopServiceMachPort", cf), f("__CFRunLoopRun", cf), f("CFRunLoopRunSpecific", cf),
            f("GSEventRunModal", gs), f("-[UIApplication _run]", uikit), f("UIApplicationMain", uikit)]
    loader = [f("start_sim", rt + "/usr/lib/dyld_sim"), f("start", "/usr/lib/dyld")]
    c_main = idle + [f("main", exe)] + loader
    out["entries"]["cMain"] = edit_backend.safe_entry(c_main, exe, rt)

    host_kernel = "/usr/lib/system/libsystem_kernel.dylib"
    entry = "static Sample.SampleApp.$main() -> ()"
    symbol = {"name": entry, "module": exe, "mangled": "$s6Sample0A3AppV5$mainyyFZ", "start": 4096, "pc": 4100, "end": 4200}
    swiftui = ([f(n, host_kernel) for n in ("mach_msg2_trap", "mach_msg2_internal", "mach_msg_overwrite", "mach_msg")]
               + [f(n, cf) for n in ("__CFRunLoopServiceMachPort", "__CFRunLoopRun", "_CFRunLoopRunSpecificWithOptions")]
               + [f("GSEventRunModal", gs), f("UIApplicationMain", uikit)]
               + [f(n, fw + "Frameworks/SwiftUI.framework/SwiftUI") for n in edit_backend.SWIFTUI_STARTUP]
               + [f(entry, exe, symbol=symbol), f("main", exe)] + loader)
    out["entries"]["swiftUIApp"] = edit_backend.safe_entry(swiftui, exe, rt)

    # Startup paths that are not a C main or the standard SwiftUI App.main().
    delegate_main = idle + [f("static Sample.AppDelegate.main() -> ()", exe), f("static Sample.AppDelegate.$main() -> ()", exe), f("main", exe)] + loader
    out["entries"]["uiApplicationMainAttribute"] = edit_backend.safe_entry(delegate_main, exe, rt)
    out["entries"]["mainInAnotherImage"] = edit_backend.safe_entry(idle + [f("main", exe + ".debug.dylib")] + loader, exe, rt)
    out["entries"]["busyMainThread"] = edit_backend.safe_entry([f("-[SampleView layoutSubviews]", exe)] + c_main[1:], exe, rt)
    out["entries"]["appFrameInsideRunLoop"] = edit_backend.safe_entry(idle[:7] + [f("sampleCallback", exe)] + idle[7:] + [f("main", exe)] + loader, exe, rt)
    out["entries"]["noUIApplicationMain"] = edit_backend.safe_entry(idle[:9] + [f("main", exe)] + loader, exe, rt)
    out["entries"]["tooShort"] = edit_backend.safe_entry(c_main[:5], exe, rt)
    wrong_symbol = dict(symbol, module=exe + ".other")
    out["entries"]["swiftUIForeignEntry"] = edit_backend.safe_entry(swiftui[:12] + [f(entry, exe, symbol=wrong_symbol)] + swiftui[13:], exe, rt)
    out["entries"]["swiftUICustomRunner"] = edit_backend.safe_entry(swiftui[:9] + [f("Sample.customRun() -> ()", exe)] + swiftui[10:], exe, rt)
    print(json.dumps(out))
    """#

    private func resources() throws -> ViewCaptureResources { try ViewCaptureResources.locate(override: nil, mainBundle: Bundle(for: Self.self)) }

    /// Runs `python3 -I -B -c <code>` under the watchdog and returns its JSON output.
    private func python(_ code: String, _ arguments: [String]) throws -> [String: Any] {
        let folder = try Fixture.scratch("python"); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("stdout").path
        let descriptor = open(file, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        XCTAssertGreaterThanOrEqual(descriptor, 0); defer { close(descriptor) }
        let outcome = try offMain(timeout: 120) {
            try ProcessWatchdog.run(executable: "/usr/bin/xcrun", arguments: ["python3", "-I", "-B", "-c", code] + arguments,
                                    environment: ViewCaptureSession.helperEnvironment(), standardOutput: descriptor,
                                    limits: .init(deadline: 90, terminationGrace: 3))
        }
        try XCTSkipIf(outcome.exitStatus == 127 || outcome.exitStatus == 72, "xcrun python3 is unavailable on this machine")
        XCTAssertTrue(outcome.isClean, "\(outcome)")
        XCTAssertEqual(outcome.exitStatus, 0, (try? String(contentsOfFile: file, encoding: .utf8)) ?? "")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])
    }

    // MARK: Locating the resources

    func testPackageBundleCarriesTheWholeHelperDirectory() throws {
        let found = try resources()
        let expected = ["capture.py", "collect.expr", "edit.expr", "edit_backend.py", "imports.h", "operation.inc", "recording_preparation.py",
                        "resident.h", "resident.mm", "resident_protocol.py", "resident_support.py", "resident_transport.py", "SwiftUIBridge.swift",
                        "swiftui-scheduling.h", "swiftui_graph.py", "swiftui_product.py", "build_resident.py"]
        let present = Set(try FileManager.default.contentsOfDirectory(atPath: found.directory.path))
        XCTAssertTrue(present.isSuperset(of: expected), "missing: \(Set(expected).subtracting(present))")
        XCTAssertEqual(found.directory.lastPathComponent, ViewCaptureResources.directoryName)
        XCTAssertFalse(found.isResidentBuilt, "the package ships sources only; the resident image is built by the host")
        XCTAssertFalse(present.contains("__pycache__"), "no interpreter cache is shipped")
        XCTAssertTrue(present.allSatisfy { !$0.hasSuffix(".pyc") && !$0.hasSuffix(".dylib") })
    }

    func testLookupOrderAndExecutableAdjacentFallback() throws {
        let root = try Fixture.scratch("resources"); defer { try? FileManager.default.removeItem(at: root) }
        func make(_ path: String, built: Bool) throws -> URL {
            let folder = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("# stub".utf8).write(to: folder.appendingPathComponent("capture.py"))
            if built {
                try JSONSerialization.data(withJSONObject: ["image": "gesturehub-resident-v2.dylib"]).write(to: folder.appendingPathComponent("resident-build.json"))
                try Data().write(to: folder.appendingPathComponent("gesturehub-resident-v2.dylib"))
            }
            return folder
        }
        let override = try make("override/view-capture", built: false)
        let adjacent = try make("bin/view-capture", built: true)
        let tool = root.appendingPathComponent("bin/gesturectl").path
        let empty = Bundle(for: Self.self)

        let candidates = ViewCaptureResources.candidates(override: override, mainBundle: empty, executable: tool)
        XCTAssertEqual(candidates.first?.path, override.path, "an explicit override is tried first")
        let adjacentIndex = try XCTUnwrap(candidates.firstIndex { $0.resolvingSymlinksInPath().path == adjacent.resolvingSymlinksInPath().path })
        XCTAssertEqual(candidates.last?.lastPathComponent, "view-capture")
        XCTAssertLessThan(adjacentIndex, candidates.count - 1, "the directory next to the executable is tried before the package bundle")

        XCTAssertEqual(try ViewCaptureResources.locate(override: override, mainBundle: empty, executable: root.appendingPathComponent("elsewhere/tool").path).directory.path, override.path)
        let preferred = try ViewCaptureResources.locate(override: override, mainBundle: empty, executable: tool)
        XCTAssertEqual(preferred.directory.resolvingSymlinksInPath().path, adjacent.resolvingSymlinksInPath().path, "a directory with a built resident image wins")
        XCTAssertTrue(preferred.isResidentBuilt)

        try JSONSerialization.data(withJSONObject: ["image": "../outside.dylib"]).write(to: adjacent.appendingPathComponent("resident-build.json"))
        XCTAssertFalse(ViewCaptureResources(directory: adjacent).isResidentBuilt, "a manifest that points outside its directory is not a build")
        XCTAssertThrowsError(try ViewCaptureResources(directory: override).buildResident(into: adjacent), "an existing destination is never overwritten")
    }

    /// Compiles and ad-hoc signs the resident image for the iOS Simulator SDK (a few seconds). It only
    /// runs compilers and `codesign`: nothing is booted, installed or launched.
    func testResidentImageBuildsUnderTheWatchdog() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/usr/bin/xcrun"), "Xcode command line tools are unavailable")
        let sdk = Process(); sdk.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); sdk.arguments = ["--sdk", "iphonesimulator", "--show-sdk-path"]
        sdk.standardOutput = FileHandle.nullDevice; sdk.standardError = FileHandle.nullDevice
        try sdk.run(); sdk.waitUntilExit()
        try XCTSkipUnless(sdk.terminationStatus == 0, "the iOS Simulator SDK is not installed")
        let scratch = try Fixture.scratch("resident"); defer { try? FileManager.default.removeItem(at: scratch) }
        let destination = scratch.appendingPathComponent("view-capture"), source = try resources()
        let built = try offMain(timeout: 400) { try source.buildResident(into: destination) }
        XCTAssertTrue(built.isResidentBuilt)
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: destination.appendingPathComponent(ViewCaptureResources.residentManifest))) as? [String: Any])
        XCTAssertEqual(manifest["image"] as? String, "gesturehub-resident-v2.dylib")
        XCTAssertEqual(manifest["abi"] as? Int, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("capture.py").path), "the built directory is self-contained")
        XCTAssertFalse(source.isResidentBuilt, "the package resources are not modified by a build")
        XCTAssertThrowsError(try offMain { try source.buildResident(into: destination) }, "an existing destination is never overwritten")
    }

    // MARK: Swift requests against the Python contract

    func testPythonContractAcceptsSwiftFramesAndEncodesTheResidentFrame() throws {
        let fixture = EditableCapture(target: ViewCaptureTarget(pid: 42, start: [100, 123], path: "/not-an-app", deviceID: Fixture.device))
        let context = ViewEditingContext(target: fixture.target, ownerID: fixture.owner, inspectionID: fixture.inspection, targetEpoch: fixture.epoch, captureID: fixture.capture)
        let identity = ViewEditIdentity(editToken: fixture.child, expectedParentToken: fixture.window, expectedWindowToken: fixture.window, expectedClass: "UIView")
        let edit = try ViewCaptureWire.edit(ViewEditRequest(context: context, identity: identity, expected: .hidden(false), value: .hidden(true), sequence: 2))
        var numericHidden = edit; numericHidden["value"] = 1
        var validation = edit; validation["validationOnly"] = true
        var extraField = edit; extraField["address"] = "0x1"
        var alphaOutOfRange = try ViewCaptureWire.edit(ViewEditRequest(context: context, identity: identity, expected: .alpha(1), value: .alpha(0.5), sequence: 2))
        alphaOutOfRange["value"] = 1.5
        let wires: [String: Any] = [
            "capture": try ViewCaptureWire.capture(ViewEditableCaptureRequest(target: fixture.target)),
            "refresh": try ViewCaptureWire.capture(ViewEditableCaptureRequest(target: fixture.target, replacing: context)),
            "editHidden": edit,
            "editAlpha": try ViewCaptureWire.edit(ViewEditRequest(context: context, identity: identity, expected: .alpha(1), value: .alpha(0.5), sequence: 2)),
            "revert": try ViewCaptureWire.revert(ViewRevertRequest(context: context, undoToken: UUID(), sequence: 3)),
            "release": try ViewCaptureWire.release(ViewReleaseRequest(context: context, reason: .close, sequence: 4)),
            "numericHidden": numericHidden, "validation": validation, "extraField": extraField, "alphaOutOfRange": alphaOutOfRange]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: wires), as: UTF8.self)
        let out = try python(Self.probe, [try resources().directory.path, json])

        XCTAssertEqual(out["wireSize"] as? Int, 2325, "fixed header of the resident request frame")
        let contracts = try XCTUnwrap(out["contracts"] as? [String: String])
        for name in ["capture", "refresh", "editHidden", "editAlpha", "revert", "release"] {
            XCTAssertEqual(contracts[name], "accepted", "the helper accepts the \(name) request Swift builds")
        }
        for name in ["numericHidden", "validation", "extraField", "alphaOutOfRange"] {
            XCTAssertTrue(contracts[name]?.hasPrefix("rejected") == true, "\(name): \(contracts[name] ?? "missing")")
        }

        let frames = try XCTUnwrap(out["frames"] as? [String: [String: String]])
        XCTAssertEqual(Set(frames.keys), ["capture", "refresh", "editHidden", "editAlpha", "revert", "release"], "rejected requests are never framed")
        let frame = try XCTUnwrap(frames["editHidden"]), hex = try XCTUnwrap(frame["hex"])
        var bytes = [UInt8](); bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex { let next = hex.index(index, offsetBy: 2); bytes.append(try XCTUnwrap(UInt8(hex[index..<next], radix: 16))); index = next }
        XCTAssertGreaterThan(bytes.count, 2325)
        XCTAssertEqual(Array(bytes.prefix(8)), Array("GHVRP2".utf8) + [0, 0], "frame magic")
        func word(_ offset: Int) -> UInt64 { (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + $1]) << (8 * UInt64($1)) } }
        XCTAssertEqual(word(8), 2, "ABI version")
        XCTAssertEqual(word(16), 42, "target PID")
        XCTAssertEqual([word(24), word(32)], [100, 123], "target start time")
        XCTAssertEqual(word(40), 2, "sequence")
        XCTAssertEqual(word(56), UInt64(bytes.count - 2325), "payload length")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bytes[2325...])) as? [String: Any])
        XCTAssertEqual(payload["kind"] as? String, "edit")
        XCTAssertEqual(payload["value"] as? Bool, true)
        XCTAssertEqual(payload["nodeToken"] as? String, fixture.child.uuidString)
        let digest = SHA256.hash(data: Data(bytes[..<(2325 - 65)]) + Data(bytes[2325...])).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(frame["digest"], digest, "the frame digest covers the header and the payload")
        XCTAssertEqual(String(decoding: bytes[(2325 - 65)..<(2325 - 1)], as: UTF8.self), digest, "and is carried in the header")
    }

    func testEntryGuardAdmitsOnlyCMainAndStandardSwiftUIStartup() throws {
        let out = try python(Self.probe, [try resources().directory.path, "{}"])
        let entries = try XCTUnwrap(out["entries"] as? [String: Bool])
        XCTAssertEqual(entries["cMain"], true, "C main → UIApplicationMain, idle in the run loop")
        XCTAssertEqual(entries["swiftUIApp"], true, "standard SwiftUI App.main() startup, idle in the run loop")
        let refused = ["uiApplicationMainAttribute", "mainInAnotherImage", "busyMainThread", "appFrameInsideRunLoop", "noUIApplicationMain",
                       "tooShort", "swiftUIForeignEntry", "swiftUICustomRunner"]
        for name in refused { XCTAssertEqual(entries[name], false, "\(name) must be refused") }
        XCTAssertEqual(entries.count, refused.count + 2, "every case was evaluated")
    }

    // MARK: Resident export check

    /// Fake LLDB symbol contexts for `verify_resident_exports`. The real image exports
    /// `gesturehub_resident_submit_v2` and also contains a non-external C++ lambda whose demangled name starts
    /// with the same prefix (`nm -m`: `non-external __ZZ29gesturehub_resident_submit_v2ENK3$_0clEib`).
    private static let exportProbe = #"""
    import json, sys
    from pathlib import Path
    sys.path.insert(0, sys.argv[1])
    import resident_transport as t
    image, uuid = sys.argv[2], "11111111-2222-4333-8444-555555555555"
    class Spec:
        def __init__(self, path): self.path = path
        def __str__(self): return self.path
    class Module:
        def __init__(self, u, path): self.u, self.path = u, path
        def GetUUIDString(self): return self.u
        def GetFileSpec(self): return Spec(self.path)
    class Named:
        def __init__(self, name, valid=True, external=True): self.name, self.valid, self.external = name, valid, external
        def GetName(self): return self.name if self.valid else None
        def IsValid(self): return self.valid
        def IsExternal(self): return self.external
    class Ctx:
        def __init__(self, name, external, u=uuid, path=image):
            self.symbol, self.module = Named(name, True, external), Module(u, path)
        def GetSymbol(self): return self.symbol
        def GetFunction(self): return Named(None, False)
        def GetModule(self): return self.module
    class List:
        def __init__(self, items): self.items = items
        def GetSize(self): return len(self.items)
        def GetContextAtIndex(self, i): return self.items[i]
    class Target:
        def __init__(self, items): self.items = items
        def FindGlobalFunctions(self, prefix, limit, match): return List(self.items)
    class LLDB: eMatchTypeStartsWith = 2
    entry, lam = "gesturehub_resident_submit_v2", "gesturehub_resident_submit_v2::$_0::operator()(int, bool) const"
    cases = {
        "notLoaded": [],
        "loadedWithLambda": [Ctx(entry, True), Ctx(lam, False)],
        "secondExport": [Ctx(entry, True), Ctx("gesturehub_resident_submit_v3", True)],
        "otherImage": [Ctx(entry, True, path=image + ".old")],
        "otherUUID": [Ctx(entry, True, u="99999999-2222-4333-8444-555555555555")],
    }
    out = {}
    for name, items in cases.items():
        try: t.verify_resident_exports(Target(items), LLDB, image, uuid); out[name] = "accepted"
        except RuntimeError as e: out[name] = "refused: " + str(e)
    print(json.dumps(out))
    """#

    /// Regression: after a capture loaded the resident image, every edit, restore and release was refused with
    /// "duplicate/unknown resident exports" because the non-external lambda counted as a second export
    /// (iPhone 18 Pro Simulator, iOS 27.2 24B114, live run for #23).
    func testResidentExportCheckIgnoresNonExternalSymbols() throws {
        let image = try Fixture.scratch("export-check").appendingPathComponent("gesturehub-resident-v2.dylib")
        defer { try? FileManager.default.removeItem(at: image.deletingLastPathComponent()) }
        let out = try python(Self.exportProbe, [try resources().directory.path, image.path])
        XCTAssertEqual(out["notLoaded"] as? String, "accepted")
        XCTAssertEqual(out["loadedWithLambda"] as? String, "accepted", "the lambda inside the entry is not an export")
        XCTAssertEqual(out["secondExport"] as? String, "refused: duplicate/unknown resident exports; target restart required")
        XCTAssertEqual(out["otherImage"] as? String, "refused: unknown resident ABI/image; no second load; target restart required")
        XCTAssertEqual(out["otherUUID"] as? String, "refused: unknown resident ABI/image; no second load; target restart required")
    }

    // MARK: The real helper

    /// The packaged helper, started through the production session and watchdog. Without a built
    /// resident image it refuses before it looks at any process, and it leaves no child behind.
    func testRealHelperRefusesWithoutDispatchingAnything() throws {
        let scratch = try Fixture.scratch("real-helper"); defer { try? FileManager.default.removeItem(at: scratch) }
        let found = try resources()
        let session = ViewCaptureSession(resources: { found }, limits: .init(deadline: 90, terminationGrace: 3), scratchRoot: scratch)
        let fixture = EditableCapture(target: ViewCaptureTarget(pid: 42, start: [100, 123], path: "/not-an-app", deviceID: Fixture.device))
        let context = ViewEditingContext(target: fixture.target, ownerID: fixture.owner, inspectionID: fixture.inspection, targetEpoch: fixture.epoch, captureID: fixture.capture)
        let identity = ViewEditIdentity(editToken: fixture.child, expectedParentToken: fixture.window, expectedWindowToken: fixture.window, expectedClass: "UIView")

        let capture = try offMain(timeout: 120) { try session.capture(ViewEditableCaptureRequest(target: fixture.target)) }
        try XCTSkipIf(capture.status == .cleanupFailed && (capture.content["message"] as? String)?.contains("Invalid view capture helper response") == true,
                      "xcrun python3 is unavailable on this machine")
        XCTAssertEqual(capture.status, .unsupported, "\(capture.content)")
        XCTAssertEqual(capture.content["neverDispatched"] as? Bool, true)
        XCTAssertNil(capture.content["snapshot"])
        XCTAssertNil(capture.entryPathRefusal, "a missing resident image is not an entry-path verdict")
        XCTAssertNil(capture.content["hostReapedChildren"], "the helper left no child for the watchdog to remove")

        let operation = UUID()
        let edit = try offMain(timeout: 120) {
            try session.edit(ViewEditRequest(context: context, identity: identity, expected: .hidden(false), value: .hidden(true), operationID: operation, sequence: 2))
        }
        XCTAssertEqual(edit.status, .unsupported)
        XCTAssertEqual(edit.mutationOutcome, .notEntered, "nothing was written to any process")
        XCTAssertEqual(edit.operationID, operation)
        XCTAssertNil(edit.undoToken)

        for content in [capture.content, edit.content] {
            let folder = URL(fileURLWithPath: try XCTUnwrap(content["evidenceDirectory"] as? String))
            XCTAssertEqual(folder.deletingLastPathComponent().resolvingSymlinksInPath().path, scratch.resolvingSymlinksInPath().path, "evidence stays under the configured scratch root")
            let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("request.json"))) as? [String: Any])
            XCTAssertEqual(wire["schemaVersion"] as? Int, 2)
            XCTAssertEqual(wire["validationOnly"] as? Bool, false)
            XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        }
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: found.directory.path).contains("__pycache__"), "running the helper writes no interpreter cache into the resources")
    }
}
