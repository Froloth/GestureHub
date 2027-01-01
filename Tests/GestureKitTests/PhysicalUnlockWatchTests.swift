import Testing
@testable import PhysicalDeviceKit

@Suite struct PhysicalUnlockWatchTests {
    private final class Fixture {
        var time = 100.0, locked = false, failing = false, probes = 0
        var jobs: [() -> Void] = []
        lazy var watch = PhysicalUnlockWatch(now: { self.time }, schedule: { _, job in self.jobs.append(job) }) {
            self.probes += 1
            if self.failing { throw PhysicalDeviceError.lockStateUnknown }
            return self.locked
        }
        func runJob() { if !jobs.isEmpty { jobs.removeFirst()() } }
    }

    @Test func freshAnswerSkipsTheProbeAndAnOldOneDoesNot() throws {
        let f = Fixture()
        try f.watch.requireUnlocked()
        f.time += 3
        try f.watch.requireUnlocked()
        #expect(f.probes == 1)
        f.time += 0.1
        try f.watch.requireUnlocked()
        #expect(f.probes == 2)
        #expect(f.jobs.count == 1)  // one refresh loop, however many inputs
    }

    @Test func lockedDeviceIsRefusedAfterTheNextRefresh() throws {
        let f = Fixture()
        try f.watch.requireUnlocked()
        f.time += 1
        f.locked = true
        f.runJob()
        #expect(throws: PhysicalDeviceError.locked) { try f.watch.requireUnlocked() }
        #expect(f.jobs.isEmpty)
        f.locked = false
        try f.watch.requireUnlocked()
        #expect(f.jobs.count == 1)
    }

    @Test func failedProbeNeverCountsAsUnlocked() throws {
        let f = Fixture()
        try f.watch.requireUnlocked()
        f.failing = true
        f.runJob()
        #expect(throws: PhysicalDeviceError.lockStateUnknown) { try f.watch.requireUnlocked() }
    }

    @Test func refreshStopsWithoutInput() throws {
        let f = Fixture()
        try f.watch.requireUnlocked()
        f.time += 31
        f.runJob()
        #expect(f.probes == 1 && f.jobs.isEmpty)
        try f.watch.requireUnlocked()
        #expect(f.probes == 2 && f.jobs.count == 1)
    }

    @Test func ageCountsFromTheStartOfTheProbe() throws {
        let f = Fixture()
        var slow = true
        let watch = PhysicalUnlockWatch(now: { f.time }, schedule: { _, _ in }) {
            f.probes += 1
            if slow { f.time += 4 }
            return false
        }
        try watch.requireUnlocked()
        slow = false
        try watch.requireUnlocked()
        #expect(f.probes == 2)
    }

    @Test func anOlderAnswerDoesNotReplaceANewerOne() throws {
        let f = Fixture()
        var overtake: (() -> Void)?
        var locked = false
        var watch: PhysicalUnlockWatch!
        watch = PhysicalUnlockWatch(now: { f.time }, schedule: { _, job in f.jobs.append(job) }) {
            let answer = locked
            if let run = overtake { overtake = nil; run() }
            return answer
        }
        try watch.requireUnlocked()
        f.time += 2
        // The refresh asks while the device is unlocked. Before it answers, a newer question finds the device locked.
        overtake = {
            f.time += 1.5
            locked = true
            #expect(throws: PhysicalDeviceError.locked) { try watch.requireUnlocked() }
        }
        f.runJob()
        #expect(throws: PhysicalDeviceError.locked) { try watch.requireUnlocked() }
    }

    @Test(arguments: [true, false])
    func anInputWaitingForAnOlderProbeGetsTheAnswerOfTheNewerOne(failing: Bool) throws {
        let f = Fixture()
        var overtake: (() -> Void)?
        var error: PhysicalDeviceError?
        let watch = PhysicalUnlockWatch(now: { f.time }, schedule: { _, job in f.jobs.append(job) }) {
            let answer = error
            if let run = overtake { overtake = nil; run() }
            if let answer { throw answer }
            return false
        }
        try watch.requireUnlocked()
        f.time += 3.1
        let newer: PhysicalDeviceError = failing ? .lockStateUnknown : .locked
        overtake = {
            f.time += 0.4
            error = newer
            f.runJob()
        }
        #expect(throws: newer) { try watch.requireUnlocked() }
    }
}
