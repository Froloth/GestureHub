public import ABCDP
public import ABCore
public import ABSystem
#if canImport(CoreGraphics)
internal import CoreGraphics
#endif
internal import Foundation
internal import HubIPC

public struct ChromiumLaunchOptions: Sendable {
    public var executable: BrowserExecutable
    /// Profile directory. It must not be the user's everyday browser profile.
    public var userDataDirectory: String
    public var headless: Bool
    /// File that receives the browser's stdout and stderr. Nil discards them.
    public var logPath: String?
    public var environment: [String: String]
    public var startupTimeout: Duration
    /// The BCP-47 language of the browser and of `Accept-Language`, such as `ko-KR`. Nil uses the language of
    /// this Mac: `BROWSERHUB_LANG` of `environment`, else the first preferred language of the person.
    public var language: String?
    public var screenSize: PixelSize?
    public var userAgent: String?

    public init(
        executable: BrowserExecutable,
        userDataDirectory: String,
        headless: Bool = true,
        logPath: String? = nil,
        environment: [String: String],
        startupTimeout: Duration = .seconds(30),
        language: String? = nil,
        screenSize: PixelSize? = nil,
        userAgent: String? = nil
    ) {
        self.executable = executable
        self.userDataDirectory = userDataDirectory
        self.headless = headless
        self.logPath = logPath
        self.environment = environment
        self.startupTimeout = startupTimeout
        self.language = language
        self.screenSize = screenSize
        self.userAgent = userAgent
    }
}

public enum ChromiumArguments {
    /// Descriptor numbers Chrome reads commands from and writes messages to in pipe mode.
    static let pipeReadDescriptor: CInt = 3
    static let pipeWriteDescriptor: CInt = 4

    /// The variable that names the browser language when the launch options do not.
    public static let languageVariable = "BROWSERHUB_LANG"
    /// The language used when neither the options, the environment nor this Mac names a usable one.
    public static let fallbackLanguage = "en-US"

    /// The language a launch uses: the one of the options, else `BROWSERHUB_LANG`, else the first of
    /// `preferred`, else `en-US`. Nil `preferred` reads the languages the person set on this Mac. It is the
    /// host's own language, never one made up to look like another machine.
    public static func language(of options: ChromiumLaunchOptions, preferred: [String]? = nil) -> String {
        let hostLanguages = preferred ?? Locale.preferredLanguages
        let candidates = [options.language, options.environment[languageVariable], hostLanguages.first]
        return candidates.lazy.compactMap { $0.flatMap(normalizedLanguage) }.first ?? fallbackLanguage
    }

    /// `raw` as a BCP-47 language with an optional region, such as `ko-KR`: `_` becomes `-`, a POSIX
    /// encoding or modifier (`.UTF-8`, `@euro`) and a script subtag (`Hans`) are dropped. Nil when `raw`
    /// names no language, as `C` and `POSIX` do.
    static func normalizedLanguage(_ raw: String) -> String? {
        let tag = raw.prefix { $0 != "." && $0 != "@" }.replacing("_", with: "-")
        let subtags = tag.split(separator: "-", omittingEmptySubsequences: false)
        guard let language = subtags.first, (2...3).contains(language.count),
            language.allSatisfy({ $0.isASCII && $0.isLetter })
        else { return nil }
        let region = subtags.dropFirst().first { subtag in
            (subtag.count == 2 && subtag.allSatisfy { $0.isASCII && $0.isLetter })
                || (subtag.count == 3 && subtag.allSatisfy { $0.isASCII && $0.isNumber })
        }
        return ([language.lowercased()] + (region.map { [$0.uppercased()] } ?? [])).joined(separator: "-")
    }

    public static func screenSize(of options: ChromiumLaunchOptions, hostDisplay: PixelSize? = nil) -> PixelSize {
        let valid = options.screenSize.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        let size = valid ?? hostDisplay ?? mainDisplaySize()
        return PixelSize(width: max(1440, size.width), height: max(900, size.height))
    }

    private static func mainDisplaySize() -> PixelSize {
        #if canImport(CoreGraphics)
        let bounds = CGDisplayBounds(CGMainDisplayID())
        return PixelSize(width: Int(bounds.width.rounded()), height: Int(bounds.height.rounded()))
        #else
        return PixelSize(width: 1440, height: 900)
        #endif
    }

    static func headlessUserAgent(for executablePath: String) -> String? {
        let contents = URL(fileURLWithPath: executablePath).deletingLastPathComponent().deletingLastPathComponent()
        guard contents.lastPathComponent == "Contents",
            let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let version = info["CFBundleShortVersionString"] as? String,
            let major = HeadlessUserAgentOverride.majorVersion(version)
        else { return nil }
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
            + "(KHTML, like Gecko) Chrome/\(major).0.0.0 Safari/537.36"
    }

