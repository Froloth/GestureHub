import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine

/// The part of the server that the catalog drives: the tool lists, `help`, and the calls that have an entry.
extension GestureMCPServer {
    package static let catalog = Catalog(
        SimulatorCatalog.entries,
        appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
        summaries: SimulatorCatalog.summaries, common: [.command: SimulatorCatalog.commonOptions],
        settings: [.command: SimulatorCatalog.settings])

    /// Preserve the published tool order. Only the two compatibility lists use their original schemas.
    public static func tools(on list: ToolList) -> [[String: Any]] {
        switch list {
        case .legacy: return legacyToolDefinitions + [Catalog.helpTool]
        case .simulator: return v2ToolDefinitions + [Catalog.helpTool]
        default:
            let made = catalog.tools(on: list)
            return v2ToolDefinitions.compactMap { old in made.first { name(of: $0) == name(of: old) } } + [Catalog.helpTool]
        }
    }

    static func name(of tool: [String: Any]) -> String { tool["name"] as? String ?? "" }

    // MARK: Calls

    /// The helper of the device checks a forwarded call once more and before it does anything, so only it reads a file
    /// that the call names: a pipe has its content once. Nothing is read for a call that is cancelled already.
    func check(_ name: String, _ arguments: [String: Any], isForwarded: Bool, cancel: CancellationFlag?) throws -> CheckedCall {
        try cancel?.check()
        let files: Files = isForwarded ? .elsewhere : .reading { try cancel?.check() }
        return try ServedList(Self.catalog, on: list).check(name, arguments, files: files)
    }

    /// Runs a checked call on the device of its token.
    func run(_ call: CheckedCall, cancel: CancellationFlag?) throws -> Output {
        let backend = SimulatorCall(server: self, cancel: cancel)
        defer { observe?(call.entry, call.arguments) }
        return switch call.entry.tool {
        case "physical": try PhysicalAction.run(call, on: backend)
        case "webinspector": try InspectorAction.run(call, on: backend)
        case "library": try LibraryAction.run(call, on: backend)
        case "device": try DeviceAction.run(call, on: backend)
        case "gesture": try GestureAction.run(call, on: backend)
        case "input": try InputAction.run(call, on: backend)
        case "inspect": try InspectAction.run(call, on: backend)
        case "app": try AppAction.run(call, on: backend)
        default: throw GestureHubError("No handler for \(call.entry.name).")
        }
    }

    // MARK: Help

    private static let hostedSearch = catalog.indexed(on: .new)
    private static let simulatorSearch = catalog.indexed(on: .simulator)
    private static let legacySearch = catalog.indexed(on: .legacy)

    func help(_ arguments: [String: Any]) throws -> String {
        let source = switch list {
        case _ where arguments["query"] == nil: Self.catalog
        case .simulator: Self.simulatorSearch
        case .legacy: Self.legacySearch
        default: Self.hostedSearch
        }
        let catalog = source.with { self.liveState($0) }
        return try catalog.help(arguments, on: list)
    }

    /// Whether this connection can run the action now. It asks no device and no person.
    private func liveState(_ needs: [Requirement]) -> LiveState {
        guard needs.contains(.lease) else { return .unknown }
        let devices = heldTokens.compactMap { store.lease(token: $0)?.udid }
        guard !devices.isEmpty else {
            return .unavailable(reason: "this connection has no device", cure: "\(list.acquire) gives a token")
        }
        return Self.liveState(needs, families: heldFamilies(devices))
    }

    /// The state for a caller who has a device. `families`: those of its devices, as far as they are known.
    static func liveState(_ needs: [Requirement], families: Set<String>) -> LiveState {
        for case let .family(wanted) in needs {
            if families.isEmpty { return .unknown }
            if families.isDisjoint(with: wanted) {
                return .unavailable(reason: "the leased device is of another family",
                                    cure: "Acquire \(wanted.joined(separator: " or "))")
            }
        }
        return needs.contains { if case .state = $0 { true } else { false } } ? .unknown : .available
    }
}

extension GestureMCPServer {
    // MARK: Instructions

    /// The first sentence, because some agents cut long instructions.
    private static let helpFirst = "Call help when you do not know an action: help {} lists all, help {\"query\":\"…\"} finds one, "
        + "help {\"tool\":\"gesture\",\"action\":\"tap\"} gives its parameters, limits and errors."

    /// The text that a client of this list gets when it connects.
    static func instructions(on list: ToolList) -> String {
        switch list {
        case .legacy: "도구를 모르면 help를 부른다. help {\"query\":\"영어 낱말\"}로 찾고 help {\"tool\":\"tap\"}으로 자세히 본다.\n"
            + legacyInstructions
        case .simulator: helpFirst + "\n" + instructions
        default: helpFirst + "\n" + newInstructions
        }
    }

    static let newInstructions = """
    GestureHub drives Xcode simulators (iPhone, iPad, Watch, TV, Vision Pro) and allowed physical devices.
    1) device list → device acquire (udid or name/runtime/family; boot, create) → token. 2) Pass token to gesture/input/inspect/app.
    3) device release when done. x and y are fractions 0-1 of the portrait screen, origin top left, also after rotation
    (physical: points). An unknown or unused parameter is an error, and nothing is sent.
    effect in a result: verified was read back; sent was delivered and not checked; partial and none say what was not done.
    Prefer inspect describe (AX tree, changes on repeat), or describe:true where an action has it, over screenshots.
    Protected devices cannot be leased; busy ones wait wait_seconds. Ask a holder with device handoff_request; never force.
    Use device sessions to inspect active agents and queues; finish or release promptly when a Handoff: or Queue: line appears.
    library needs no lease. physical needs allow on each connection. The app retains approval and XCTest for 24h (86400 s) across release.
    """
}
