import XCTest
import Darwin
@testable import ViewInspector

/// Process identity and admission. Every read is replaced, so no real process is inspected except
/// where a test says so, and nothing is launched, attached or signalled.
final class TargetIdentityTests: XCTestCase {
    typealias Identity = ViewTargetIdentity
    typealias Failure = ViewTargetIdentity.Failure
    private let device = Fixture.device

    private func read(_ reads: Identity.Reads = Fixture.sequencedReads(), deviceID: String = Fixture.device) throws -> Identity {
        try offMain { try Identity.read(pid: 123, deviceID: deviceID, reads: reads) }
    }

    func testReadReturnsDeviceLifetimeAndCanonicalPath() throws {
        let value = try read(deviceID: device.lowercased())
        XCTAssertEqual(value, Identity(pid: 123, start: [41, 42], path: "/native/target", deviceID: device))
        // Only the final status decides whether the process is running and untraced.
        XCTAssertNoThrow(try read(Fixture.sequencedReads(statuses: [Fixture.status(state: 4, flags: 2), Fixture.status(state: 3)])))
    }

    func testReadRejectsInvalidRequests() throws {
        assertThrows(Failure.invalidRequest, "invalid device") { _ = try read(deviceID: "wrong") }
        assertThrows(Failure.invalidRequest, "nonpositive PID") {
            _ = try offMain { try Identity.read(pid: 0, deviceID: Fixture.device, reads: Fixture.sequencedReads()) }
        }
        var calls = 0
        let forbidden = Identity.Reads(status: { _ in calls += 1; throw Failure.identityUnknown }, path: { _ in calls += 1; throw Failure.identityUnknown },
                                       arguments: { _ in calls += 1; throw Failure.identityUnknown }, canonicalPath: { _ in calls += 1; throw Failure.identityUnknown })
        XCTAssertTrue(Thread.isMainThread)
        assertThrows(Failure.invalidRequest, "main thread") { _ = try Identity.read(pid: 123, deviceID: device, reads: forbidden) }
        XCTAssertEqual(calls, 0, "the main thread performs no read")
    }

    func testReadDetectsLifetimeAndExecutableChanges() throws {
        assertThrows(Failure.identityChanged, "PID reuse") { _ = try read(Fixture.sequencedReads(statuses: [Fixture.status(), Fixture.status(seconds: 42)])) }
        assertThrows(Failure.identityChanged, "microsecond change") { _ = try read(Fixture.sequencedReads(statuses: [Fixture.status(), Fixture.status(microseconds: 43)])) }
        assertThrows(Failure.identityChanged, "executable change") { _ = try read(Fixture.sequencedReads(paths: ["/before", "/after"], canonical: { $0 })) }
        for bad in [Fixture.status(pid: 124), Fixture.status(seconds: 0), Fixture.status(microseconds: 1_000_000)] {
            assertThrows(Failure.identityUnknown, "invalid initial identity") { _ = try read(Fixture.sequencedReads(statuses: [bad, Fixture.status()])) }
            assertThrows(Failure.identityUnknown, "invalid final identity") { _ = try read(Fixture.sequencedReads(statuses: [Fixture.status(), bad])) }
        }
    }

    func testReadRejectsStoppedTracedAndForeignTargets() throws {
        for state: UInt32 in [0, 1, 4, 5, 6] {
            assertThrows(Failure.targetUnavailable, "state \(state)") { _ = try read(Fixture.sequencedReads(statuses: [Fixture.status(), Fixture.status(state: state)])) }
        }
        assertThrows(Failure.targetUnavailable, "traced") {
            _ = try read(Fixture.sequencedReads(statuses: [Fixture.status(), Fixture.status(flags: UInt32(PROC_FLAG_TRACED))]))
        }
        assertThrows(Failure.targetUnavailable, "another device") {
            _ = try read(Fixture.sequencedReads(bytes: Fixture.arguments(["fixture"], ["SIMULATOR_UDID=00000000-0000-4000-8000-000000000001"])))
        }
    }

