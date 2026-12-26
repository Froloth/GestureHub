import Foundation
@testable import gesturectl
import HubCatalog
import HubIPC
import HubMCP
@testable import HubServer
import MacControl
import Testing

/// What a person or an agent reads when Mac control does not start.
struct MacAdviceTests {
    private static let old = LegacyDaemonGuard.Failure.running(42, program: "/old/mac-cu")
    private static let cure = "Quit it with `/old/mac-cu --quit-daemon`, then try again."

    /// The app runs and refuses. Its own words are the cure.
    @Test func aRefusalOfTheAppAdvisesNoInstallation() {
        let refusal = HostFailure.refused(Self.old.localizedDescription)
        #expect(MacClient.advice(refusal) == "The old mac-cu daemon (PID 42) is running. " + Self.cure)
        for state in ["not answering", "out of date"] {
            let text = MacClient.advice(HostFailure.unavailable("GestureHub is \(state)."))
            #expect(text == "GestureHub is \(state). Quit and reopen GestureHub.")
        }
    }

    @Test func aMissingAppIsInstalled() {
        #expect(MacClient.advice(HostFailure.unavailable(MacClient.cure)) == MacClient.cure)
        let other = "No compatible GestureHub in the selected state folder"
        #expect(MacClient.advice(HostFailure.unavailable(other)) == other + ". " + MacClient.cure)
        #expect(MacClient.cure.contains("Install GestureHub"))
    }

    /// The joined tool list says the same.
    @Test func theToolSaysHowToQuitTheOldDaemon() throws {
        var pair = [Int32](repeating: 0, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let channel = FramedChannels.adopt(input: pair[0], output: pair[0])
        let peer = FramedChannels.adopt(input: pair[1], output: pair[1])
        defer { channel.close(); peer.close() }
        let mac = JoinedMac(calls: JoinedCalls(channel)) { _, _ in throw Self.old }
        defer { mac.close() }
        #expect(mac.live([]) == .unavailable(
            reason: "Mac control is not running: The old mac-cu daemon (PID 42) is running", cure: Self.cure
        ))
    }
}
