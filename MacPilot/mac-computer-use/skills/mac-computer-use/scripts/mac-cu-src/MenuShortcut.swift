#if canImport(HubInput)
import HubInput
#endif
import ApplicationServices

/// The menu item of a shortcut with cmd, in an app that is behind another one.
///
/// There macOS turns off the commands that need the key window: Copy, Paste, Save, Find and many more. Their shortcut
/// does nothing, and a press on such an item does nothing either, although the app answers it as done. So only the item
/// says whether the shortcut can act.
struct MenuShortcut {
    /// `on`: an item that can act has the shortcut. `off`: the whole menu bar was read, and each item with it is off.
    /// `none`: no item with it was found. `unknown`: items disagree, or one does not say whether it is on, or the look
    /// ended early. Only `off` is a reason to keep a key back.
    enum State { case on, off, none, unknown }
    let state: State
    /// The item that the answer names. Nil: none was found.
    let item: MenuCommand?
    /// The look ended before the whole menu bar was read.
    let isPartial: Bool

    /// Nil: the look is not needed. It takes up to a second, and it ends early when the call is cancelled.
    init?(_ action: [String: Any], session: Session, call: MacCall) {
        guard call.list == .new, isBehind(session, call), action.str("type") == "press_key",
              let combo = action.str("key"), let key = MenuKey(combo) else { return nil }
        var walk = MenuWalk(key: key, isCancelled: call.isCancelled)
        if let bar = limited(element(attribute(session.root, kAXMenuBarAttribute)), menuAnswerSeconds) {
            walk.search(bar, [], level: 0)
        }
        let isOn = walk.matches.map(\.isOn)
        isPartial = walk.isPartial
        item = zip(walk.matches, isOn).first { $0.1 == true }?.0 ?? walk.matches.first
        if isOn.isEmpty { state = isPartial ? .unknown : .none }
        else if isOn.allSatisfy({ $0 == true }) { state = .on }
        else { state = !isPartial && isOn.allSatisfy { $0 == false } ? .off : .unknown }
    }

    /// What the answer says about a key that was sent. Nothing here proves that the app did something with it.
    /// `isPage`: a web page has the keyboard focus.
    func note(app: String, isPage: Bool) -> String {
        let next = "Read the app; else try the foreground."
        guard let item else {
            return isPartial ? ": the menus were not read to their end, so nothing confirms it. " + next
                : ": found no menu item with this shortcut, so nothing confirms it. " + next
        }
        switch state {
        case .on: return ": " + item.name
        case .off:
            let why = isPage ? "a web page can have a shortcut of its own"
                : "it is not clear whether a web page has the keyboard focus"
            return ": \(item.name) is off while \(app) is behind another app. The key was sent, because \(why). \(next)"
        case .none, .unknown: return """
            : \(item.name) has this shortcut, but it is not clear whether it can act behind another app. The key was \
            sent. \(next)
            """
        }
    }
}

/// How long an app may take for one answer about its menus. A look asks for hundreds of them.
let menuAnswerSeconds: Float = 0.5

/// One look through the menus for the items with a shortcut, in the order of the menus, as AppKit does it. An app can
/// have any number of items and answer each question late, and meanwhile the call holds the app.
private struct MenuWalk {
    private static let seconds = 3.0, items = 3000, depth = 16

    let key: MenuKey
    let isCancelled: () -> Bool
    private let end = MacDesktop.current.now() + Self.seconds
    private var count = 0
    private(set) var matches: [MenuCommand] = []
    private(set) var isPartial = false

    init(key: MenuKey, isCancelled: @escaping () -> Bool) { (self.key, self.isCancelled) = (key, isCancelled) }

    /// Before each question to the app.
    private mutating func mayGoOn() -> Bool {
        if isCancelled() || count >= Self.items || MacDesktop.current.now() >= end { isPartial = true }
        return !isPartial
    }

