import AutomatedChromeCLI
package import Foundation
import GestureAutomationServer
import HubCatalog
package import HubMCP

/// Only joined connections use this table. A worker never gets the chance to claim another area's tool.
package struct JoinedRouter: Sendable {
    package enum Decision: Sendable {
        case reply(HubReply)
        case call(CombinedList.Area, Data)
        case ignore
    }

    let list: CombinedList
    let server: Versions
    let client: Versions

    package init(list: CombinedList, server: Versions, client: Versions) {
        self.list = list
        self.server = server
        self.client = client
    }

    package func route(_ request: [String: Any]) -> Decision {
        guard let id = request["id"], !(id is NSNull) else { return .ignore }
        let method = request["method"] as? String ?? ""
        let params = request["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": ["listChanged": true], "experimental": ProgramContract.capability],
                "serverInfo": ["name": "gesturehub", "version": "2.0"], "instructions": list.instructions
            ]
            return answer(id, result)
        case "ping": return answer(id, [:])
        case "tools/list": return answer(id, ["tools": list.tools])
        case "tools/call": return call(id, params)
        default:
            let error: [String: Any] = ["code": -32601, "message": "Method not found: " + method]
            return .reply(HubReply(GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "error": error])))
        }
    }

    private func call(_ id: Any, _ params: [String: Any]) -> Decision {
        guard let tool = params["name"] as? String, !tool.isEmpty,
              let input = (params["arguments"] is NSNull ? [:] : params["arguments"] ?? [:]) as? [String: Any] else {
            return failure(id, "Expected a tool name and an object of arguments.")
        }
        do {
            if tool == "help" {
                return answer(id, ["content": [["type": "text", "text": try list.help(input)]]])
            }
            let area = try list.area(for: tool)
            let action = input["action"] as? String ?? ""
            if list.area(for: tool, action: action) == nil && list.area(for: tool, action: "") == nil {
                _ = try list.served.check(tool, input)
            }
            // A browser generation may start only for a valid call. The other readers own their
            // preprocessing, including simulator documents and the Mac tool's argument notes.
            if area == .browser {
                if action == "command" {
                    _ = try BrowserCommand(input, served: list.served)
                } else {
                    _ = try list.served.check(tool, input)
                }
            }
            var normalized = params
            normalized["arguments"] = input
            return .call(area, GestureMCPServer.encode([
                "jsonrpc": "2.0", "id": id, "method": "tools/call", "params": normalized
            ]))
        } catch {
            let version = client.catalog == server.catalog ? ""
                : " Client \(client.description). Server \(server.description)."
            return failure(id, error.localizedDescription + version)
        }
    }

    private func answer(_ id: Any, _ result: [String: Any]) -> Decision {
        .reply(HubReply(GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "result": result])))
    }

    private func failure(_ id: Any, _ message: String) -> Decision {
        // The call never leaves this router, so it is always the call that is wrong.
        answer(id, ["content": [["type": "text", "text": message]], "isError": true,
                    "structuredContent": ProgramContract.error("invalid_arguments", message)])
    }
}
