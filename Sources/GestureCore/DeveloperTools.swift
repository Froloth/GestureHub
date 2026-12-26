import Foundation

/// The tools of Xcode, and the one guard before each start of them.
///
/// `/usr/bin/xcrun` and its neighbours are stubs. On a Mac without a developer folder they open the installer of the
/// command line tools, and many people use only the Mac or the browser part of GestureHub. So nothing starts a stub
/// before this guard found the folder. `xcode-select -p` only prints the folder and opens nothing.
public final class DeveloperTools: @unchecked Sendable {
    public static let shared = DeveloperTools()
    /// A test puts its own folder and stubs in the place of those of this Mac.
    @TaskLocal package static var current = DeveloperTools.shared

    /// The stubs that this code starts. All other programs start without a look.
    package static let stubs: Set<String> = ["/usr/bin/xcrun", "/usr/bin/xcodebuild", "/usr/bin/sample"]
    private static let standard = "/Applications/Xcode.app/Contents/Developer"

    private let lock = NSLock()
    private var known: String?
    private let stubs: Set<String>
    private let standard: String
    private let ask: () -> String?

    package init(stubs: Set<String> = DeveloperTools.stubs, standard: String = DeveloperTools.standard,
                 ask: @escaping () -> String? = DeveloperTools.selected) {
        (self.stubs, self.standard, self.ask) = (stubs, standard, ask)
    }

    /// What a call gets when the tools are not there.
    public struct Missing: LocalizedError, Equatable, Sendable {
        package let subject: String

        public var errorDescription: String? {
            "\(subject) Xcode: install it and open it once, or choose an installed one with "
                + "`sudo xcode-select -s /Applications/Xcode.app`."
        }

        static let simulators = Missing(subject: "Simulators need")
        static let tool = Missing(subject: "This needs")
    }

    /// The chosen developer folder, or nil. A folder that was found is asked for again only when it is gone or has no
    /// `simctl`, so a later Xcode works without a restart.
    package func folder() -> String? {
        if let known = lock.withLock({ known }), Self.hasSimctl(known) { return known }
        let found = ask().flatMap { FileManager.default.fileExists(atPath: $0 + "/usr/bin") ? $0 : nil }
        lock.withLock { known = found }
        return found
    }

    /// The folder whose simulators are used. The Xcode in its usual place also serves when only the command line tools
    /// are chosen.
    package func simulatorFolder() -> String? { [folder(), standard].compactMap(\.self).first(where: Self.hasSimctl) }

    /// Without Xcode a path that does not exist, and `check` refuses it.
    package var simctl: String { (simulatorFolder() ?? standard) + "/usr/bin/simctl" }

    package func simulators() throws -> String {
        guard let folder = simulatorFolder() else { throw Missing.simulators }
        return folder
    }

    /// Call this before a program starts. It throws when a stub has nothing to run.
    package func check(_ program: String, _ arguments: [String]) throws {
        if program.hasSuffix("/simctl"), !FileManager.default.isExecutableFile(atPath: program) { throw Missing.simulators }
        guard stubs.contains(program) else { return }
        let folder = folder()
        if arguments.first == "simctl" {
            guard let folder, Self.hasSimctl(folder) else { throw Missing.simulators }
        } else if folder == nil {
            throw Missing.tool
        }
    }

    private static func hasSimctl(_ folder: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: folder + "/usr/bin/simctl")
    }

    /// Never waits with `waitUntilExit`: that runs the run loop of the main thread, and a window asks there.
    /// Without a folder nothing is printed. A `DEVELOPER_DIR` comes back as it is, also when it does not exist.
    package static func selected() -> String? {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        task.arguments = ["-p"]
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? path : nil
    }
}

extension Process {
    /// `run` behind the guard of `DeveloperTools`.
    package func runTool() throws {
        try DeveloperTools.current.check(executableURL?.path ?? "", arguments ?? [])
        try run()
    }
}
