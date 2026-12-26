import CryptoKit
import Foundation
import GestureCore

/// Locates prebuilt simulator helper artifacts (`GestureHubSimHelper`, `SimNetInterceptor.dylib`) in 0ms
/// when bundled with an app or local checkout, and compiles them on-demand from `Bundle.module`
/// (`Resources/SimHelper`) into `~/Library/Caches/GestureKit/simhelper-<8-hex-sha256>/` for zero-script
/// external SwiftPM consumption.
public enum SimHelperBuilder {
    public struct BuiltArtifacts: Sendable, Equatable {
        public let directory: URL
        public let simHelper: URL
        public let netInterceptorDylib: URL

        public init(directory: URL, simHelper: URL, netInterceptorDylib: URL) {
            self.directory = directory
            self.simHelper = simHelper
            self.netInterceptorDylib = netInterceptorDylib
        }

        public var isComplete: Bool {
            let fm = FileManager.default
            return fm.isExecutableFile(atPath: simHelper.path) && fm.fileExists(atPath: netInterceptorDylib.path)
        }
    }

    private static let lock = NSLock()
    private static let versionLock = NSLock()
    private static var cachedByRoot: [String: BuiltArtifacts] = [:]
    private static var cachedXcodeVersion: String?

    /// Default on-demand compilation cache root: `~/Library/Caches/GestureKit`.
    public static var defaultCacheRoot: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
        return base.appendingPathComponent("GestureKit", isDirectory: true)
    }

    /// Bundled Objective-C source directory (`Resources/SimHelper`) inside `SimulatorEngine`'s `Bundle.module`.
    public static var bundledSourceDirectory: URL? {
        Bundle.module.url(forResource: "SimHelper", withExtension: nil)
    }

    /// Host CPU architecture target prefix (`arm64` or `x86_64`).
    public static var hostArchitecture: String {
        #if arch(x86_64)
        return "x86_64"
        #else
        return "arm64"
        #endif
    }

    // MARK: - Prebuilt Discovery (0ms fast path)

    /// Checks existing prebuilt locations for `GestureHubSimHelper`.
    public static func prebuiltSimHelper(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = environment["GESTUREHUB_SIM_HELPER"], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("GestureHubSimHelper"))
        }
        let exeDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
        candidates.append(exeDir.appendingPathComponent("GestureHubSimHelper"))
        candidates.append(exeDir.deletingLastPathComponent().appendingPathComponent("Resources/GestureHubSimHelper").standardizedFileURL)

        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("SimHelper/build/GestureHubSimHelper"))
        candidates.append(cwd.appendingPathComponent("build/GestureHubSimHelper"))

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(repoRoot.appendingPathComponent("SimHelper/build/GestureHubSimHelper"))
        candidates.append(repoRoot.appendingPathComponent("build/GestureHubSimHelper"))

        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    /// Checks existing prebuilt locations for `SimNetInterceptor.dylib`.
    public static func prebuiltNetInterceptorDylib(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = environment["GESTUREHUB_NET_INTERCEPTOR"], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("SimNetInterceptor.dylib"))
        }
        let exeDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
        candidates.append(exeDir.appendingPathComponent("SimNetInterceptor.dylib"))
        candidates.append(exeDir.deletingLastPathComponent().appendingPathComponent("Resources/SimNetInterceptor.dylib").standardizedFileURL)

        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("SimHelper/build/SimNetInterceptor.dylib"))
        candidates.append(cwd.appendingPathComponent("build/SimNetInterceptor.dylib"))

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(repoRoot.appendingPathComponent("SimHelper/build/SimNetInterceptor.dylib"))
        candidates.append(repoRoot.appendingPathComponent("build/SimNetInterceptor.dylib"))

        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    // MARK: - On-Demand Compilation & Resolution

    /// Resolves `GestureHubSimHelper`, checking prebuilt locations first (when `allowPrebuilt` is true)
    /// and compiling on-demand from `Bundle.module` into `cacheRoot` otherwise.
    public static func resolveSimHelper(
        allowPrebuilt: Bool = true,
        cacheRoot: URL = defaultCacheRoot
    ) throws -> URL {
        if allowPrebuilt, let prebuilt = prebuiltSimHelper() {
            return prebuilt
        }
        return try ensureBuilt(cacheRoot: cacheRoot).simHelper
    }

    /// Resolves `SimNetInterceptor.dylib`, checking prebuilt locations first (when `allowPrebuilt` is true)
    /// and compiling on-demand from `Bundle.module` into `cacheRoot` otherwise.
    public static func resolveNetInterceptorDylib(
        allowPrebuilt: Bool = true,
        cacheRoot: URL = defaultCacheRoot
    ) throws -> URL {
        if allowPrebuilt, let prebuilt = prebuiltNetInterceptorDylib() {
            return prebuilt
        }
        return try ensureBuilt(cacheRoot: cacheRoot).netInterceptorDylib
    }

    /// Computes the 8-hex-character SHA-256 fingerprint of the `SimHelper` sources and active Xcode version.
    public static func fingerprint(sourceDirectory: URL, xcodeVersion: String? = nil) throws -> String {
        var hasher = SHA256()
        let names = try FileManager.default.contentsOfDirectory(atPath: sourceDirectory.path).sorted()
        for name in names where !name.hasPrefix(".") {
            let file = sourceDirectory.appendingPathComponent(name)
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            hasher.update(data: Data(name.utf8))
            hasher.update(data: try Data(contentsOf: file))
        }
        let versionString = try xcodeVersion ?? resolvedXcodeVersion()
        hasher.update(data: Data(versionString.utf8))
        hasher.update(data: Data(hostArchitecture.utf8))
        return hasher.finalize().prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Compiles `GestureHubSimHelper` and `SimNetInterceptor.dylib` into `<cacheRoot>/simhelper-<8-hex-sha256>/`
    /// if not already cached, using an `NSLock` and atomic temporary directory build + rename.
    @discardableResult
    public static func ensureBuilt(
        cacheRoot: URL = defaultCacheRoot,
        sourceDirectory: URL? = bundledSourceDirectory
    ) throws -> BuiltArtifacts {
        try build(cacheRoot: cacheRoot, sourceDirectory: sourceDirectory, gate: nil)
    }

    /// `gate`: the controller that needs the helper. Once it is closed, the next command of the build is not started.
    static func build(cacheRoot: URL, sourceDirectory: URL?, gate: SpawnGate?) throws -> BuiltArtifacts {
        try InputDeadline.lock(lock)
        defer { lock.unlock() }
        do {
            let rootKey = cacheRoot.standardizedFileURL.path
            if let hit = cachedByRoot[rootKey], hit.isComplete {
                return hit
            }
            guard let src = sourceDirectory else {
                throw GestureHubError("Bundled SimHelper sources were not found in SimulatorEngine Bundle.module.")
            }
            let mainM = src.appendingPathComponent("main.m")
            let entitlements = src.appendingPathComponent("entitlements.plist")
            let netM = src.appendingPathComponent("net_interceptor.m")
            let fm = FileManager.default
            for required in [mainM, entitlements, netM] where !fm.fileExists(atPath: required.path) {
                throw GestureHubError("Missing SimHelper source file: \(required.path)")
            }

            let hash = try fingerprint(sourceDirectory: src, xcodeVersion: resolvedXcodeVersion(gate: gate))
            let targetDir = cacheRoot.appendingPathComponent("simhelper-\(hash)", isDirectory: true)
            let artifacts = BuiltArtifacts(
                directory: targetDir,
                simHelper: targetDir.appendingPathComponent("GestureHubSimHelper"),
                netInterceptorDylib: targetDir.appendingPathComponent("SimNetInterceptor.dylib")
            )
            if artifacts.isComplete {
                cachedByRoot[rootKey] = artifacts
                return artifacts
            }

            try fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
            let tmpDir = cacheRoot.appendingPathComponent(".simhelper-tmp-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tmpDir) }

            let arch = hostArchitecture
            let tmpHelper = tmpDir.appendingPathComponent("GestureHubSimHelper")
            let tmpDylib = tmpDir.appendingPathComponent("SimNetInterceptor.dylib")

            try gate.run("/usr/bin/xcrun", [
                "--sdk", "iphonesimulator", "clang",
                "-target", "\(arch)-apple-ios26.0-simulator",
                "-fobjc-arc", "-O2",
                "-framework", "Foundation", "-framework", "IOKit",
                mainM.path,
                "-o", tmpHelper.path,
                "-Wl,-sectcreate,__TEXT,__entitlements,\(entitlements.path)",
            ])
            try gate.run("/usr/bin/codesign", [
                "--force", "--sign", "-", "--timestamp=none", tmpHelper.path,
            ])

            try gate.run("/usr/bin/xcrun", [
                "--sdk", "iphonesimulator", "clang", "-dynamiclib",
                "-target", "\(arch)-apple-ios17.0-simulator",
                "-fobjc-arc", "-O2",
                "-framework", "Foundation", "-framework", "CFNetwork",
                netM.path,
                "-o", tmpDylib.path,
                "-install_name", "@rpath/SimNetInterceptor.dylib",
            ])
            try gate.run("/usr/bin/codesign", [
                "--force", "--sign", "-", "--timestamp=none", tmpDylib.path,
            ])

            if fm.fileExists(atPath: targetDir.path) {
                if artifacts.isComplete {
                    cachedByRoot[rootKey] = artifacts
                    return artifacts
                }
                try? fm.removeItem(at: targetDir)
            }
            try fm.moveItem(at: tmpDir, to: targetDir)

            guard artifacts.isComplete else {
                throw GestureHubError("SimHelper on-demand build finished without producing expected binaries at \(targetDir.path).")
            }
            cachedByRoot[rootKey] = artifacts
            return artifacts
        }
    }

    private static func resolvedXcodeVersion(gate: SpawnGate? = nil) throws -> String {
        try InputDeadline.lock(versionLock)
        defer { versionLock.unlock() }
        do {
            if let cachedXcodeVersion { return cachedXcodeVersion }
            try gate?.check()
            let out = (try? gate.run("/usr/bin/xcrun", ["xcodebuild", "-version"])) ?? ""
            // A refused start says nothing about Xcode, so it is not kept.
            try gate?.check()
            cachedXcodeVersion = out
            return out
        }
    }
}
