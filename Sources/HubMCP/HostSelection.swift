package import Foundation

package struct HostCopy {
    package let path: String?
    package let pid: Int32
    package let start: Double?
    package let age: TimeInterval?

    package init(path: String?, pid: Int32, start: Double?, age: TimeInterval?) {
        self.path = path
        self.pid = pid
        self.start = start
        self.age = age
    }

    package static func hasWindow(regular: Bool, windows: [CGSize]?) -> Bool {
        guard !regular, let windows else { return true }
        return windows.contains { $0.width >= 460 && $0.height >= 520 }
    }
}

package enum HostFailure: LocalizedError {
    case unavailable(String)
    /// The app runs and says why it does not serve this client.
    case refused(String)

    package var message: String {
        switch self {
        case let .unavailable(message), let .refused(message): message
        }
    }

    package var errorDescription: String? { message }
}

package protocol HostServices {
    associatedtype Link
    var now: TimeInterval { get }
    var path: String { get }
    var mayLaunch: Bool { get }
    var requiresHost: Bool { get }
    func observed(_ versions: Versions?)
    func dial() -> Link?
    func verify(_ link: Link) throws
    func greet(_ link: Link, hello: Hello, timeout: TimeInterval) throws -> Welcome
    func disconnect(_ link: Link)
    func copies() -> [HostCopy]
    func alive(_ copy: HostCopy) -> Bool
    func hasWindow(_ copy: HostCopy) -> Bool
    func terminate(_ copy: HostCopy) -> Bool
    func launch(_ path: String) -> Bool
    func acquireLock() -> Int32?
    func releaseLock(_ lock: Int32)
    func pause()
}

private enum Probe<Link> {
    case connected(Link, Welcome)
    case unavailable(Versions?)
    case silent
    case refused(String)
}

private enum LaunchAction {
    case poll, launch, fallback
    case replace(HostCopy)
}

extension HostServices {
    package func observed(_: Versions?) {}

    private func probe(_ hello: Hello, timeout: TimeInterval) -> Probe<Link> {
        observed(nil)
        guard let link = dial() else { return .unavailable(nil) }
        do {
            try verify(link)
        } catch {
            disconnect(link)
            return .unavailable(nil)
        }
        do {
            // A busy marker can take up to five seconds to become claimable.
            let limit = hello.tokens.isEmpty ? timeout : max(7, timeout)
            let welcome = try greet(link, hello: hello, timeout: limit)
            observed(welcome.versions)
            if welcome.versions.older(than: hello.versions) {
                disconnect(link)
                return .unavailable(welcome.versions)
            }
            if let reason = welcome.refusal {
                disconnect(link)
                return .refused(reason)
            }
            return .connected(link, welcome)
        } catch {
            disconnect(link)
            return .silent
        }
    }

    private func action(_ versions: Versions?, client: Versions, launched: Bool) -> LaunchAction {
        guard !launched else { return .poll }
        let listed = copies()
        let running = listed.filter(alive)
        guard !running.isEmpty else { return listed.isEmpty ? .launch : .poll }
        guard running.count == 1, let copy = running.first, copy.path == path else { return .fallback }
        if versions == nil && (copy.age ?? 0) < 10 { return .poll }
        guard copy.start != nil else { return .fallback }
        let update = HostUpdate.decide(client: client, host: versions, hasWindow: hasWindow(copy))
        return update == .replace ? .replace(copy) : .fallback
    }

    private func quit(_ copy: HostCopy, until deadline: TimeInterval) -> Bool {
        guard alive(copy) else { return true }
        guard !hasWindow(copy) else { return false }
        if !terminate(copy), alive(copy) { return false }
        while now < deadline && alive(copy) { pause() }
        return !alive(copy)
    }

    private func fallback() throws -> (Link, Welcome)? {
        if requiresHost { throw HostFailure.unavailable("No compatible GestureHub in the selected state folder") }
        return nil
    }

    private func result(_ answer: Probe<Link>, wait: Bool) throws -> (Link, Welcome)? {
        switch answer {
        case let .connected(link, welcome): return (link, welcome)
        case let .refused(reason) where wait: throw HostFailure.refused(reason)
        default: return nil
        }
    }

