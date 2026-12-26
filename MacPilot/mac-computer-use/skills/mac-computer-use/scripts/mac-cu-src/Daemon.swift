#if canImport(HubInput)
import HubInput
#endif
#if canImport(HubCore)
import HubCore
#endif
// Menu bar daemon (`mac-cu --daemon`, from mac-cu.app) and thin MCP stdio client.
import AppKit

var supportFolder: URL { macConfiguration.support }
var daemonSocket: URL { macConfiguration.socket }
var daemonBundle: URL { supportFolder.appendingPathComponent("mac-cu.app") }
let daemonBundleID = "com.kakao.mac-cu"
let toolNames = ["act": "앱 조작", "get_app_state": "창 읽기", "browser": "브라우저", "tutor": "튜터"]

func isNewer(_ a: String, than b: String) -> Bool {
    let parts = { (s: String) in s.split(separator: ".").map { Int($0) ?? 0 } }
    return parts(b).lexicographicallyPrecedes(parts(a))
}
func writeLine(_ fd: Int32, _ message: [String: Any]) -> Bool {
    guard JSONSerialization.isValidJSONObject(message), var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return false }
    data.append(0x0a); return writeAll(fd, data)
}
func exchange(_ fd: Int32, _ message: [String: Any]) -> [String: Any]? {
    let setTimeout = { (s: Int) in var tv = timeval(tv_sec: s, tv_usec: 0); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size)) }
    setTimeout(10); defer { setTimeout(0) }
    guard writeLine(fd, message) else { return nil }
    var reply: [String: Any]?; readLines(fd) { reply = parseJSONDict($0); return false }; return reply
}

// MARK: - Daemon

func socketWriter(_ fd: Int32) -> ([String: Any]) -> Void {
    { message in if !writeLine(fd, message) { shutdown(fd, SHUT_RDWR) } }
}

func canonicalCoordinationAppKey(_ raw: String, running: [NSRunningApplication]? = nil) -> String {
    let wanted = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !wanted.isEmpty else { return wanted }
    let visible = (running ?? NSWorkspace.shared.runningApplications)
        .filter { [.regular, .accessory].contains($0.activationPolicy) }
    if case .one(let idx) = matchApp(visible.map(identity), wanted: wanted) {
        let matched = visible[idx]
        return (matched.bundleIdentifier ?? matched.localizedName ?? wanted).lowercased()
    }
    // Match session(for:call:) even when the first caller has yet to launch the app.
    return applicationURL(wanted).flatMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() } ?? wanted
}

func withCoordinationNotices(_ result: [String: Any], sessionID: String, on list: CallerList) -> [String: Any] {
    let waiting = coordination.waiters(for: sessionID)
    guard !waiting.isEmpty else { return result }
    var out = result
    var info = out.dict("structuredContent") ?? [:]
    var waitRows: [[String: Any]] = []
    var lines: [String] = []
    for (resource, waiters) in waiting {
        for (idx, w) in waiters.enumerated() {
            waitRows.append([
                "resource": resource.reportKey, "resourceLabel": list.name(resource), "position": idx + 1,
                "session": w.sessionID, "label": w.label, "agent": w.agent, "project": w.project, "pid": Int(w.pid),
            ])
        }
        let names = waiters.map(\.label).joined(separator: ", ")
        lines.append("Coordination: \(names) waiting for \(list.name(resource)).")
    }
    info["coordination"] = ["waiting": waitRows]
    out["structuredContent"] = info
    var content = out.dicts("content") ?? []
    let note = lines.joined(separator: " ")
    if let first = content.first, first.str("type") == "text", let text = first.str("text") {
        content[0]["text"] = text.isEmpty ? note : text + "\n\n" + note
    } else {
        content.append(["type": "text", "text": note])
    }
    out["content"] = content
    return out
}

#if !canImport(HubApproval)
private var menuBar: MenuBar?
private let daemonArea = MacArea(configuration: .standalone, changed: {
    DispatchQueue.main.async { menuBar?.refreshStatus() }
}, didQuit: finishDaemon, relinquish: { unlink(daemonSocket.path) }, closeFocus: releaseDesktopFocus)

private func finishDaemon() {
    exit(0)
}

func quitDaemon() {
    daemonArea.stop(completion: finishDaemon)
}