    /// Command line for a launch. Disables `AutomationControlled` so `navigator.webdriver` stays false.
    public static func make(_ options: ChromiumLaunchOptions) -> [String] {
        let hostLanguage = language(of: options)
        var arguments = [
            "--remote-debugging-pipe",
            "--user-data-dir=\(options.userDataDirectory)",
            "--no-first-run",
            "--no-default-browser-check",
            // Keep the profile self-contained: no Keychain prompts, no background traffic unrelated to pages.
            "--password-store=basic",
            "--use-mock-keychain",
            "--disable-background-networking",
            "--disable-component-update",
            "--disable-sync",
            "--disable-background-timer-throttling",
            "--disable-backgrounding-occluded-windows",
            "--disable-renderer-backgrounding",
            "--disable-blink-features=AutomationControlled",
            "--lang=\(hostLanguage)",
            "--accept-lang=\(hostLanguage)",
            "--window-size=1280,800"
        ]
        if options.headless {
            let screen = screenSize(of: options)
            arguments += ["--headless=new", "--screen-info={\(screen.width)x\(screen.height)}"]
            if let agent = options.userAgent ?? headlessUserAgent(for: options.executable.path) {
                arguments.append("--user-agent=\(agent)")
            }
        }
        arguments.append("about:blank")
        return arguments
    }
}

public struct BrowserVersion: Sendable, Equatable {
    /// For example `Chrome/159.0.8154.58`.
    public var product: String
    public var protocolVersion: String
    public var userAgent: String
}

/// A running browser with its CDP connection.
public final class ChromiumBrowser: Sendable {
    public let connection: CDPConnection
    /// The browser process this program started. Nil for a browser started elsewhere and attached
    /// through `ExternalBrowserAttacher`: closing such a browser only disconnects from it.
    public let process: ChildProcess?
    public let version: BrowserVersion
    public let headless: Bool
    /// The profile directory, or an empty string when the browser was started elsewhere.
    public let userDataDirectory: String
    public let tabs: BrowserTabs

    init(
        connection: CDPConnection,
        process: ChildProcess?,
        version: BrowserVersion,
        headless: Bool,
        userDataDirectory: String,
        defaultUserAgent: HeadlessUserAgentOverride? = nil
    ) {
        self.connection = connection
        self.process = process
        self.version = version
        self.headless = headless
        self.userDataDirectory = userDataDirectory
        self.tabs = BrowserTabs(connection: connection, process: process, defaultUserAgent: defaultUserAgent)
    }

    public func activePage() async throws(ABError) -> BrowserPage {
        try await tabs.activePage()
    }

    /// True when the browser was started elsewhere and this program only holds a connection to it.
    public var isExternal: Bool { process == nil }

    /// Returns once the CDP connection has closed, or when the calling task is cancelled.
    public func waitUntilDisconnected() async {
        await connection.waitUntilClosed()
    }

    /// Asks the browser to quit, then kills its process group if it has not exited within `gracePeriod`.
    ///
    /// A browser started elsewhere is left running: only the connection to it is closed.
    public func close(gracePeriod: Duration = .seconds(5)) async {
        await tabs.stopAll()
        guard let process else {
            await connection.close()
            return
        }
        // The browser may exit without answering, so the reply is not awaited: process exit is the signal.
        let request = Task { [connection] in
            _ = try? await connection.send("Browser.close")
        }
        let exited = try? await withDeadline(
            gracePeriod, clock: ContinuousClock(), what: "browser exit"
        ) { [process] in
            try await process.waitForExit()
        }
        if exited == nil {
            process.signal(Signals.kill, group: true)
            _ = try? await process.waitForExit()
        }
        request.cancel()
        await connection.close()
    }
}

public enum ChromiumLauncher {
    /// The two pipes that carry CDP traffic: commands to the browser and messages from it.
    private struct BrowserPipes {
        var toBrowser: (readEnd: CInt, writeEnd: CInt)
        var fromBrowser: (readEnd: CInt, writeEnd: CInt)

        var all: [CInt] {
            [toBrowser.readEnd, toBrowser.writeEnd, fromBrowser.readEnd, fromBrowser.writeEnd]
        }
    }

    /// Starts the browser and returns once it has answered `Browser.getVersion`.
    public static func launch(
        _ options: ChromiumLaunchOptions
    ) async throws(ABError) -> ChromiumBrowser {
        try createProfileDirectory(options.userDataDirectory)
        let started = try startBrowser(options)
        let process = started.process
        let connection = CDPConnection(transport: PipeTransport(channel: started.channel))
        await connection.start()
        do {
            return try await handshake(connection: connection, process: process, options: options)
        } catch {
            throw await startupFailure(error, process: process, connection: connection, options: options)
        }
    }

