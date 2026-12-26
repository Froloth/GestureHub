import AppKit
import Foundation
import GestureKit
import HubCore
import HubIPC
import HubList
import HubMCP
import MachO
import Security

struct AppHost: HostServices {
    let bundle: Bundle
    var browser = false
    let fallback = RelayFallback()
    func observed(_ versions: Versions?) { fallback.observed(versions) }
    private var engine: EngineEnvironment { .shared }
    private var identifier: String { bundle.bundleIdentifier ?? "" }
    var path: String { bundle.bundleURL.resolvingSymlinksInPath().path }
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var mayLaunch: Bool {
        var environment = ProcessInfo.processInfo.environment
        if browser { environment["CI"] = nil }
        return engine.shouldAutoLaunchCompanionApp(environment: environment) && identifier == engine.companionAppBundleIdentifier
    }
    var requiresHost: Bool {
        ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"]?.isEmpty == false
    }

    func dial() -> FrameChannel? {
        try? FramedChannels.connect(unixDomainSocketPath: engine.hubSocketPath)
    }

    func verify(_ link: FrameChannel) throws {
        _ = try link.verifiedPeer(executable: bundle.bundleURL, identifier: identifier)
    }

    func greet(_ link: FrameChannel, hello: Hello, timeout: TimeInterval) throws -> Welcome {
        let deadline = DispatchTime.now() + timeout
        try link.write(JSONEncoder().encode(hello), deadline: deadline)
        guard let frame = try link.read(deadline: deadline) else { throw ChannelError.ended }
        return try JSONDecoder().decode(Welcome.self, from: frame)
    }

    func disconnect(_ link: FrameChannel) { link.close() }

    func copies() -> [HostCopy] {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).map { app in
            let pid = app.processIdentifier
            return HostCopy(path: app.bundleURL?.resolvingSymlinksInPath().path, pid: pid,
                            start: ProcessLiveness.startTime(of: pid), age: app.launchDate.map { -$0.timeIntervalSinceNow })
        }
    }

    func alive(_ copy: HostCopy) -> Bool {
        copy.pid > 0 && ProcessLiveness.isAlive(pid: copy.pid, start: copy.start)
    }

    func hasWindow(_ copy: HostCopy) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: copy.pid), app.activationPolicy != .regular,
              let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return true }
        var bounds: [CGSize] = []
        for window in windows where (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == copy.pid {
            guard let layer = window[kCGWindowLayer as String] as? Int else { return true }
            if layer != 0 { continue }
            guard let values = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: values as CFDictionary) else { return true }
            bounds.append(rect.size)
        }
        return HostCopy.hasWindow(regular: app.activationPolicy == .regular, windows: bounds)
    }

    func terminate(_ copy: HostCopy) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: copy.pid), app.bundleIdentifier == identifier,
              app.bundleURL?.resolvingSymlinksInPath().path == path, alive(copy) else { return false }
        return app.terminate()
    }

    func launch(_ path: String) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = EngineEnvironment.launchArguments(path)
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run(); return true } catch { return false }
    }

    func acquireLock() -> Int32? {
        let folder = engine.stateDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let path = folder.appendingPathComponent("launch.lock").path
        let descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        return descriptor < 0 ? nil : descriptor
    }

    func releaseLock(_ lock: Int32) {
        flock(lock, LOCK_UN)
        close(lock)
    }
    func pause() { Thread.sleep(forTimeInterval: 0.05) }
}

enum ClientImage {
    static func executable() throws -> URL {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var path = [CChar](repeating: 0, count: Int(size))
        guard size > 0, _NSGetExecutablePath(&path, &size) == 0 else { throw ChannelError.ended }
        return URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
    }

    private static func info(_ key: String, at app: URL) -> String? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let value = info[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    static func version(at app: URL) -> String? { info("CFBundleShortVersionString", at: app) }

    /// The program of the app. In a helper that lies in Contents/MacOS the app is the main bundle, and
    /// `Bundle.executableURL` is then the running helper.
    static func program(of app: URL) -> URL? {
        info("CFBundleExecutable", at: app).map { app.appendingPathComponent("Contents/MacOS").appendingPathComponent($0) }
    }

    static func complete(_ binary: URL) -> Bool {
        let app = binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var code: SecStaticCode?
        return version(at: app) != nil && access(binary.path, X_OK) == 0 &&
            SecStaticCodeCreateWithPath(binary as CFURL, [], &code) == errSecSuccess &&
            code.map { SecStaticCodeCheckValidity($0, [], nil) == errSecSuccess } == true
    }
}

struct FileIdentity: Equatable {
    let inode: ino_t
    let device: dev_t

    init(_ url: URL) throws {
        var info = stat()
        guard stat(url.path, &info) == 0 else { throw ChannelError.system(errno) }
        inode = info.st_ino
        device = info.st_dev
    }
}

/// Retain the live socket across exec, including its original connection ID. An unlinked
/// descriptor carries the resume proof even if the app dies between exec and the next request.
struct Replacement: Codable {
    let socket: Int32?
    let welcome: Welcome?
    let tokens: [String]
    let advertised: String?

    static func read(_ descriptor: Int32) throws -> Self {
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return try JSONDecoder().decode(Self.self, from: file.readToEnd() ?? Data())
    }

    static func replace(_ binary: URL, _ channel: FrameChannel?, _ welcome: Welcome?,
                        _ tokens: [String], _ advertised: String?) throws {
        let candidate = try FileIdentity(binary)
        guard ClientImage.complete(binary) else { throw ChannelError.refused }
        var path = Array((NSTemporaryDirectory() + "/gesturectl.XXXXXX").utf8CString)
        let descriptor = mkstemp(&path)
        guard descriptor >= 0 else { throw ChannelError.system(errno) }
        defer { close(descriptor) }
        guard unlink(path) == 0 else { throw ChannelError.system(errno) }
        let socket = try channel?.duplicateSocket()
        defer { if let socket { close(socket) } }
        let state = Self(socket: socket, welcome: welcome, tokens: tokens, advertised: advertised)
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        try file.write(contentsOf: JSONEncoder().encode(state))
        try file.seek(toOffset: 0)
        var arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--resume-fd") { arguments.removeSubrange(index...index + 1) }
        arguments += ["--resume-fd", String(descriptor)]
        let argv = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        guard try FileIdentity(binary) == candidate else { throw ChannelError.refused }
        execv(binary.path, argv)
        throw ChannelError.system(errno)
    }
}
