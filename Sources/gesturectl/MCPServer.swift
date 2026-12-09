import Foundation
import GestureKit

/// `gesturectl mcp [--legacy-tools]`: stdio MCP server. The engine lives in GestureKit (`GestureMCPServer`) so tests
/// can drive it; this wrapper only wires the CLI owner name and the tool-set choice.
enum MCPServer {
    static func run(hub: SimulatorHub, owner: String, legacyTools: Bool, autoLaunchApp: Bool = true) throws {
        try GestureMCPServer(hub: hub, owner: owner, legacyTools: legacyTools).run(autoLaunchApp: autoLaunchApp)
    }
}