    func testDeniedReadsHaveNoFallback() throws {
        var denied = Fixture.sequencedReads(); denied.status = { _ in throw Failure.identityUnknown }
        assertThrows(Failure.identityUnknown, "status") { _ = try read(denied) }
        denied = Fixture.sequencedReads(); denied.path = { _ in throw Failure.identityUnknown }
        assertThrows(Failure.identityUnknown, "path") { _ = try read(denied) }
        denied = Fixture.sequencedReads(); denied.arguments = { _ in throw Failure.identityUnknown }
        assertThrows(Failure.identityUnknown, "environment") { _ = try read(denied) }
        assertThrows(Failure.identityUnknown, "canonical path") { _ = try read(Fixture.sequencedReads(canonical: { _ in throw Failure.identityUnknown })) }
    }

    func testRawReadValidation() throws {
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        XCTAssertNoThrow(try Identity.checkedStatus(Fixture.status(), byteCount: size, pid: 123))
        for count: Int32 in [-1, 0, size - 1, size + 1] {
            assertThrows(Failure.identityUnknown, "status size \(count)") { _ = try Identity.checkedStatus(Fixture.status(), byteCount: count, pid: 123) }
        }
        assertThrows(Failure.identityUnknown, "status for another PID") { _ = try Identity.checkedStatus(Fixture.status(pid: 1), byteCount: size, pid: 123) }

        let path = Array("/fixture\0".utf8)
        XCTAssertEqual(try Identity.pathString(path, length: path.count - 1), "/fixture")
        for count in [-1, 0, path.count, 4096] {
            assertThrows(Failure.identityUnknown, "path length \(count)") { _ = try Identity.pathString(path, length: count) }
        }
        for bytes in [Array("/fixture".utf8), Array("relative\0".utf8), [47, 255, 0], [47, 0, 65, 0]] as [[UInt8]] {
            assertThrows(Failure.identityUnknown, "unterminated, relative or invalid path") { _ = try Identity.pathString(bytes, length: bytes.count - 1) }
        }
        assertThrows(Failure.identityUnknown, "oversized procargs") { _ = try Identity.argumentBytes([0, 0], size: Identity.argumentLimit + 1) }
        assertThrows(Failure.identityUnknown, "count exceeds buffer") { _ = try Identity.argumentBytes([0, 0], size: 3) }
        assertThrows(Failure.identityUnknown, "empty procargs") { _ = try Identity.argumentBytes([0, 0], size: 0) }
    }

    func testDeviceIDComesOnlyFromTheEnvironment() throws {
        XCTAssertEqual(try Identity.deviceID(in: Fixture.arguments() + [0, 0, 0]), device)
        XCTAssertEqual(try Identity.deviceID(in: Fixture.arguments(["fixture"], ["SIMULATOR_UDID=" + device.lowercased()])), device)
        let invalid: [[String]] = [[], ["OTHER_SIMULATOR_UDID=" + device], ["SIMULATOR_UDID=bad"], ["SIMULATOR_UDID=" + device, "SIMULATOR_UDID=" + device],
                                   ["SIMULATOR_UDID={" + device + "}"], ["SIMULATOR_UDID=" + device.replacingOccurrences(of: "-", with: "")], ["SIMULATOR_UDID=" + device + " "]]
        for environment in invalid {
            assertThrows(Failure.identityUnknown, "environment \(environment)") { _ = try Identity.deviceID(in: Fixture.arguments(["fixture"], environment)) }
        }
        assertThrows(Failure.identityUnknown, "argv grants nothing") { _ = try Identity.deviceID(in: Fixture.arguments(["fixture", "SIMULATOR_UDID=" + device], [])) }
        for argc: UInt32 in [0, 65536, UInt32.max] {
            var bytes = Fixture.arguments()
            bytes.replaceSubrange(0..<4, with: (0..<4).map { UInt8((argc >> (8 * $0)) & 255) })
            assertThrows(Failure.identityUnknown, "argc \(argc)") { _ = try Identity.deviceID(in: bytes) }
        }
        let blocks: [[UInt8]] = [[], [1, 0, 0, 0], [1, 0, 0, 0, 0], Array(Fixture.arguments().dropLast()), [1, 0, 0, 0] + Array("/executable".utf8),
                                 Array(repeating: 0, count: Identity.argumentLimit + 1)]
        for bytes in blocks {
            assertThrows(Failure.identityUnknown, "truncated or oversized block") { _ = try Identity.deviceID(in: bytes) }
        }
    }

