@testable import BrowserKit
import Darwin
import Foundation
@testable import HubIPC
import Security
import Testing

/// The stage hook supplies separate signed images. Keep the peer alive until after kernel verification.
/// Without them nothing is proved here, so the row of the peer stands at the test of this process below.
@Test func signedSocketPeer() throws {
    guard let directory = ProcessInfo.processInfo.environment["HUB_PEER_FIXTURES"] else { return }
    let root = URL(fileURLWithPath: directory)
    let reference = root.appendingPathComponent("reference")
    for name in ["copy", "other", "unsigned"] {
        let path = "/tmp/peer-\(UUID().uuidString)"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { close(listener); unlink(path) }
        let bound = socketAddress(URL(fileURLWithPath: path)) { Darwin.bind(listener, $0, $1) }
        try #require(bound == 0 && listen(listener, 1) == 0)
        let child = Process()
        child.executableURL = root.appendingPathComponent(name)
        child.arguments = [path]
        let done = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in done.signal() }
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            #expect(done.wait(timeout: .now() + 5) == .success)
        }
        var item = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        let ready = poll(&item, 1, 3000)
        // Apple Silicon may kill the unsigned executable before main.
        if name == "unsigned", ready == 0, !child.isRunning {
            #expect(child.terminationStatus != 0)
            continue
        }
        try #require(ready == 1)
        let client = accept(listener, nil, nil)
        try #require(client >= 0)
        defer { close(client) }
        let pid = try? FrameChannel.verifiedPeer(of: client, allowing: [reference])
        #expect(pid == (name == "copy" ? child.processIdentifier : nil))
        if name == "copy" {
            #expect(throws: (any Error).self) {
                try FrameChannel.verifiedPeer(of: client, allowing: [reference], identifier: "test.peer.other")
            }
            #expect(try FrameChannel.verifiedPeer(of: client, allowing: [root.appendingPathComponent("other"), reference]) == pid)
        }
        #expect((refusal(of: client, host: reference.path) == nil) == (name == "copy"))
    }
}

@Test("browser-host-peer error: team") func peerTeamCannotSubstituteAnotherIdentifier() {
    let identifier = kSecCodeInfoIdentifier as String, team = kSecCodeInfoTeamIdentifier as String
    let expected = [identifier: "test.peer.expected", team: "fixture"]
    let other = [identifier: "test.peer.other", team: "fixture"]
    #expect(!FrameChannel.matchesSigningInfo(other, reference: expected, identifier: nil, appleAnchor: { true }))
    #expect(!FrameChannel.matchesSigningInfo(expected, reference: expected, identifier: nil, appleAnchor: { false }))
    #expect(FrameChannel.matchesSigningInfo(expected, reference: expected, identifier: nil, appleAnchor: { true }))
}

/// This process is at the other end of the socket. A host that is another program refuses it, also without the fixtures.
@Test("browser-host-peer error: socket") func browserPeerKeepsPathCompatibilityDuringReplacement() throws {
    var pair = [Int32](repeating: -1, count: 2)
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
    defer { close(pair[0]); close(pair[1]) }
    let host = try #require(executablePath(of: getpid()))
    #expect(refusal(of: pair[0], host: host) == nil)
    #expect(refusal(of: pair[0], host: "/bin/ls") == host)
    let other = URL(fileURLWithPath: "/bin/ls")
    #expect(throws: (any Error).self) { try FrameChannel.verifiedPeer(of: pair[0], allowing: [other]) }
    #expect(try FrameChannel.verifiedPeer(of: pair[0], allowing: [other, URL(fileURLWithPath: host)]) == getpid())
}