    private static func createProfileDirectory(_ path: String) throws(ABError) {
        do {
            try FileManager.default.createDirectory(
                atPath: path, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw ABError(.engineError, "cannot create the profile directory: \(error.localizedDescription)")
        }
    }

    private static func startBrowser(
        _ options: ChromiumLaunchOptions
    ) throws(ABError) -> (process: ChildProcess, channel: FrameChannel) {
        do {
            // Chrome reads commands on descriptor 3 and writes messages on descriptor 4.
            let pipes = try makePipes()
            let pid = try spawn(options, pipes: pipes)
            // The child has its own copies. Ours must go, or the pipe never reports end-of-file.
            Descriptor.closeQuietly(pipes.toBrowser.readEnd)
            Descriptor.closeQuietly(pipes.fromBrowser.writeEnd)
            let process = ChildProcess(pid: pid)
            do {
                let channel = try FramedChannels.pipe(
                    input: pipes.fromBrowser.readEnd,
                    output: pipes.toBrowser.writeEnd,
                    framing: .cdpPipe
                )
                return (process, channel)
            } catch {
                // The browser is running but unreachable: do not leave it behind.
                process.signal(Signals.kill, group: true)
                throw ABError(.engineError, "cannot attach to the browser pipe: \(error)")
            }
        } catch let error as ABError {
            throw error
        } catch {
            throw ABError(.engineError, "cannot start the browser: \(error)")
        }
    }

    private static func makePipes() throws(SystemError) -> BrowserPipes {
        let toBrowser = try Descriptor.makePipe()
        do {
            return BrowserPipes(toBrowser: toBrowser, fromBrowser: try Descriptor.makePipe())
        } catch {
            Descriptor.closeQuietly(toBrowser.readEnd)
            Descriptor.closeQuietly(toBrowser.writeEnd)
            throw error
        }
    }

    private static func spawn(_ options: ChromiumLaunchOptions, pipes: BrowserPipes) throws(SystemError) -> Int32 {
        do {
            return try ProcessSpawner.spawn(
                SpawnRequest(
                    executable: options.executable.path,
                    arguments: ChromiumArguments.make(options),
                    environment: options.environment,
                    descriptorMap: [
                        DescriptorMapping(
                            parent: pipes.toBrowser.readEnd, child: ChromiumArguments.pipeReadDescriptor),
                        DescriptorMapping(
                            parent: pipes.fromBrowser.writeEnd, child: ChromiumArguments.pipeWriteDescriptor)
                    ],
                    outputPath: options.logPath,
                    detachment: .processGroup
                ))
        } catch {
            for descriptor in pipes.all {
                Descriptor.closeQuietly(descriptor)
            }
            throw error
        }
    }

    private static func handshake(
        connection: CDPConnection,
        process: ChildProcess,
        options: ChromiumLaunchOptions
    ) async throws -> ChromiumBrowser {
        let result = try await withDeadline(options.startupTimeout, clock: ContinuousClock(), what: "browser startup") {
            try await connection.send("Browser.getVersion")
        }
        guard let product = result["product"]?.stringValue,
            let protocolVersion = result["protocolVersion"]?.stringValue
        else {
            throw ABError(.engineError, "Browser.getVersion returned an unexpected result")
        }
        let version = BrowserVersion(
            product: product, protocolVersion: protocolVersion, userAgent: result["userAgent"]?.stringValue ?? "")
        return ChromiumBrowser(
            connection: connection, process: process, version: version, headless: options.headless,
            userDataDirectory: options.userDataDirectory,
            defaultUserAgent: options.headless ? HeadlessUserAgentOverride(version, explicit: options.userAgent) : nil
        )
    }

    /// Stops a browser that failed the startup handshake and describes why it failed.
    private static func startupFailure(
        _ error: any Error,
        process: ChildProcess,
        connection: CDPConnection,
        options: ChromiumLaunchOptions
    ) async -> ABError {
        // A closed pipe means the browser is exiting by itself. Wait briefly so its exit status is
        // known before the kill below can replace it.
        var exitStatus = process.exitStatus
        if exitStatus == nil, error as? CDPError == .connectionClosed {
            exitStatus = try? await withDeadline(.seconds(2), clock: ContinuousClock(), what: "browser exit") {
                try await process.waitForExit()
            }
        }
        process.signal(Signals.kill, group: true)
        await connection.close()
        if let abError = error as? ABError {
            return abError
        }
        var hint = options.logPath.map { "see the browser log at \($0)" }
        if exitStatus == .signaled(signal: Signals.abort) {
            // Measured with Chrome 159 on macOS: without a logged-in desktop session the browser aborts
            // while registering with the window server, in headless mode too.
            hint = "the browser aborted at startup; on macOS it needs a logged-in desktop session"
        }
        return ABError(
            .engineError,
            "the browser did not answer on the debugging pipe"
                + (exitStatus.map { " (browser exited: \($0))" } ?? ""),
            hint: hint
        )
    }
}