    // A verified peer already speaks the socket protocol. Even if its next dial fails,
    // a missed welcome must never turn into permission to replace it.
    private func awaitWelcome(_ hello: Hello, until deadline: TimeInterval) throws -> (Link, Welcome)? {
        while now < deadline {
            pause()
            guard now < deadline else { break }
            let answer = probe(hello, timeout: min(2, deadline - now))
            switch answer {
            case .silent, .unavailable: continue
            case .connected, .refused: return try result(answer, wait: true)
            }
        }
        return try fallback()
    }

    // A fallback probe never initiates an update or launch. Check support before yielding
    // the markers, then use one verified connection for the actual transfer.
    package func supportsHandoff(_ hello: Hello) -> Bool {
        var check = hello
        check.tokens = []
        guard case let .connected(link, welcome) = probe(check, timeout: 1) else { return false }
        disconnect(link)
        return welcome.refusedTokens != nil
    }

    package func transfer(_ hello: Hello) -> (Link, Welcome)? {
        var offer = hello
        offer.handoff = true
        guard case let .connected(link, welcome) = probe(offer, timeout: 7) else { return nil }
        guard welcome.refusedTokens?.isEmpty == true else {
            disconnect(link)
            return nil
        }
        return (link, welcome)
    }

    /// Status and quit must not launch or replace the application they are looking for.
    package func existingHost(_ hello: Hello) throws -> (Link, Welcome)? {
        guard let link = dial() else {
            guard !copies().contains(where: alive) else {
                throw HostFailure.unavailable("GestureHub is not answering.")
            }
            return nil
        }
        do {
            try verify(link)
            let welcome = try greet(link, hello: hello, timeout: 9)
            if let reason = welcome.refusal { throw HostFailure.refused(reason) }
            guard !welcome.versions.older(than: hello.versions) else {
                throw HostFailure.unavailable("GestureHub is out of date.")
            }
            return (link, welcome)
        } catch {
            disconnect(link)
            throw error
        }
    }

    /// Only the lock holder may start or replace a copy. Always probe again after winning the lock.
    package func connect(_ hello: Hello, wait: Bool) throws -> (Link, Welcome)? {
        let deadline = now + 15
        let first = probe(hello, timeout: wait ? 2 : 0.5)
        if case .silent = first, wait { return try awaitWelcome(hello, until: deadline) }
        guard case .unavailable = first else { return try result(first, wait: wait) }
        guard wait else { return nil }
        guard mayLaunch else { return try fallback() }
        return try resolve(hello, until: deadline)
    }

    private func resolveProbe(_ answer: Probe<Link>, hello: Hello,
                              until deadline: TimeInterval) throws -> (Link, Welcome)? {
        if case .silent = answer { return try awaitWelcome(hello, until: deadline) }
        return try result(answer, wait: true)
    }

    private func resolve(_ hello: Hello, until deadline: TimeInterval) throws -> (Link, Welcome)? {
        var lock: Int32?
        defer { lock.map(releaseLock) }
        var launched = false
        let latest = deadline + 10
        var deadline = deadline
        while now < deadline {
            // Recheck the socket after winning, even if the previous owner disappeared.
            lock = lock ?? acquireLock()
            let timeout = min(2, deadline - now)
            let answer = probe(hello, timeout: timeout)
            guard case let .unavailable(versions) = answer else {
                return try resolveProbe(answer, hello: hello, until: deadline)
            }
            guard lock != nil else { pause(); continue }
            switch action(versions, client: hello.versions, launched: launched) {
            case .poll: pause()
            case .fallback: return try fallback()
            case .launch:
                guard launch(path) else { return try fallback() }
                launched = true
                pause()
            case let .replace(copy):
                let last = probe(hello, timeout: timeout)
                if case .unavailable = last {
                    // AppKit can take the entire five-second Mac drain, even after a late probe.
                    deadline = min(latest, max(deadline, now + 10))
                    guard quit(copy, until: deadline) else { return try fallback() }
                    pause()
                    continue
                }
                return try resolveProbe(last, hello: hello, until: deadline)
            }
        }
        return try fallback()
    }
}
