#if canImport(HubCatalog)
import HubCatalog
#endif

/// The lists that serve the Mac tools, and what several of them share.
enum MacTool {
    /// `get_app_state`, `act` and `tutor`. The old list has the same names.
    static let both: Set<ToolList> = [.new, .macCU]

    static let accessibility = Requirement.permission("""
        Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security
        """)
    static let appApproval = Requirement.approval("the person allows each app once for each session, or for always")

    /// Only a call with a picture needs it.
    static let picture = Requirement.permission("Screen Recording, only for screenshot true")

    static let app = Parameter("app", .string, """
        Name or bundle identifier. An app that is not running is started
        """, required: true)

    static let screenRecording = """
        without it a text comes instead of the picture. System Settings opens once for the person, not while another \
        session holds the desktop focus; the text says which. That call can take up to \
        \(MacLimits.settingsSeconds) s longer
        """

    static let screenshot = Parameter("screenshot", .boolean, """
        Adds a picture of the window. Needs the permission Screen Recording: \(screenRecording)
        """)
        .with { $0.fallback = false }

    /// Only its hook starts the program that draws on the screen. The plugin for Codex has none.
    static let hook = "with the plugin for Claude Code"

    static let guides = Parameter("guides", .boolean, """
        Adds the place and size as @x,y w×h to the elements that have them, and numbered boxes for up to \
        \(MacLimits.guideBoxes) of them on the picture and, \(hook) and not with the mode show=off, for a few seconds \
        on the real window. The numbers are pixels of the picture, and without a picture points of the window, from its top left. act then \
        gives the full tree. Status items have none
        """).with { $0.fallback = false }

    /// The second wait is that for a section, MacWorker.swift. No parameter changes it.
    static func queue(_ fallback: Double, _ description: String) -> Parameter {
        let text = """
            \(description). While a call of another session runs in the same place, the call can wait up to \
            \(MacLimits.sectionSeconds) s more; that time is fixed
            """
        return Parameter("queue_seconds", .number(MacLimits.queueSeconds), text).with { field in
            field.unit = "seconds"
            field.fallback = .number(fallback)
            field.old = ["wait"]
        }
    }

    static func element(_ description: String) -> Parameter {
        Parameter("element", .integer(0...MacLimits.open), description, required: true)
    }

    // MARK: Refusals

    /// The code of the answer is the reason in `recovery`, and the cure is the sentence that the answer gives.
    static func failure(_ reason: RecoveryReason, _ cause: String) -> Failure {
        let hint = reason.instruction.hint
        return Failure(reason.rawValue, cause, cure: hint)
    }

    static let device = Failure("refused", """
        the app is Simulator, iPhone Mirroring or an iPhone, iPad, Apple Watch, Apple TV or Vision Pro
        """, cure: "Use the tools for simulators and physical devices of GestureHub")

    static let protectedApps = """
        the app is System Settings, Keychain Access, Passwords or another security surface of macOS. Only tutor may \
        point at it
        """

    /// What a tool that reads or operates an app can answer before it does anything.
    static func refusals(busy: String, surface: String = protectedApps) -> [Failure] { [
        failure(.accessibility, "the permission Accessibility is missing"),
        failure(.approvalDenied, "the person did not allow the app"),
        failure(.approvalTimeout, "nobody answered the question for \(MacLimits.approvalSeconds) s"),
        failure(.protectedSurface, surface),
        failure(.resourceBusy, busy),
        device
    ] }
}
