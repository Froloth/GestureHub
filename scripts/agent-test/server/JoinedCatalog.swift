import AutomatedChromeCLI
import Foundation
import GestureAutomationServer
import HubCatalog
import HubList
import HubMCP

/// The app builds the same list. A fresh test connection has no device and never asks this Mac for live state.
enum JoinedCatalog {
    static let list: CombinedList = {
        do {
            return try HostedList.make(appVersion: "test", simulatorHelp: { needs in
                needs.contains(.lease)
                    ? .unavailable(reason: "this connection has no device", cure: "device acquire gives a token")
                    : .unknown
            })
        } catch {
            fail("Cannot assemble the hosted tool list: \(error)")
        }
    }()

    static let served = list.served
    static let catalog = served.catalog
    /// The commands of all programs. Each program has forms that the new list has no entry for.
    static let shells = [catalog, GestureMCPServer.catalog, BrowserHelp.catalog]
}

struct Failed: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum JSON {
    static func text(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failed("Expected a JSON object")
        }
        return object
    }
}
