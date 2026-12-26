import Foundation
import HubCore
import Testing

@Test func independentConnectionIDsRoundTrip() throws {
    let first = ConnectionID()
    #expect(first != ConnectionID())
    let data = try JSONEncoder().encode(first)
    #expect(try JSONDecoder().decode(ConnectionID.self, from: data) == first)
}