/// SIGINT/SIGTERM/SIGHUP arrive as dispatch sources on the main queue, never in a C handler, and are retained here.
private var daemonSignalSources: [DispatchSourceSignal] = []

func runDaemon() -> Never {
    guard Bundle.main.bundleIdentifier == daemonBundleID else { fputs("--daemon runs only from \(daemonBundle.path) (setup.py builds it).\n", stderr); exit(1) }
    signal(SIGPIPE, SIG_IGN)
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler { quitDaemon() }
        source.resume(); daemonSignalSources.append(source)
    }
    if let other = connectSocket(daemonSocket) { close(other); exit(0) }
    try? FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true)
    unlink(daemonSocket.path)
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    guard withAddress(daemonSocket, { bind(server, $0, $1) }) == 0, listen(server, 16) == 0 else { exit(1) }
    chmod(daemonSocket.path, 0o600)
    do { try daemonArea.start() } catch { fputs("\(error)\n", stderr); exit(1) }
    let host = executablePath(of: getpid())
    Thread.detachNewThread { while true { if let c = acceptClient(server) { Thread.detachNewThread { serve(c, host: host, area: daemonArea) } } } }
    NSApplication.shared.setActivationPolicy(.accessory)
    _ = resolveLayoutKey(for: "a") // warm keyboard layout cache on the main thread before worker threads call it
    if let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns") { NSApp.applicationIconImage = NSImage(contentsOfFile: path) }
    menuBar = MenuBar(); NSApp.delegate = menuBar
    NSApplication.shared.run()
    quitDaemon()
    dispatchMain()
}

func serve(_ fd: Int32, host: String?, area: MacArea) {
    if let peer = refusal(of: fd, host: host) {
        _ = writeLine(fd, ["mac-cu": "hello", "error": "The mac-cu daemon refused \(peer): only mac-cu at \(host ?? daemonBundle.path) may use it. Run setup.py again."])
        close(fd); return
    }
    var limit = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    let reading = DispatchGroup()
    reading.enter()
    defer { reading.leave() }
    guard let conn = area.open(identity: nil, version: "", closed: {
        shutdown(fd, SHUT_RDWR)
        reading.notify(queue: .global()) { close(fd) }
    }, writer: socketWriter(fd)) else {
        close(fd)
        return
    }
    let peer = peerProcess(of: fd)
    readLines(fd) { line in
        if let msg = parseJSONDict(line) { area.handle(msg, for: conn, peer: peer) }
        return !conn.isDisconnected
    }
    area.end(conn)
}

// MARK: - The menu

let modeNames = ["input": "조작 방식", "show": "작업 표시"]
let modeLabels = ["auto": "auto · 뒤에서 조작하고, 안 될 때만 앞으로", "background": "background · 항상 뒤에서만",
                  "foreground": "foreground · 매번 앞으로 가져와 조작",
                  "glow": "glow · 빛과 포인터", "steps": "steps · 빛·포인터와 목표·단계", "off": "off · 표시 없음"]

private final class MenuAction {
    let run: () -> Void, valid: (() -> Bool)?
    init(_ run: @escaping () -> Void, valid: (() -> Bool)? = nil) { self.run = run; self.valid = valid }
}

final class MenuBar: NSObject, NSMenuDelegate, NSApplicationDelegate, NSMenuItemValidation {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    var updateTitle = "업데이트 확인…", newVersion: String?

    override init() {
        super.init()
        refreshStatus(); item.menu = menu; menu.delegate = self
        let main = NSMenu(), appMenu = NSMenu(), edit = NSMenu(title: "편집")
        add(appMenu, "mac-cu 종료", key: "q") { quitDaemon() }
        for (title, sel, key) in [("실행 취소", "undo:", "z"), ("다시 실행", "redo:", "Z"), ("오려두기", "cut:", "x"),
                                  ("복사", "copy:", "c"), ("붙여넣기", "paste:", "v"), ("모두 선택", "selectAll:", "a")] {
            add(edit, title, key: key.lowercased(), mods: key == "Z" ? [.command, .shift] : [.command],
                valid: { NSApp.keyWindow?.firstResponder is NSTextView }) {
                guard let ed = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
                if sel == "undo:" { ed.undoManager?.undo() } else if sel == "redo:" { ed.undoManager?.redo() }
                else { NSApp.sendAction(NSSelectorFromString(sel), to: ed, from: nil) }
            }
        }
        for (title, sub) in [("mac-cu", appMenu), ("편집", edit)] { add(main, title, submenu: sub) }
        NSApp.mainMenu = main
    }

