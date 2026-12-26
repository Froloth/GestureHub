import Darwin
import Foundation
import HubMCP
import Testing

@Test func resolvesInCallerAndFollowsAliases() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let docs = root.appendingPathComponent("Documents", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: docs)
    let paths = HostPaths(directory: root, home: root)
    var request: [String: Any] = ["method": "tools/call", "params": [
        "name": "app", "arguments": ["action": "install", "path": "Documents/Test.app"]
    ] as [String: Any]]
    #expect(paths.resolve(&request))
    let params = try #require(request["params"] as? [String: Any])
    let args = try #require(params["arguments"] as? [String: String])
    #expect(args["path"] == docs.appendingPathComponent("Test.app").path)
    #expect(paths.requiresClient(root.appendingPathComponent("link")))
    #expect(paths.requiresClient(root.appendingPathComponent("Library/Mobile Documents/new")))
}

@Test func removableVolumeUsesCallerExceptAtHome() {
    #expect(HostPaths.removable(flags: UInt32(MNT_REMOVABLE), homeVolume: false))
    #expect(!HostPaths.removable(flags: UInt32(MNT_REMOVABLE), homeVolume: true))
    #expect(!HostPaths.removable(flags: 0, homeVolume: false))
}
