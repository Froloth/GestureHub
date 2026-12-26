import Foundation
import Testing
@testable import GestureAutomationServer
@testable import GestureCore
@testable import PhysicalDeviceKit
@testable import SimulatorEngine
@testable import SimulatorTurbo

/// A Mac without Xcode. The stubs of `/usr/bin` open an installer there, so none may start.
struct DeveloperToolsTests {
    /// A developer folder and a stub that notes each start.
    private final class Mac {
        let root = FileManager.default.temporaryDirectory.appending(path: "tools-\(UUID().uuidString)")
        var folder: String { root.appending(path: "Developer").path }
        var stub: String { root.appending(path: "xcrun").path }
        var looks = 0
        private(set) lazy var tools = DeveloperTools(stubs: [stub], standard: root.path + "/none") { [weak self] in
            self?.looks += 1
            return self?.folder
        }

        init() throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try program("xcrun", "echo \"$@\" >> \"\(root.path)/starts\"\necho done")
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func program(_ path: String, _ body: String) throws {
            let file = root.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }

        var starts: [String] {
            let text = (try? String(contentsOf: root.appending(path: "starts"), encoding: .utf8)) ?? ""
            return text.split(separator: "\n").map(String.init)
        }
    }

    private static let nothing = DeveloperTools(standard: "/nonexistent") { nil }

    @Test func noStubStartsWithoutAFolder() throws {
        let mac = try Mac()
        try DeveloperTools.$current.withValue(mac.tools) { () throws in
            for tool in [["simctl", "list"], ["devicectl", "list"], ["xcodebuild", "-version"]] {
                let expected = tool[0] == "simctl" ? DeveloperTools.Missing.simulators : .tool
                #expect(throws: expected) { try Shell.run(mac.stub, tool) }
                #expect(throws: expected) { try SpawnGate(name: "x").run(mac.stub, tool) }
                #expect(throws: expected) {
                    let task = Process()
                    task.executableURL = URL(fileURLWithPath: mac.stub)
                    task.arguments = tool
                    try task.runTool()
                }
            }
            #expect(mac.starts.isEmpty)
            // Other programs need no folder.
            #expect(try Shell.run("/bin/echo", ["a"]) == "a\n")
        }
    }

    /// The person installs the command line tools, then Xcode, and later removes it. No restart.
    @Test func laterToolsWork() throws {
        let mac = try Mac()
        try DeveloperTools.$current.withValue(mac.tools) { () throws in
            #expect(throws: DeveloperTools.Missing.tool) { try Shell.run(mac.stub, ["clang"]) }
            try mac.program("Developer/usr/bin/clang", "")
            #expect(try Shell.run(mac.stub, ["clang"]) == "done\n")
            #expect(throws: DeveloperTools.Missing.simulators) { try Shell.run(mac.stub, ["simctl", "list"]) }
            #expect(throws: DeveloperTools.Missing.simulators) { try mac.tools.simulators() }
            #expect(mac.starts == ["clang"])
            try mac.program("Developer/usr/bin/simctl", "echo direct")
            #expect(try Shell.run(mac.stub, ["simctl", "list"]) == "done\n")
            #expect(try mac.tools.simulators() == mac.folder)
            #expect(try Shell.run(Shell.simctl, ["list"]) == "direct\n")
            let looks = mac.looks
            for _ in 0..<5 { try Shell.run(mac.stub, ["simctl", "list"]) }
            #expect(mac.looks == looks, "A folder that is there is not looked for again")
            let count = mac.starts.count
            try FileManager.default.removeItem(atPath: mac.folder)
            #expect(throws: DeveloperTools.Missing.simulators) { try Shell.run(mac.stub, ["simctl", "list"]) }
            #expect(mac.starts.count == count)
        }
    }

    /// The Xcode in its usual place gives the simulators also when only the command line tools are chosen.
    @Test func theUsualXcodeServes() throws {
        let mac = try Mac()
        try mac.program("Xcode/usr/bin/simctl", "")
        let usual = mac.root.path + "/Xcode"
        #expect(try DeveloperTools(standard: usual) { nil }.simulators() == usual)
    }

    /// The entry points that a start of the app, its windows and the tools reach.
    @Test func theProductSaysWhatIsMissing() throws {
        try DeveloperTools.$current.withValue(Self.nothing) { () throws in
            #expect(throws: DeveloperTools.Missing.simulators) { try SimulatorHub() }
            #expect(throws: DeveloperTools.Missing.simulators) { try DeviceLibrary.runtimes() }
            #expect(throws: DeveloperTools.Missing.simulators) { try DeviceLibrary.deviceTypes() }
            #expect(throws: DeveloperTools.Missing.simulators) { try SimulatorPairing.listPairs() }
            let physical = #expect(throws: PhysicalDeviceError.self) {
                try PhysicalDeviceManager.runDevicectl(["list", "devices"], timeoutSeconds: 1)
            }
            #expect(physical?.localizedDescription.contains("This needs Xcode: install it") == true)
        }
        let store = connectionStore()
        let server = GestureMCPServer(hub: nil, owner: "test", list: .new, store: store)
        server.recordsPresence = false
        defer { server.closeConnection(); try? FileManager.default.removeItem(at: store.directory) }
        server.openHub = { try DeveloperTools.$current.withValue(Self.nothing) { try SimulatorHub() } }
        for action in ["list", "acquire"] {
            let answer = String(describing: connectionCall(server, ["action": action]))
            #expect(answer.contains("Simulators need Xcode: install it and open it once"), "\(answer)")
            #expect(answer.contains("sudo xcode-select -s /Applications/Xcode.app"))
        }
    }

    @Test func theQuestionOpensNothingAndFindsTheFolder() throws {
        let real = try Shell.run("/usr/bin/xcode-select", ["-p"]).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(DeveloperTools.selected() == real)
        #expect(!DeveloperTools.stubs.contains("/usr/bin/xcode-select"))
    }

    /// Each place that names a stub starts it through the guard.
    @Test func noPlaceGoesAroundTheGuard() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = try #require(FileManager.default.enumerator(at: root.appending(path: "Sources"), includingPropertiesForKeys: nil))
        // They stand outside the package graph of the engine and work only on an app in a simulator that runs.
        let own = ["ViewCaptureSession.swift"]
        var places = 0
        for case let file as URL in files where file.pathExtension == "swift" && !own.contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: #/executableURL = URL\(fileURLWithPath: (?:"/usr/bin/(?:xcrun|xcodebuild|sample)"|Shell\.simctl)/#) {
                places += 1
                let start = text[match.range.upperBound...].firstMatch(of: #/(\w+\.run\(\)|\w+\.runTool\(\)|gate\.start\(|start\(proc\)|attach\()/#)
                #expect(start.map { !$0.output.1.hasSuffix(".run()") } == true, "\(file.lastPathComponent): \(start?.output.1 ?? "none")")
            }
        }
        #expect(places >= 5)
    }
}
