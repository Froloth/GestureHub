internal import ABCore
internal import Foundation

package struct PortalUsageError: Error, Equatable {
    package var message: String
}

/// The options of `browserctl portal`.
package struct PortalOptions: Equatable, Sendable {
    static let sessionVariable = "BROWSERHUB_SESSION"
    /// Set in tests and headless checks: the portal then refuses before AppKit or the daemon is touched.
    static let disableVariable = "BROWSERHUB_NO_PORTAL"

    static let usage = """
        usage: browserctl portal --session <S> [--owner <O>] [--full | --crop <x,y,w,h>] [--with-parent]

          Opens a small window on the page of a running headless session, for the person who answers a gate.
          It takes control of the session, shows the gate region (or the whole page) and sends the pointer,
          the keyboard and pasted text to the page. Closing it hands back the control it took; a session its
          owner already controlled stays with that owner unless the hand-back button is pressed.

          --session <S>      the session. Defaults to $\(sessionVariable), then "default".
          --owner <O>        the control owner. Defaults to portal-<pid>.
          --full             always shows the whole viewport.
          --crop <x,y,w,h>   shows this viewport rectangle, in CSS pixels.
          --with-parent      closes when the process that started the portal exits.

          Without --full or --crop the window follows the gate and closes once the gate is confirmed cleared.
          Cmd-F switches between the region and the whole page, Cmd-V pastes, Cmd-W closes.
          \(disableVariable)=1 refuses to open a window.
        """

    enum Command: Equatable, Sendable {
        case help
        case open(PortalOptions)
    }

    var session: SessionID
    var owner: ControlOwner
    var explicitFull = false
    var explicitCrop: ViewportRect?
    var withParent = false
    /// Shows the page and leaves the control where it is. Only the window of the app looks on.
    package var isWatching = false

    /// The window follows the gate and closes when it clears: neither `--full` nor `--crop` was given.
    var isAutoGate: Bool { !explicitFull && explicitCrop == nil && !isWatching }

    /// True when `BROWSERHUB_NO_PORTAL` is `1`, `true` or `yes` in any case.
    package static func isDisabled(environment: [String: String]) -> Bool {
        guard let value = environment[disableVariable]?.lowercased() else { return false }
        return ["1", "true", "yes"].contains(value)
    }

    static func parse(
        _ words: [String], environment: [String: String], pid: Int32
    ) throws(PortalUsageError) -> Command {
        var raw = RawOptions()
        var index = 0
        while index < words.count {
            let word = words[index]
            switch word {
            case "--help", "-h": return .help
            case "--full": raw.full = true
            case "--with-parent": raw.withParent = true
            case "--session", "--owner", "--crop":
                guard index + 1 < words.count else { throw PortalUsageError(message: "\(word) needs a value") }
                index += 1
                raw.values[word] = words[index]
            default:
                throw PortalUsageError(message: "unknown argument \(word)")
            }
            index += 1
        }
        return .open(try raw.resolved(environment: environment, pid: pid))
    }

    /// `x,y,w,h`: four finite numbers with a positive width and height.
    static func parseCrop(_ text: String) throws(PortalUsageError) -> ViewportRect {
        let numbers = text.split(separator: ",", omittingEmptySubsequences: false)
            .map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == 4, let x = numbers[0], let y = numbers[1], let width = numbers[2],
            let height = numbers[3]
        else { throw PortalUsageError(message: "--crop needs four numbers: x,y,w,h") }
        let rect = ViewportRect(x: x, y: y, width: width, height: height)
        guard rect.isValid else {
            throw PortalUsageError(message: "--crop needs finite numbers with a width and height above 0")
        }
        return rect
    }
}

extension PortalOptions {
    /// The options of the browser window: the whole page, with the control or without it.
    package init(session name: String, owner: String, isWatching: Bool) throws(PortalUsageError) {
        let words = RawOptions(values: ["--session": name, "--owner": owner], full: true)
        self = try words.resolved(environment: [:], pid: 0)
        self.isWatching = isWatching
    }

    /// The words that give these options again. `--with-parent` stays with the command that has the parent.
    var line: [String] {
        var words = ["--session", session.rawValue, "--owner", owner.ownerToken]
        if explicitFull { words.append("--full") }
        if let area = explicitCrop {
            words += ["--crop", [area.x, area.y, area.width, area.height].map { "\($0)" }.joined(separator: ",")]
        }
        return words
    }

    package var sessionName: String { session.rawValue }
    package var ownerName: String { owner.ownerToken }
}

/// The words of the command line before they are checked.
private struct RawOptions {
    var values: [String: String] = [:]
    var full = false
    var withParent = false

    func resolved(environment: [String: String], pid: Int32) throws(PortalUsageError) -> PortalOptions {
        guard !(full && values["--crop"] != nil) else {
            throw PortalUsageError(message: "use either --full or --crop")
        }
        let sessionName =
            values["--session"] ?? environment[PortalOptions.sessionVariable] ?? SessionID.default.rawValue
        let session: SessionID
        let owner: ControlOwner
        do {
            session = try SessionID(sessionName)
            owner = try ControlOwner(values["--owner"] ?? "portal-\(pid)")
        } catch {
            throw PortalUsageError(message: [error.message, error.hint].compactMap(\.self).joined(separator: ": "))
        }
        var options = PortalOptions(session: session, owner: owner)
        options.explicitFull = full
        options.explicitCrop = try values["--crop"].map(PortalOptions.parseCrop)
        options.withParent = withParent
        return options
    }
}