    /// True: an item that is on was found, and the first of these counts.
    @discardableResult mutating func search(_ node: AXUIElement, _ path: [String], level: Int) -> Bool {
        guard mayGoOn() else { return false }
        for child in children(node) {
            if level >= Self.depth { isPartial = true }
            guard mayGoOn() else { return false }
            count += 1
            _ = limited(child, menuAnswerSeconds)
            // A menu is only the box around its items.
            let isMenu = axRole(child) == kAXMenuRole
            guard isMenu || mayGoOn() else { return false }
            let own = isMenu ? path : path + [string(child, kAXTitleAttribute) ?? ""]
            if !isMenu, MenuKey(child) == key {
                let found = MenuCommand(node: child, path: own)
                matches.append(found)
                if found.isOn == true { return true }
            }
            if search(child, own, level: level + 1) { return true }
        }
        return false
    }
}

struct MenuCommand {
    let node: AXUIElement, path: [String]
    var name: String { path.joined(separator: " > ") }
    /// Nil: the item does not say it.
    var isOn: Bool? { flag(node, kAXEnabledAttribute) }
    var isOff: Bool { isOn == false }

    /// For a command that is off. Behind another app a single action gets its receipt all the same: the foreground can do
    /// it. Without a receipt the answer must not ask for one.
    func refusal(_ session: Session, _ call: MacCall) -> ToolError {
        guard isBehind(session, call) else { return ToolError("\(name) is off now, so nothing was done.") }
        call.needsFront = true
        let (front, reason): (String, RecoveryReason) = switch call.receipt {
        case _ where modes()["input"] == "background": ("The person allows only the background.", .unknown)
        case .ready: ("""
            In the foreground it can work: read this window with get_app_state without query, then send the same single \
            action with foreground, the receipt, expected and observed.
            """, .foregroundReadback)
        case .batch: ("""
            In the foreground it can work, but only an act with one single action gives the receipt for that. So send \
            this action alone, without foreground.
            """, .invalidCall)
        case .none: ("""
            In the foreground it can work, but this answer has no receipt for that, because the app has no window with \
            the keyboard focus. Read the app with get_app_state.
            """, .staleTarget)
        }
        let instead = switch MenuKey(node) {
        case MenuKey("cmd+a"): " Instead, select_text selects a text."
        case MenuKey("cmd+c"): " Instead, the tree has a text of up to \(MacLimits.treeText) characters."
        case MenuKey("cmd+v"): " Instead, type_text and set_value write a text."
        default: ""
        }
        return ToolError("""
            \(name) is off while \(session.name) is behind another app, so nothing was sent.\(instead) \(front)
            """, reason: reason)
    }
}

/// The target gets its input behind another app.
func isBehind(_ session: Session, _ call: MacCall) -> Bool { call.focus == nil && frontmostPID() != session.pid }

/// A shortcut with cmd as a place on the keyboard. So cmd++ and cmd+shift+= are the same, and the keyboard layout does
/// not matter.
private struct MenuKey: Equatable {
    let code: CGKeyCode, flags: CGEventFlags

    private init?(_ character: Character, _ flags: CGEventFlags) {
        guard let lower = character.lowercased().first, let key = macCuKeyLookup(lower, withCommand: true) else { return nil }
        self.init(code: key.code, flags: flags.union(key.extraFlags))
    }

    private init(code: CGKeyCode, flags: CGEventFlags) { (self.code, self.flags) = (code, flags) }

    init?(_ combo: String) {
        guard let (key, code, flags) = try? keyCombination(combo), flags.contains(.maskCommand) else { return nil }
        if let code { self.init(code: code, flags: flags) } else if let character = key.first { self.init(character, flags) } else { return nil }
    }

    /// The bits of `AXMenuItemCmdModifiers`: without 8 the item has cmd.
    init?(_ item: AXUIElement) {
        guard let character = (attribute(item, kAXMenuItemCmdCharAttribute) as? String),
              let bits = attribute(item, kAXMenuItemCmdModifiersAttribute) as? Int, bits & 8 == 0 else { return nil }
        let names: [(Int, CGEventFlags)] = [(1, .maskShift), (2, .maskAlternate), (4, .maskControl), (16, .maskSecondaryFn)]
        let flags = names.reduce(CGEventFlags.maskCommand) { bits & $1.0 == 0 ? $0 : $0.union($1.1) }
        if let code = attribute(item, kAXMenuItemCmdVirtualKeyAttribute) as? Int {
            guard let code = CGKeyCode(exactly: code) else { return nil }
            self.init(code: code, flags: flags)
        } else if let first = character.first {
            self.init(first, flags)
        } else { return nil }
    }
}