    private func add(_ target: NSMenu, _ title: String, key: String = "", mods: NSEvent.ModifierFlags? = nil,
                     state: NSControl.StateValue = .off, enabled: Bool = true,
                     submenu: NSMenu? = nil, _ work: (() -> Void)? = nil) {
        addValidated(target, title, key: key, mods: mods, state: state, enabled: enabled, submenu: submenu, valid: nil, work)
    }
    private func add(_ target: NSMenu, _ title: String, key: String = "", mods: NSEvent.ModifierFlags? = nil,
                     state: NSControl.StateValue = .off, enabled: Bool = true,
                     submenu: NSMenu? = nil, valid: @escaping () -> Bool, _ work: @escaping () -> Void) {
        addValidated(target, title, key: key, mods: mods, state: state, enabled: enabled, submenu: submenu, valid: valid, work)
    }
    private func addValidated(_ target: NSMenu, _ title: String, key: String, mods: NSEvent.ModifierFlags?,
                              state: NSControl.StateValue, enabled: Bool,
                              submenu: NSMenu?, valid: (() -> Bool)?, _ work: (() -> Void)?) {
        let entry = makeMenuItem(title, action: work != nil ? #selector(runMenuAction(_:)) : nil, target: work != nil ? self : nil,
                                 key: key, rep: work.map { MenuAction($0, valid: valid) }, state: state, enabled: enabled)
        if let mods { entry.keyEquivalentModifierMask = mods }
        entry.submenu = submenu; target.addItem(entry)
    }
    private func addLabels(_ target: NSMenu, _ lines: [String]) { lines.forEach { target.addItem(makeMenuItem($0, enabled: false)) } }
    @objc private func runMenuAction(_ s: NSMenuItem) { (s.representedObject as? MenuAction)?.run() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { (item.representedObject as? MenuAction)?.valid?() ?? true }

    func refreshStatus() {
        let view = daemonArea.snapshot()
        let snap = view.coordination
        let busy = view.sessions.contains { $0.current != nil } || !snap.holders.isEmpty
        let sym = busy ? "rectangle.and.hand.point.up.left.filled" : "rectangle.and.hand.point.up.left"
        item.button?.image = NSImage(systemSymbolName: sym, accessibilityDescription: "mac-cu")
        item.button?.imagePosition = .imageLeft
        let waiters = snap.totalWaiters
        item.button?.title = waiters > 0 ? " 대기 \(waiters)" : ""
        item.button?.toolTip = waiters > 0 ? "mac-cu \(bundleVersion) · 대기열 \(waiters)" : "mac-cu \(bundleVersion)"
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { quitDaemon(); return .terminateLater }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addLabels(menu, ["mac-cu \(bundleVersion)"])
        menu.addItem(.separator())
        let view = daemonArea.snapshot()
        let sessions = view.sessions
        addLabels(menu, ["에이전트 세션"])
        addLabels(menu, sessions.isEmpty ? ["  연결된 세션 없음"] : sessions.map { label, pid, cur, queued in
            let pidTag = pid > 0 ? " (PID \(pid))" : ""
            if let cur {
                let elapsed = String(format: "%.1f초", Date().timeIntervalSince(cur.started))
                return "  " + [label + pidTag, toolNames[cur.tool] ?? cur.tool, cur.target, elapsed].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            if let queued {
                let elapsed = String(format: "%.1f초", Date().timeIntervalSince(queued.since))
                return "  \(label)\(pidTag) · 대기열 #\(queued.position) (\(queued.resource)) · \(elapsed)"
            }
            return "  \(label)\(pidTag) · 대기"
        })
        let snap = view.coordination
        if !snap.holders.isEmpty || !snap.queues.isEmpty {
            menu.addItem(.separator())
            addLabels(menu, ["점유 · 대기열"])
            let resources = Array(Set(snap.holders.keys).union(snap.queues.keys)).sorted { $0.key < $1.key }
            for res in resources {
                if let holder = snap.holders[res] {
                    let elapsed = String(format: "%.1f초", max(0, Date().timeIntervalSince(holder.acquiredAt)))
                    let title = "  \(res.label) · \(holder.label) · \(elapsed)"
                    if res == .desktopFocus {
                        let sub = NSMenu()
                        add(sub, "포커스 강제 해제") {
                            daemonArea.releaseFocus(holder.sessionID)
                        }
                        add(menu, title, submenu: sub)
                    } else {
                        addLabels(menu, [title])
                    }
                }
                for (idx, waiter) in (snap.queues[res] ?? []).enumerated() {
                    let elapsed = String(format: "%.1f초", max(0, Date().timeIntervalSince(waiter.enqueuedAt)))
                    addLabels(menu, ["    대기 #\(idx + 1) · \(waiter.label) (PID \(waiter.pid)) · \(elapsed)"])
                }
            }
        }
        if let tutor = view.status.str("tutor") {
            menu.addItem(.separator())
            addLabels(menu, [tutor])
            add(menu, "튜터 창 앞으로") { daemonArea.bringTutorFront() }
            add(menu, "튜터 종료") { daemonArea.stopTutor() }
        }
        menu.addItem(.separator())
        for p in [Permission.accessibility, .screenRecording] {
            let ok = p.isGranted, name = p == .accessibility ? "손쉬운 사용" : "화면 기록"
            add(menu, "\(name) \(ok ? "✓" : "✗")", ok ? nil : { showPermissionGuide(p) })
        }
        menu.addItem(.separator())
        let current = view.modes
        for choice in modeChoices {
            let sub = NSMenu()
            for v in choice.values {
                add(sub, modeLabels[v] ?? v, state: current[choice.name] == v ? .on : .off) { var m = modes(); m[choice.name] = v; _ = saveModes(m) }
            }
            add(menu, modeNames[choice.name] ?? choice.name, submenu: sub)
        }
        menu.addItem(.separator())
        add(menu, newVersion.map { "\($0)으로 업데이트" } ?? updateTitle) { showUpdateGuidance() }
        add(menu, "종료") { quitDaemon() }
    }
}

func showUpdateGuidance() {
    NSApplication.shared.setActivationPolicy(.accessory)
    let alert = NSAlert()
    alert.messageText = "mac-cu 수동 업데이트"
    alert.informativeText = "호스트에서 mac-computer-use@mac-pilot을 업데이트한 뒤, 설치된 스킬의 scripts/setup.py --agent codex (또는 claude)를 다시 실행하고 새 세션을 시작하세요."
    NSApp.activate(ignoringOtherApps: true); alert.runModal()
}
func runUpdateCommand() -> Never { showUpdateGuidance(); exit(0) }

// MARK: - Client

func openDaemon() {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g", "-n", "-a", daemonBundle.path, "--args", "--daemon"]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit()
}
#endif

#if canImport(HubApproval)
/// What the hosted app shows of the Mac area besides its snapshot. `MenuBar` above is only for the standalone daemon.
/// `HostedMac` makes it, so the configuration is there. The app keeps no copy of these values.
package struct MacMenu: Sendable {
    package enum Access: CaseIterable, Sendable {
        case accessibility, screenRecording
        fileprivate var permission: Permission { self == .accessibility ? .accessibility : .screenRecording }
        package var settings: URL { permission.settings }
    }

    package static var modeChoices: [(name: String, values: [String])] { MacControl.modeChoices }
    package var savedApps: URL { savedAllowList }

    package func setMode(_ name: String, _ value: String) -> Bool { modeResult(["\(name)=\(value)"]).1 == 0 }

    /// Never prompts. For Screen Recording a child process answers, for up to five seconds: do not call it on the main thread.
    package func isGranted(_ access: Access) -> Bool { access.permission.isGranted }

    /// Registers the app with macOS, which may show its own question. Only for a click of the person.
    /// It needs no running area.
    package static func ask(_ access: Access) {
        switch access {
        case .accessibility:
            PermissionGate.shared.requestAccessibility(promptKey: kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String)
        case .screenRecording: PermissionGate.shared.requestScreenRecording()
        }
    }

    /// Opens System Settings and the floating guide. Only for a click of the person.
    package func showGuide(_ access: Access) { showPermissionGuide(access.permission) }

    package func allowedApps() -> [String] { alwaysAllowed().sorted() }

    /// The front window of a running app. Nil without the permission: this never asks for it.
    /// Blocks for up to five seconds.
    package func picture(of app: String) -> CGImage? {
        guard PermissionGate.shared.screenRecordingGranted else { return nil }
        let running = NSWorkspace.shared.runningApplications.filter { [.regular, .accessory].contains($0.activationPolicy) }
        guard case .one(let index) = matchApp(running.map(identity), wanted: app.lowercased()) else { return nil }
        let target = running[index]
        guard target.processIdentifier != getpid(),
              !isProtectedTarget(name: target.localizedName ?? app, bundleID: target.bundleIdentifier) else { return nil }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        guard let number = windows?.first(where: {
            $0.int(kCGWindowOwnerPID as String) == Int(target.processIdentifier) && $0.int(kCGWindowLayer as String) == 0
        })?.int(kCGWindowNumber as String) else { return nil }
        let file = captureWindowURL()
        defer { try? FileManager.default.removeItem(at: file) }
        let status = PermissionGate.shared.perform(.capture) {
            shell("/usr/sbin/screencapture", ["-l", String(number), "-x", "-o", "-t", "png", file.path], timeout: 5).status
        }
        guard status == 0, let data = try? Data(contentsOf: file) else { return nil }
        return NSBitmapImageRep(data: data)?.cgImage
    }
}

extension HostedMac {
    package var menu: MacMenu { MacMenu() }
}
#endif

func stopDaemon(_ fd: Int32) { _ = writeLine(fd, ["mac-cu": "quit"]); readLines(fd) { _ in true }; close(fd) }

func connectDaemon(hello: [String: Any], socket: URL, start: () -> Void) -> Int32? {
    for attempt in 0..<2 {
        var fd = connectSocket(socket)
        if fd == nil { start(); for _ in 0..<50 where fd == nil { usleep(100_000); fd = connectSocket(socket) } }
        guard let fd else { fputs("mac-cu.app did not start from \(daemonBundle.path). Run setup.py.\n", stderr); return nil }
        guard let reply = exchange(fd, hello) else { close(fd); fputs("The mac-cu daemon did not answer.\n", stderr); return nil }
        if let error = reply.str("error") { close(fd); fputs(error + "\n", stderr); return nil }
        if attempt == 1 || !isNewer(bundleVersion, than: reply.str("version") ?? "0") { return fd }
        stopDaemon(fd)
    }
    return nil
}

func unsentReply(_ line: Data) -> [String: Any]? {
    guard let request = parseJSONDict(line) else { return nil }
    let message = "mac-cu could not reach its daemon (see stderr). Run setup.py."
    if let command = request.str("mac-cu") { return ["mac-cu": command, "error": message] }
    guard let id = request["id"] else { return nil }
    return ["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": message]]
}

#if !canImport(HubApproval)
func connectDaemon(hello: [String: Any]) -> Int32? {
    connectDaemon(hello: hello, socket: daemonSocket, start: openDaemon)
}

func runClient() -> Never {
    signal(SIGPIPE, SIG_IGN)
    let installedPath = daemonBundle.appendingPathComponent("Contents/MacOS/mac-cu").path
    let startedFromInstallation = executablePath(of: getpid()) == installedPath, apps = parentApps()
    let agent = (apps.first(where: hasIcon) ?? apps.first).map { $0.deletingPathExtension().lastPathComponent } ?? "terminal"
    let identity = MacAgentIdentity.detect(environment: ProcessInfo.processInfo.environment, directory: FileManager.default.currentDirectoryPath, parent: getppid(), fallbackAgent: agent)
    let hello: [String: Any] = ["mac-cu": "hello", "version": bundleVersion, "agent": agent, "identity": identity.json]
    let lock = NSLock(); var sock: Int32?, pending: [Int32: [String: Any]] = [:]
    func key(_ id: Any) -> String { (id is String ? "s" : "n") + "\(id)" }
    func connection() -> Int32? {
        lock.withLock {
            if let sock { return sock }
            guard let fd = connectDaemon(hello: hello) else { return nil }
            sock = fd
            Thread.detachNewThread {
                readLines(fd) { line in
                    if let m = parseJSONDict(line), m["result"] != nil || m["error"] != nil, let id = m["id"] { lock.withLock { pending[fd]?[key(id)] = nil } }
                    FileHandle.standardOutput.write(line + Data([0x0a])); return true
                }
                let orphaned = lock.withLock { () -> [String: Any] in if sock == fd { sock = nil }; return pending.removeValue(forKey: fd) ?? [:] }
                close(fd)
                // A daemon that exits mid-call (crash or restart) would otherwise leave the caller waiting forever.
                for id in orphaned.values {
                    _ = writeLine(1, ["jsonrpc": "2.0", "id": id, "error": ["code": -32000, "message": "The mac-cu daemon stopped before answering; the action may already have been delivered. Check the target state before retrying."]])
                }
            }
            return fd
        }
    }
    func checkInstallationBeforeRead() {
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        while poll(&input, 1, -1) < 0 && errno == EINTR {}
        guard input.revents & Int16(POLLIN) != 0, startedFromInstallation, lock.withLock({ sock == nil }), executablePath(of: getpid()) != installedPath else { return }
        installedPath.withCString { var args: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: $0), nil]; _ = execv($0, &args) }
        perror("mac-cu could not reload its installed MCP client")
    }
    readLines(STDIN_FILENO, beforeReadAtBoundary: checkInstallationBeforeRead) { line in
        var sent = false
        for _ in 0..<2 where !sent {
            guard let fd = connection() else { break }
            let id = parseJSONDict(line)?["id"]
            if let id { lock.withLock { pending[fd, default: [:]][key(id)] = id } }
            sent = writeAll(fd, line + Data([0x0a]))
            if !sent { lock.withLock { if sock == fd { sock = nil }; if let id { pending[fd]?[key(id)] = nil } } }
        }
        if !sent, let reply = unsentReply(line) { _ = writeLine(1, reply) }
        return true
    }
    exit(0)
}
func runQuitDaemonCommand() -> Never { if let fd = connectSocket(daemonSocket) { stopDaemon(fd) }; exit(0) }
func runStatusCommand(json: Bool) -> Never {
    let fd = connectSocket(daemonSocket)
    let reply = fd.flatMap { exchange($0, ["mac-cu": "status"]) }
    if let fd { close(fd) }
    print(statusText(reply, json: json))
    exit(0)
}
#endif

