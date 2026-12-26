import ABCore
@testable import AutomatedChromeCLI
import Testing

@Suite struct ViewerHistoryTests {
    @Test func onlyDeniedHistoryIsEmpty() async throws {
        let rows: [Int] = try await TUISessionController.history { () async throws(ABError) in
            throw ABError(.policyBlocked, "denied")
        }
        #expect(rows.isEmpty)
        let failure = await #expect(throws: ABError.self) {
            try await TUISessionController.history { () async throws(ABError) -> [Int] in
                throw ABError(.daemonUnreachable, "disconnected")
            }
        }
        #expect(failure?.code == .daemonUnreachable)
    }
}