    func testCanonicalPathNeverInventsAnIdentity() throws {
        let folder = try Fixture.scratch("identity"); defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("target"), alias = folder.appendingPathComponent("alias")
        try Data("owned".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        XCTAssertEqual(try Identity.canonicalPath(alias.path), try Identity.canonicalPath(target.path))
        try FileManager.default.removeItem(at: target)
        assertThrows(Failure.identityUnknown, "deleted target") { _ = try Identity.canonicalPath(target.path) }
        assertThrows(Failure.identityUnknown, "dangling symlink") { _ = try Identity.canonicalPath(alias.path) }
        for invalid in ["relative", "/a\0b", "/" + String(repeating: "a", count: 4096)] {
            assertThrows(Failure.identityUnknown, "invalid input") { _ = try Identity.canonicalPath(invalid) }
        }
    }
}

/// The admission guard: only a user-owned, debug-signed, untraced arm64 Simulator app passes.
final class TargetEligibilityTests: XCTestCase {
    typealias Refusal = ViewTargetEligibility.Refusal

    private func admit(_ reads: ViewTargetEligibility.Reads) throws -> ViewTargetEligibility.Admission {
        try offMain { try ViewTargetEligibility.admit(pid: 123, deviceID: Fixture.device, reads: reads) }
    }

    func testAdmitsDebugSignedUserOwnedSimulatorApp() throws {
        let admission = try admit(Fixture.eligibilityReads())
        XCTAssertEqual(admission.bundleID, Fixture.bundleID)
        XCTAssertEqual(admission.appPath, Fixture.appDirectory)
        XCTAssertEqual(admission.identity, ViewTargetIdentity(pid: 123, start: [41, 42], path: Fixture.appPath, deviceID: Fixture.device))
    }

    func testRefusesAppleBundleIdentifiers() throws {
        for bundleID in ["com.apple.mobilesafari", "com.apple.Preferences", "COM.APPLE.springboard"] {
            assertThrows(Refusal.systemProcess, bundleID) {
                _ = try admit(Fixture.eligibilityReads(info: ["CFBundleExecutable": "Sample", "CFBundleIdentifier": bundleID]))
            }
        }
        // A third-party identifier that merely contains the prefix text is not a system app.
        XCTAssertNoThrow(try admit(Fixture.eligibilityReads(info: ["CFBundleExecutable": "Sample", "CFBundleIdentifier": "dev.example.com.apple.lookalike"])))
    }

    func testRefusesSystemRuntimePathsBeforeReadingTheBundle() throws {
        let runtime = "/Library/Developer/CoreSimulator/Volumes/iOS_24B114/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.2.simruntime/Contents/Resources/RuntimeRoot"
        let paths = [runtime + "/Applications/MobileSafari.app/MobileSafari", runtime + "/System/Library/CoreServices/SpringBoard.app/SpringBoard",
                     "/Users/tester/Library/Developer/CoreSimulator/Cryptex/Images/bundle/RuntimeRoot/usr/libexec/backboardd",
                     "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", "/usr/libexec/sample", "/Applications/Xcode.app/Contents/MacOS/Xcode"]
        for path in paths {
            let bundleReads = Counter()
            assertThrows(Refusal.systemProcess, path) { _ = try admit(Fixture.eligibilityReads(path: path, bundleReads: bundleReads)) }
            XCTAssertEqual(bundleReads.value, 0, "a system path is refused before any bundle or signature read")
            XCTAssertTrue(ViewTargetEligibility.isSystemPath(path))
        }
        XCTAssertFalse(ViewTargetEligibility.isSystemPath(Fixture.appPath))
    }