func statusText(_ reply: [String: Any]?, json: Bool) -> String {
    let empty: [String: Any] = ["running": false, "sessions": [], "holders": [], "queues": []]
    if json, let data = encodeJSON(reply ?? empty) { return String(decoding: data, as: UTF8.self) }
    guard let reply else { return "mac-cu daemon is not running." }
    var lines: [String] = []
    let version = reply.str("version") ?? "?"
    let sessions = reply.dicts("sessions") ?? []
    let holders = reply.dicts("holders") ?? []
    let queues = reply.dicts("queues") ?? []
    lines.append("mac-cu \(version) (running)")
    if let tutor = reply.str("tutor") { lines.append("Tutor: \(tutor)") }
    lines.append("Sessions (\(sessions.count)):")
    for s in sessions {
        let label = s.str("label") ?? "?"
        let pid = s.int("pid") ?? 0
        let state = s.str("state") ?? "idle"
        let tool = s.str("tool") ?? s.str("resource") ?? ""
        lines.append("  - \(label) (PID \(pid)) [\(state)] \(tool)")
    }
    if !holders.isEmpty {
        lines.append("Holders (\(holders.count)):")
        for h in holders {
            lines.append("  - \(h.str("resourceLabel") ?? h.str("resource") ?? "?"): \(h.str("label") ?? "?") (PID \(h.int("pid") ?? 0))")
        }
    }
    if !queues.isEmpty {
        lines.append("Queues (\(queues.count)):")
        for q in queues {
            let res = q.str("resourceLabel") ?? q.str("resource") ?? "?"
            let waiters = q.dicts("waiters") ?? []
            lines.append("  - \(res): " + waiters.map { "#\($0.int("position") ?? 0) \($0.str("label") ?? "?")" }.joined(separator: ", "))
        }
    }
    return lines.joined(separator: "\n")
}
