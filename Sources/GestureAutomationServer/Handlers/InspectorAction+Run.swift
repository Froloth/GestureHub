import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorTurbo
import WebInspectorKit

extension InspectorAction: CatalogAction {
    /// The page did what the call asked for, so its answer stays when somebody cancels it late.
    static func completedChange(_ checked: CheckedCall?) throws -> Bool {
        guard let checked, checked.entry.tool == "webinspector" else { return false }
        switch Self(rawValue: checked.entry.action) {
        case .eval, .navigate, .reload: return true
        case .console, .network:
            return try checked.arguments.value("reload") == true || checked.arguments.value("navigate_url", as: String.self) != nil
        case .list, .screenshot, .cookies, nil: return false
        }
    }

    func request(_ args: Arguments, command: Bool) throws -> (WebInspectorQuery, WebInspectorAction) {
        var query = WebInspectorQuery(device: try args.value("device"))
        if self != .list {
            query.app = try args.value("app")
            query.page = try args.value("page")
        }
        let action: WebInspectorAction
        switch self {
        case .list: action = .listTargets
        case .eval: action = try .evaluateJS(code: args.require("code"), awaitPromise: args.require("await"))
        case .navigate: action = try .navigate(url: args.require("url"))
        case .reload: action = .reload
        case .screenshot: action = .captureScreenshot
        case .console, .network:
            let capture = try WebInspectorCaptureOptions(seconds: args.require("seconds"), reload: args.require("reload"),
                                                         url: command ? nil : args.value("navigate_url"))
            if self == .network {
                action = try .readNetwork(capture, headers: args.require("headers"), bodies: args.require("bodies"))
            } else { action = .readConsole(capture) }
        case .cookies: action = try .readCookies(name: args.value("name"), includeValues: args.require("values"))
        }
        return (query, action)
    }

    func run(_ args: Arguments, on call: SimulatorCall) throws -> GestureMCPServer.Output {
        let (input, action) = try request(args, command: false)
        var query = input
        let token: String? = self == .list ? nil : try args.value("token")
        let server = call.server
        let client = server.webInspector as? WebInspectorClient
        let includeUSB = client?.includeUSBDevices
        if let token, call.list == .new {
            guard let lease = try server.store.checkedLease(token: token) else { throw GestureHubError("Unknown lease.") }
            try server.store.authorize(server.simulatorCaller, udid: lease.udid, intent: .operate, token: token)
            if query.device == nil { query.device = lease.udid }
            client?.includeUSBDevices = false
        }
        client?.cancelled = { call.cancel?.isCancelled == true }
        client?.prepareSimulator = { id in
            guard (try? server.store.authorize(server.simulatorCaller, udid: id, intent: .operate, token: token)) != nil else { return }
            try server.wakeIfPaused(id)
        }
        client?.checkDevice = { try server.authorizeWebInspector($0, token: token, hasBegun: $1) }
        defer {
            client?.prepareSimulator = nil
            client?.checkDevice = nil
            client?.cancelled = { false }
            if let includeUSB { client?.includeUSBDevices = includeUSB }
        }
        var release: (() -> Void)?
        defer { release?() }
        let gate: WebInspectorAuthorizer? = self == .list ? nil : { target in
            try server.authorizeWebInspector(target, token: token)
            guard target.connectionKind == .device, let device = server.physicalAllowance.allowedDevice else { return }
            switch action {
            case .evaluateJS, .navigate, .reload: break
            case .readNetwork(let capture, _, _), .readConsole(let capture):
                guard capture.reload || capture.url != nil || capture.disableCache else { return }
            case .listTargets, .captureScreenshot, .readCookies: return
            }
            release = try server.beginDeviceWrite(device.identifier, action: action.name)
            try call.cancel?.check()
        }
        let result: WebInspectorResult
        do { result = try server.webInspector.perform(action, on: query, authorize: gate) }
        catch {
            // `cancelled` promises that nothing went out to the page.
            if (error as? WebInspectorError)?.followsChange != true { try call.cancel?.check() }
            throw error
        }
        switch result {
        case .listing(let listing):
            return .object(GestureMCPServer.plain(listing) as? [String: Any] ?? [:])
        case .text(let text):
            if self == .navigate || self == .reload { return call.done(.sent, text, unchecked: "page load") }
            return .text(text)
        case .lines(let lines):
            let empty = self == .console ? "No console messages" : self == .network ? "No network events" : "No cookies"
            return .text(lines.isEmpty ? empty : lines.joined(separator: "\n"))
        case .screenshot(let shot):
            let (data, mime) = GestureMCPServer.reencodeJPEG(shot.imageData, maxSide: nil) ?? (shot.imageData, shot.mimeType)
            return .image(data, mime: mime, note: "viewport \(shot.width)x\(shot.height) css px, \(data.count)B")
        }
    }
}

extension InspectorCommand {
    package func run(_ call: CommandCall, backend: WebInspectorBackend = WebInspectorClient(), cancel: CancellationFlag? = nil) throws -> WebInspectorResult {
        guard let inspector = InspectorAction(rawValue: call.entry.action) else { throw GestureHubError("Unknown inspector action") }
        if call.words.count == 1 { return try perform(.listTargets, query: .init(), backend: backend, cancel: cancel) }
        let (query, action) = try inspector.request(call.arguments, command: true)
        return try perform(action, query: query, backend: backend, cancel: cancel)
    }
}
