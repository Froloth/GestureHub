import Foundation
import Testing

private final class ProductsToken {}

/// The real `gesturectl` in an app with two programs, started as Chrome starts the host of the extension.
/// `nc` stands for the app: the host knows its peer by the program and not by what it says.
struct ExtensionProgramTests {
    /// Beside the test bundle: a temporary folder has an alias below /private, and the host compares paths.
    private let folder = Self.products.appendingPathComponent("x" + UUID().uuidString.prefix(7))
    /// Short: the path of a socket below it must stay under 100 bytes.
    private let state = URL(fileURLWithPath: "/tmp/x" + UUID().uuidString.prefix(7))
    private var app: URL { folder.appendingPathComponent("GestureHub.app") }
    private var programs: URL { app.appendingPathComponent("Contents/MacOS") }
    private var sockets: URL { state.appendingPathComponent("mac-cu/chrome-sockets") }
    private static let products = Bundle(for: ProductsToken.self).bundleURL.deletingLastPathComponent()

    @Test func theAppMayUseItsExtension() throws {
        let files = FileManager.default
        try files.createDirectory(at: programs, withIntermediateDirectories: true)
        try files.createDirectory(at: state, withIntermediateDirectories: false)
        defer { for url in [folder, state] { try? files.removeItem(at: url) } }
        let info = ["CFBundleExecutable": "GestureHub", "CFBundleIdentifier": "test.gesturehub.two",
                    "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let helper = programs.appendingPathComponent("gesturectl"), main = programs.appendingPathComponent("GestureHub")
        try files.copyItem(at: Self.products.appendingPathComponent("gesturectl"), to: helper)
        let link = programs.appendingPathComponent("mac-cu")
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: "gesturectl")
        let foreign = folder.appendingPathComponent("foreign"), update = folder.appendingPathComponent("update")
        for program in [main, foreign, update] { try signedPeer(at: program) }

        let host = Process(), input = Pipe(), output = Pipe()
        host.executableURL = link
        host.arguments = ["chrome-extension://test/"]
        host.environment = ["GESTUREHUB_STATE_DIR": state.path, "CI": "1"]
        host.standardInput = input
        host.standardOutput = output
        host.standardError = FileHandle.nullDevice
        try host.run()
        defer {
            try? input.fileHandleForWriting.close()
            host.terminate()
            host.waitUntilExit()
        }
        let socket = try #require(waitForSocket())
        #expect(try ask(foreign, at: socket).contains("The extension host refused"))
        let reply = try ask(main, at: socket) { try answer(from: output, to: input) }
        #expect(reply == "served", "\(reply)")
        // An update puts new files in the place of both programs. Chrome keeps the host.
        try #require(rename(update.path, main.path) == 0)
        let next = folder.appendingPathComponent("next")
        try files.copyItem(at: Self.products.appendingPathComponent("gesturectl"), to: next)
        try #require(rename(next.path, helper.path) == 0)
        let later = try ask(main, at: socket) { try answer(from: output, to: input) }
        #expect(later == "served", "\(later)")
        #expect(try ask(foreign, at: socket).contains("The extension host refused"))
    }

    /// A copy of a program of the system runs only with a signature of its own.
    private func signedPeer(at path: URL) throws {
        try FileManager.default.copyItem(atPath: "/usr/bin/nc", toPath: path.path)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        // Without its own identifier each copy would have the same one and could pass for the other.
        sign.arguments = ["--force", "--sign", "-", "--identifier", path.lastPathComponent, path.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        try #require(sign.terminationStatus == 0)
    }

    private func waitForSocket() -> URL? {
        let end = Date().addingTimeInterval(20)
        while Date() < end {
            let found = try? FileManager.default.contentsOfDirectory(at: sockets, includingPropertiesForKeys: nil)
            if let socket = found?.first { return socket }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    /// One request of `program`. The result, or the error, of the reply.
    private func ask(_ program: URL, at socket: URL, serve: () throws -> Void = {}) throws -> String {
        let peer = Process(), input = Pipe(), output = Pipe()
        peer.executableURL = program
        peer.arguments = ["-U", socket.path]
        peer.standardInput = input
        peer.standardOutput = output
        peer.standardError = FileHandle.nullDevice
        try peer.run()
        defer {
            peer.terminate()
            peer.waitUntilExit()
        }
        try input.fileHandleForWriting.write(contentsOf: Data("{\"id\":\"1\",\"method\":\"tabs\"}\n".utf8))
        if program.lastPathComponent == "GestureHub" { try serve() }
        let line = try #require(read(output.fileHandleForReading) { $0.last == 10 })
        let reply = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        return reply["result"] as? String ?? reply["error"] as? String ?? ""
    }

    /// The part of Chrome: a length and a message each way.
    private func answer(from output: Pipe, to input: Pipe) throws {
        let request = read(output.fileHandleForReading) { $0.last == 125 }
        // Nothing comes when the host refused the app. The reply to the app then says so.
        guard let request, request.count > 4 else { return }
        let reply = Data("{\"id\":\"1\",\"result\":\"served\"}".utf8)
        let count = withUnsafeBytes(of: UInt32(reply.count).littleEndian) { Data($0) }
        try input.fileHandleForWriting.write(contentsOf: count + reply)
    }

    private func read(_ file: FileHandle, until isDone: (Data) -> Bool) -> Data? {
        var data = Data()
        while !isDone(data) {
            var event = pollfd(fd: file.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&event, 1, 5_000) == 1 else { return nil }
            let part = file.availableData
            guard !part.isEmpty else { return nil }
            data += part
        }
        return data
    }
}
