import BrowserKit
import Darwin
import Foundation
import Testing

@Test func locksBothHomesOrNeither() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = BrowserHome(folder: root.appendingPathComponent("a"))
    let b = BrowserHome(folder: root.appendingPathComponent("b"))
    let alias = BrowserHome(folder: root.appendingPathComponent("alias"))
    let owner = try DaemonLocks(home: b)
    try withExtendedLifetime(owner) {
        do {
            _ = try DaemonLocks(home: a, defaultHome: b)
            Issue.record("second home was already held")
        } catch let error as BrowserError {
            #expect(error.kind == .busy)
            #expect(error.message.contains("PID \(getpid())"))
        }
        try FileManager.default.createSymbolicLink(at: alias.folder, withDestinationURL: a.folder)
        let same = try DaemonLocks(home: a, defaultHome: alias)
        _ = withExtendedLifetime(same) {
            #expect(throws: BrowserError.self) { try DaemonLocks(home: a) }
        }
    }
}