    func testRefusesAnAlreadyDebuggedProcess() throws {
        let bundleReads = Counter()
        assertThrows(Refusal.alreadyDebugged, "P_TRACED") {
            _ = try admit(Fixture.eligibilityReads(status: Fixture.status(flags: UInt32(PROC_FLAG_TRACED)), bundleReads: bundleReads))
        }
        XCTAssertEqual(bundleReads.value, 0)
        XCTAssertEqual(UInt32(PROC_FLAG_TRACED), 2, "the kernel flag value this guard depends on")
    }

    func testRefusesMissingOrMalformedDebugEntitlement() throws {
        let entitlementSets: [[String: Any]?] = [nil, [:], [ViewTargetEligibility.debugEntitlement: false], [ViewTargetEligibility.debugEntitlement: 1],
                                                 [ViewTargetEligibility.debugEntitlement: "true"], ["get-task-allow": true]]
        for entitlements in entitlementSets {
            assertThrows(Refusal.missingDebugEntitlement, "\(String(describing: entitlements))") {
                _ = try admit(Fixture.eligibilityReads(entitlements: entitlements))
            }
        }
        var unreadable = Fixture.eligibilityReads(); unreadable.entitlements = { _ in throw Refusal.unreadableSignature }
        assertThrows(Refusal.unreadableSignature, "invalid signature") { _ = try admit(unreadable) }
    }

    func testRefusesOtherUsersAndOtherArchitectures() throws {
        assertThrows(Refusal.notUserOwned, "another uid") { _ = try admit(Fixture.eligibilityReads(status: Fixture.status(uid: 0))) }
        assertThrows(Refusal.unsupportedArchitecture, "x86_64 process") { _ = try admit(Fixture.eligibilityReads(cpu: CPU_TYPE_X86_64)) }
        var reads = Fixture.eligibilityReads(hostIsARM64: false)
        var statusReads = 0
        reads.identity.status = { _ in statusReads += 1; return Fixture.status() }
        assertThrows(Refusal.unsupportedArchitecture, "Intel host") { _ = try admit(reads) }
        XCTAssertEqual(statusReads, 0, "an unsupported host reads nothing")
    }

    func testRefusesProcessesThatAreNotInstalledApps() throws {
        assertThrows(Refusal.notAnInstalledApp, "bare tool") { _ = try admit(Fixture.eligibilityReads(path: "/Users/tester/dev/tool")) }
        assertThrows(Refusal.notAnInstalledApp, "app outside a device container") { _ = try admit(Fixture.eligibilityReads(path: "/Users/tester/Build/Sample.app/Sample")) }
        assertThrows(Refusal.notAnInstalledApp, "helper executable inside the app") {
            _ = try admit(Fixture.eligibilityReads(info: ["CFBundleExecutable": "Other", "CFBundleIdentifier": Fixture.bundleID]))
        }
        assertThrows(Refusal.notAnInstalledApp, "no bundle identifier") { _ = try admit(Fixture.eligibilityReads(info: ["CFBundleExecutable": "Sample"])) }
        assertThrows(Refusal.notAnInstalledApp, "unreadable Info.plist") { _ = try admit(Fixture.eligibilityReads(info: nil)) }
    }

