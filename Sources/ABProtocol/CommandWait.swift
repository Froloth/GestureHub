/// How long a command works when its `timeoutMs` is absent. The router, the catalog and its help read it here.
public enum CommandWait {
    /// The `timeoutMs` of every command except the watch of `events.subscribe`.
    public static let range = 1...600_000
    /// The `timeoutMs` of `events.subscribe`. Without it the watch has no end.
    public static let watchRange = 1...86_400_000

    public static func milliseconds(for method: RPCMethod) -> Int {
        switch method {
        case .pageOpen, .pageBack, .pageForward, .pageReload, .tabNew, .sessionResume, .sessionRelaunch: 30_000
        case .downloadWait: 30_000
        case .downloadStart: 60_000
        case .pageFrames, .pageFeed: 30_000
        case .controlWaitHumanDone: 60_000
        default: 10_000
        }
    }

    /// The person's action waits as long as the command of the same name.
    public static func milliseconds(for action: HumanAction) -> Int {
        switch action {
        case .navigate, .back, .forward, .reload, .tabNew: milliseconds(for: .pageOpen)
        default: milliseconds(for: .pageClick)
        }
    }
}
