import ABCDP
@testable import ABChromium
import ABCore
import Foundation
import Testing

@Suite struct DownloadDestinationTests {
    @Test("browser-R1 cross-volume staging") func publishesOnlyTheCompletedCopy() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let output = root.appendingPathComponent("output")
        try Data("old".utf8).write(to: output)
        #expect(throws: (any Error).self) {
            try BrowserDownloads.copyAcrossVolumes(source.path, to: output.path, parent: root.path)
        }
        #expect(try Data(contentsOf: output) == Data("old".utf8))
        try Data("new".utf8).write(to: source)
        let refusal = #expect(throws: ABError.self) {
            try BrowserDownloads.copyAcrossVolumes(source.path, to: root.path, parent: root.path)
        }
        #expect(refusal?.code == .invalidArguments)
        try BrowserDownloads.copyAcrossVolumes(source.path, to: output.path, parent: root.path)
        #expect(try Data(contentsOf: output) == Data("new".utf8))
        #expect(try files.contentsOfDirectory(atPath: root.path) == ["output"])
    }

    private static func downloadTransport() -> ScriptedTransport {
        ScriptedTransport { command in
            let targets: JSONValue = ["targetInfos": [["targetId": "T1", "type": "page"]]]
            return [["id": .number(Double(command.id)), "result": targets]]
        }
    }

    @Test func missingSourceDoesNotBlockNextDownload() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let transport = Self.downloadTransport()
        let connection = CDPConnection(transport: transport)
        await connection.start()
        defer { transport.finish() }
        let tabs = BrowserTabs(connection: connection, process: nil)
        try await tabs.enableDownloads(into: root.path)
        try Data("next".utf8).write(to: root.appendingPathComponent("B"))
        for id in ["A", "B"] {
            transport.deliver([
                "method": "Browser.downloadWillBegin",
                "params": ["guid": .string(id), "suggestedFilename": .string(id + ".csv")]
            ])
            transport.deliver([
                "method": "Browser.downloadProgress",
                "params": [
                    "guid": .string(id), "state": "completed", "filePath": .string(root.appendingPathComponent(id).path)
                ]
            ])
        }
        let output = root.appendingPathComponent("saved")
        let lost = await #expect(throws: ABError.self) {
            try await tabs.waitForDownload(tab: nil, timeout: .seconds(5), saveAs: output.path)
        }
        #expect(lost?.message.contains("A.csv") == true)
        #expect(lost?.hint?.contains("next download") == true)
        let next = try await tabs.waitForDownload(tab: nil, timeout: .seconds(5), saveAs: output.path)
        #expect(next.id == "B")
        #expect(try Data(contentsOf: output) == Data("next".utf8))
        await tabs.stopAll()
        await connection.close()
    }

    private static func sourceDirectory(in root: URL) throws -> URL {
        let directory = root.appendingPathComponent("incoming")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try Data("new".utf8).write(to: directory.appendingPathComponent("source"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        return directory
    }

    @Test("browser-R1 error same") func preservesFoldersAndRetriesFailedDelivery() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent("folder")
        let link = root.appendingPathComponent("link")
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: link, withDestinationURL: folder)
        let output = folder.appendingPathComponent("existing")
        try Data("old".utf8).write(to: output)
        let transport = Self.downloadTransport()
        let connection = CDPConnection(transport: transport)
        await connection.start()
        defer { transport.finish() }
        let tabs = BrowserTabs(connection: connection, process: nil)
        try await tabs.enableDownloads(into: root.path)
        for path in [folder.path, link.path] {
            let refusal = await #expect(throws: ABError.self) {
                try await tabs.waitForDownload(tab: nil, timeout: .zero, saveAs: path)
            }
            #expect(refusal?.code == .invalidArguments)
            #expect(refusal?.message.contains("file path") == true)
        }
        let incoming = try Self.sourceDirectory(in: root)
        let source = incoming.appendingPathComponent("source")
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: incoming.path) }
        transport.deliver(["method": "Browser.downloadWillBegin", "params": ["guid": "one"]])
        transport.deliver([
            "method": "Browser.downloadProgress",
            "params": ["guid": "one", "state": "completed", "filePath": .string(source.path)]
        ])
        let failed = await #expect(throws: ABError.self) {
            try await tabs.waitForDownload(tab: nil, timeout: .seconds(5), saveAs: output.path)
        }
        #expect(failed?.code == .actionFailed)
        #expect(try Data(contentsOf: output) == Data("old".utf8))
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: incoming.path)
        let folderError = await #expect(throws: ABError.self) {
            try await tabs.downloads.relocate("one", to: folder.path)
        }
        #expect(folderError?.code == .invalidArguments)
        let moved = try await tabs.waitForDownload(tab: nil, timeout: .zero, saveAs: output.path)
        #expect(moved.id == "one")
        #expect(try Data(contentsOf: output) == Data("new".utf8))
        #expect(!files.fileExists(atPath: source.path))
        await tabs.stopAll()
        await connection.close()
    }
}
