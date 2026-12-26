import ABSystem
@testable import BrowserKit
import Darwin
import Foundation
import Testing

private final class DeadlineBundleToken {}

struct BrowserDeadlineTests {
    @Test func heldSectionCannotHideAnOwnedProcessAtQuit() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let area = try BrowserArea(home: BrowserHome(folder: folder), service: nil)
        let fake = Bundle(for: DeadlineBundleToken.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("ab-fake-browser").path
        let null = open("/dev/null", O_RDWR)
        try #require(null >= 0)
        defer { close(null) }
        let child = ChildProcess(pid: try ProcessSpawner.spawn(SpawnRequest(
            executable: fake, arguments: [], environment: ["AB_FAKE_BROWSER_LINGER": "1"],
            descriptorMap: [.init(parent: null, child: 3), .init(parent: null, child: 4)])))
        let exited = DispatchSemaphore(value: 0)
        child.onExit { _ in exited.signal() }
        defer { child.signal(SIGKILL, group: true) }
        try #require(getpgid(child.pid) == child.pid)
        let start = try #require(startIdentity(child.pid))
        try area.engines.lifetime.record(child.pid, start: start)
        try #require(kill(child.pid, SIGSTOP) == 0)
        let done = DispatchSemaphore(value: 0)
        area.engines.section.lock()
        let deadline = DispatchTime.now() + 1.5
        Thread.detachNewThread {
            area.closeSessions(until: deadline)
            done.signal()
        }
        #expect(exited.wait(timeout: deadline) == .success)
        #expect(child.exitStatus == .signaled(signal: SIGKILL))
        #expect(done.wait(timeout: .now()) == .timedOut)
        area.engines.section.unlock()
        #expect(done.wait(timeout: .now() + 2) == .success)
    }

    @Test func importRequiresProductionDefault() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let production = try BrowserSettings(state: folder, isolated: false)
        #expect(production.importsRetiredProfiles)
        #expect(try !BrowserSettings(state: folder, isolated: true).importsRetiredProfiles)
        #expect(try !BrowserSettings(state: folder, isolated: false, override: folder.path).importsRetiredProfiles)
        let explicitHome = try BrowserSettings(state: folder, isolated: false, override: production.home.folder.path)
        #expect(explicitHome.importsRetiredProfiles)
    }
}
