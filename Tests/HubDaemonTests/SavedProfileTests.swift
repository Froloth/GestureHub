import ABChromium
import ABCore
import ABProtocol
import BrowserKit
import Foundation
import Synchronization
import Testing

@testable import HubDaemon

@Suite(.serialized) struct SavedProfileTests {
    /// `browserctl session open --profile private` saves a profile with that name. It is not the temporary one.
    @Test func aSavedProfileNamedPrivateIsNotTemporary() throws {
        let own = try #require(ChromiumBackendRoute.executablePath(of: getpid()))
        let backend = FakeBackend(), engine = AutomatedChromeEngine(backend: backend)
        let route = ChromiumBackendRoute(chrome: engine, environment: [BrowserLocator.environmentKey: own],
                                         home: "/nonexistent")
        func call(_ profile: String?) throws {
            var args: [String: Any] = ["session": "work"]
            args["profile"] = profile
            _ = try route.engine(action: "tabs", args: args)
        }
        func open(_ profile: JSONValue?) {
            let browser: JSONValue = ["pid": .number(Double(getpid())), "headless": true]
            var row: [String: JSONValue] = ["id": "work", "browser": browser]
            row["profile"] = profile
            backend.sessions.withLock { $0 = [.object(row)] }
        }
        open("private")
        let refusal = #expect(throws: BrowserError.self) { try call("private") }
        #expect(refusal?.message.contains("a saved profile with the name \"private\", which stays after quit") == true)
        #expect(refusal?.code == "invalid_arguments")
        #expect(throws: Never.self) { try call(nil) }
        open(nil)
        #expect(throws: Never.self) { try call("private") }
        let other = #expect(throws: BrowserError.self) { try call("shop") }
        #expect(other?.message.contains("uses profile private;") == true)
        open("shop")
        #expect(throws: Never.self) { try call("shop") }
        #expect(throws: BrowserError.self) { try call("private") }
    }
}