    func testIdentityFailuresBecomeTypedRefusals() throws {
        var reads = Fixture.eligibilityReads()
        reads.identity = Fixture.stableReads(bytes: Fixture.arguments(["fixture"], ["SIMULATOR_UDID=00000000-0000-4000-8000-000000000001"]))
        assertThrows(Refusal.identity(.targetUnavailable), "another device") { _ = try admit(reads) }
        reads.identity = Fixture.stableReads(status: Fixture.status(state: 4))
        assertThrows(Refusal.identity(.targetUnavailable), "stopped process") { _ = try admit(reads) }
        reads.identity.status = { _ in throw ViewTargetIdentity.Failure.identityUnknown }
        assertThrows(Refusal.identity(.identityUnknown), "denied status") { _ = try admit(reads) }

        XCTAssertTrue(Thread.isMainThread)
        let bundleReads = Counter()
        assertThrows(Refusal.identity(.invalidRequest), "main thread") {
            _ = try ViewTargetEligibility.admit(pid: 123, deviceID: Fixture.device, reads: Fixture.eligibilityReads(bundleReads: bundleReads))
        }
        assertThrows(Refusal.identity(.invalidRequest), "invalid device") {
            _ = try offMain { try ViewTargetEligibility.admit(pid: 123, deviceID: "wrong", reads: Fixture.eligibilityReads()) }
        }
        XCTAssertEqual(bundleReads.value, 0)
    }

    /// Real reads against this test process: an ordinary macOS process is refused, and nothing is attached.
    func testRealReadsRefuseAnOrdinaryHostProcess() throws {
        let pid = getpid()
        do {
            _ = try offMain { try ViewTargetEligibility.admit(pid: pid, deviceID: Fixture.device) }
            XCTFail("the test runner was admitted as a Simulator app")
        } catch let refusal as Refusal {
            XCTAssertFalse(refusal.description.isEmpty)
            XCTAssertEqual(refusal.errorDescription, refusal.description)
        }
        var info = proc_bsdinfo()
        XCTAssertEqual(proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)), Int32(MemoryLayout<proc_bsdinfo>.size))
        #if arch(arm64)
        XCTAssertEqual(try ViewTargetEligibility.Reads.system.cpuType(pid), CPU_TYPE_ARM64, "the architecture read works on a live process")
        #endif
    }

    /// The signature read uses Security.framework on a file path: no privacy permission and no process access.
    func testSystemSignatureReadReturnsEntitlementsWithoutTheDebugKey() throws {
        let app = "/System/Applications/Calculator.app"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: app), "the system app used as a signed sample is unavailable")
        let entitlements = try XCTUnwrap(try ViewTargetEligibility.Reads.system.entitlements(app), "a signed system app carries entitlements")
        XCTAssertFalse(entitlements.isEmpty)
        XCTAssertNil(entitlements[ViewTargetEligibility.debugEntitlement], "a release-signed system app is never debuggable")
        XCTAssertThrowsError(try ViewTargetEligibility.Reads.system.entitlements("/nonexistent/Sample.app"))
    }

    func testEntryPathRefusalComesOnlyFromTheHelperVerdict() throws {
        XCTAssertEqual(ViewTargetEligibility.entryPathRefusal(in: ["status": "unsafeEntry", "message": "main thread is not idle in a supported startup path"]),
                       .unsupportedEntryPath("main thread is not idle in a supported startup path"))
        XCTAssertEqual(ViewTargetEligibility.entryPathRefusal(in: ["status": "unsupported", "reasonCode": "unsupportedMainEntry"]),
                       .unsupportedEntryPath("unsupportedMainEntry"))
        XCTAssertNil(ViewTargetEligibility.entryPathRefusal(in: ["status": "unsupported", "reasonCode": "other"]))
        XCTAssertNil(ViewTargetEligibility.entryPathRefusal(in: ["status": "success"]))
        let result = try ViewCaptureResult(["status": "unsafeEntry", "message": "refused"])
        XCTAssertEqual(result.entryPathRefusal, .unsupportedEntryPath("refused"))
    }
}
