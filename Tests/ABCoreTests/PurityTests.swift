import Foundation
import Testing

/// The pure targets must stay free of I/O. This check reads their sources and fails on
/// any import or symbol that would let I/O in.
@Suite struct PurityTests {
    /// `Synchronization` does no I/O: `CommandDispatch` keeps one atomic flag that the client, daemon and host share.
    private static let allowedImports: [String: Set<String>] = [
        "ABCore": ["Foundation", "Synchronization", "ABCore"],
        "ABProtocol": ["Foundation", "ABCore"],
        "ABReader": ["Foundation", "ABCore", "ABProtocol"],
        "ABTUI": ["Foundation", "Observation", "Synchronization", "ABCore", "ABProtocol", "ABReader", "TerminalUI"]
    ]
    private static let forbiddenSymbols = [
        "FileManager", "FileHandle", "Process(", "ProcessInfo", "URLSession", "DispatchQueue", "DispatchSource",
        "Thread.", "NIO"
    ]
    /// `ABReader` and `ABTUI` also stay off the platform libc, Apple UI frameworks, the main actor and raw memory:
    /// terminal I/O belongs to `TerminalDriver`, and the render pipeline runs inside `TerminalUI`.
    private static let extraForbiddenSymbols: [String: [String]] = [
        "ABReader": ["Darwin", "Glibc", "Musl", "AppKit", "SwiftUI", "MainActor", "Unsafe", "withUnsafe", "TerminalUI"],
        "ABTUI": ["Darwin", "Glibc", "Musl", "AppKit", "SwiftUI", "MainActor", "Unsafe", "withUnsafe"]
    ]

    /// Built from pieces so this file does not contain the strings it looks for.
    private static let forbiddenMarkers = [
        "swiftlint:" + "disable",
        "swiftlint:" + "ignore",
        "@unchecked" + " Sendable",
        "nonisolated(" + "unsafe)",
        "@" + "preconcurrency"
    ]

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static var sourcesDirectory: URL {
        repoRoot.appendingPathComponent("Sources")
    }

    /// Every `.swift` file below `directory`, in a stable order.
    private static func swiftFiles(under directory: URL) -> [URL] {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        let files = (enumerator?.allObjects ?? []).compactMap { $0 as? URL }
        return files
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.path < $1.path }
    }

    @Test(arguments: ["ABCore", "ABProtocol", "ABReader", "ABTUI"])
    func targetIsPure(target: String) throws {
        let directory = Self.sourcesDirectory.appendingPathComponent(target)
        let files = Self.swiftFiles(under: directory)
        let allowed = try #require(Self.allowedImports[target])
        let forbidden = Self.forbiddenSymbols + (Self.extraForbiddenSymbols[target] ?? [])
        #expect(!files.isEmpty)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for line in source.split(separator: "\n") {
                let commentStart = line.range(of: "//")?.lowerBound ?? line.endIndex
                let code = line[..<commentStart].trimmingCharacters(in: .whitespaces)
                let words = code.split(separator: " ")
                if let importIndex = words.firstIndex(of: "import"), importIndex + 1 < words.count {
                    let module = String(words[importIndex + 1])
                    #expect(allowed.contains(module), "\(file.lastPathComponent) imports \(module)")
                }
                for symbol in forbidden {
                    #expect(!code.contains(symbol), "\(file.lastPathComponent) uses \(symbol)")
                }
            }
        }
    }

    /// The folders of BrowserKit, which is in Swift 5 mode and outside this check and the strict lint.
    private static let swift5Folders: Set<String> = [
        "Sources/BrowserKit", "Sources/browserctl", "Tests/BrowserKitTests"
    ]

    /// The package manifest and each browser folder of `Sources` and `Tests` except BrowserKit's: the engine's sources
    /// and tests and the target that joins the engine to BrowserKit's daemon. The strict lint covers the same set.
    @Test func repositoryHasNoLintSuppressionsOrUnsafeConcurrency() throws {
        let root = Self.repoRoot
        let folders = try ["Sources", "Tests"].flatMap { parent in
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(parent).path)
                .filter { !$0.hasPrefix("ABRemote") }
                .filter { folder in
                    ["AB", "AutomatedChromeCLI", "Browser", "Hub", "ab-fake-browser", "browserctl"]
                        .contains { folder.hasPrefix($0) }
                }
                .map { parent + "/" + $0 }
        }
        let covered = folders.filter { !Self.swift5Folders.contains($0) }.sorted()
        #expect(covered.contains("Sources/HubDaemon") && covered.contains("Tests/ABCoreTests"))
        let files = [root.appendingPathComponent("Package.swift")]
            + covered.flatMap { Self.swiftFiles(under: root.appendingPathComponent($0)) }
        #expect(files.count > 1)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            let relativePath = String(file.path.dropFirst(root.path.count))
            for marker in Self.forbiddenMarkers {
                #expect(!source.contains(marker), "\(relativePath) contains \(marker)")
            }
        }
    }
}
