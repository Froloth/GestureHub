import ABCore
import ABProtocol
import Testing

@testable import ABDaemon

/// The router works with the times that the help of the commands names.
@Suite struct CommandWaitTests {
    @Test func theRouterUsesTheSharedTimes() throws {
        #expect(try Router.timeout(nil, for: .pageOpen) == .seconds(30))
        #expect(try Router.timeout(nil, for: .pageClick) == .seconds(10))
        #expect(try Router.timeout(nil, for: .downloadWait) == .seconds(30))
        #expect(try Router.timeout(nil, for: .controlWaitHumanDone) == .seconds(60))
        #expect(try Router.timeout(250, for: .pageOpen) == .milliseconds(250))
        for wrong in [0, -1, 600_001] {
            #expect(throws: ABError.self) { try Router.timeout(wrong, for: .pageOpen) }
        }
        #expect(CommandWait.milliseconds(for: HumanAction.reload) == 30_000)
        #expect(CommandWait.milliseconds(for: HumanAction.dialogAccept) == 10_000)
    }

    @Test(arguments: [(RPCMethod.pageOpen, 30), (.sessionRelaunch, 30), (.pageClick, 10), (.downloadWait, 10)])
    func aHeldBackCommandWaitsAsBefore(method: RPCMethod, seconds: Int) {
        let request = RPCRequest(id: 1, method: method.rawValue, params: nil)
        #expect(Router.leaseWait(for: method, request) == .seconds(seconds))
    }
}
