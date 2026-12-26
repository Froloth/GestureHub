internal import ABClient
internal import ABCore
internal import ABSystem
internal import AppKit
internal import HubMCP

/// `browserctl portal`: a small native window on the page of a headless session, for the person who
/// answers a gate. It shows the gate region of the running page; nothing is relaunched or resized.
public enum PortalApp {
    /// Runs `browserctl portal <arguments>` on the main thread and returns the exit status.
    ///
    /// Help, a usage error and `BROWSERHUB_NO_PORTAL` return before AppKit or the daemon is touched.
    @MainActor
    public static func run(arguments: [String]) -> Int32 { run(arguments: arguments, ask: nil) }

    /// The window of the running app comes first. Without one this process opens its own.
    @MainActor
    package static func run(arguments: [String], ask: PortalAsk?) -> Int32 {
        let environment = CurrentProcess.environment
        let command: PortalOptions.Command
        do {
            command = try PortalOptions.parse(arguments, environment: environment, pid: CurrentProcess.pid)
        } catch {
            PortalConsole.error("error: \(error.message)\n\n\(PortalOptions.usage)")
            return ExitCode.usage.rawValue
        }
        guard case .open(let options) = command else {
            print(PortalOptions.usage)
            return ExitCode.success.rawValue
        }
        guard !PortalOptions.isDisabled(environment: environment) else {
            PortalConsole.error("error: \(PortalOptions.disableVariable) is set: browserctl portal opens no window")
            return ErrorCode.policyBlocked.exitCode.rawValue
        }
        let isFromPerson = PortalCaller.isPerson(environment: environment, isAtTerminal: PortalCaller.isAtTerminal)
        let leaving = PortalLeaving(withParent: options.withParent)
        if let answer = ask?.answer(options, isFromPerson: isFromPerson, leaving: leaving) {
            if let message = answer.message { PortalConsole.error(message) }
            return answer.status
        }
        do {
            let client = try PortalSession.client(environment: DaemonRoute.current.environment)
            return PortalController.run(options: options, client: client, isFromPerson: isFromPerson)
        } catch {
            PortalConsole.error(PortalText.describe(error))
            return error.code.exitCode.rawValue
        }
    }
}

enum PortalConsole {
    static func error(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

/// Runs AppKit for one portal session and ends it with the session.
@MainActor
private final class PortalController: PortalDisplay {
    private var session: PortalSession?
    private var window: PortalWindowController?
    private var sources: [any DispatchSourceProtocol] = []
    private var exitCode = ExitCode.success.rawValue
    private let isFromPerson: Bool

    private init(isFromPerson: Bool) { self.isFromPerson = isFromPerson }

    /// No Dock icon and no window until the session is taken over: a session that cannot be reached ends
    /// with an error on stderr and nothing on screen.
    static func run(options: PortalOptions, client: DaemonClient, isFromPerson: Bool) -> Int32 {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.mainMenu = editMenu()
        let controller = PortalController(isFromPerson: isFromPerson)
        let bridge = PortalSession(options: options, client: client, display: controller)
        controller.session = bridge
        controller.sources = PortalLeaving(withParent: options.withParent).sources(on: .main) { bridge.end($0) }
        bridge.start()
        application.run()
        return controller.exitCode
    }

    /// Cut, copy, paste and select-all for the text field of a prompt dialog. The menu bar is not shown.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        let menu = NSMenu()
        menu.addItem(item)
        return menu
    }

    func portalDidOpen(_ status: PortalStatus) {
        guard let session, window == nil else { return }
        let opened = PortalWindowController(session: session, isFromPerson: isFromPerson)
        window = opened
        opened.open(status)
    }

    func portalDidReceive(_ frame: PortalFrame) {
        window?.show(frame)
    }

    func portalDidRead(_ status: PortalStatus) {
        window?.apply(status)
    }

    func portalDidEnd(_ ending: PortalEnding) {
        if let message = ending.message { PortalConsole.error(message) }
        exitCode = ending.exitCode
        window?.close()
        sources.forEach { $0.cancel() }
        let application = NSApplication.shared
        application.stop(nil)
        // `stop` takes effect after the next event, so one is posted.
        let wake = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0)
        if let wake { application.postEvent(wake, atStart: true) }
    }
}

/// What ends the command from outside: SIGTERM, SIGINT and, with `--with-parent`, the exit of the process that
/// started it.
struct PortalLeaving: Sendable {
    let withParent: Bool

    func sources(
        on queue: DispatchQueue, _ leave: @escaping @Sendable (PortalEnding) -> Void
    ) -> [any DispatchSourceProtocol] {
        var sources: [any DispatchSourceProtocol] = [SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { leave(.signal(number)) }
            source.resume()
            return source
        }
        guard withParent else { return sources }
        let parent = getppid()
        let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: queue)
        source.setEventHandler { leave(.parentExited) }
        source.resume()
        sources.append(source)
        // The parent can be gone before the source watches it: then launchd is the parent already.
        if parent <= 1 || getppid() != parent { leave(.parentExited) }
        return sources
    }
}
