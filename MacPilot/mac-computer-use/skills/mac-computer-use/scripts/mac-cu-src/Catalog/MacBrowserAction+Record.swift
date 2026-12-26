#if canImport(HubCatalog)
import HubCatalog
#endif

extension MacBrowserAction {
    private static let since = """
        Only what happened after mac-cu connected to the tab. The first page, click, js, network or console connects; \
        then use browser reload and call this again
        """

    private static let chosen = """
        Only what happened after the start of this Chrome, open or select_tab connected mac-cu to the tab. For earlier \
        requests use browser reload and call this again
        """

    private static let idle = """
        . After \(MacLimits.extensionIdleMinutes) minutes without a call the connection ends and the record is lost
        """

    /// Pictures and what the browser recorded.
    var recordEntry: Entry {
        switch self {
        case .screenshot: Self.pictureEntry
        case .network: Self.networkEntry
        case .responseBody: Self.bodyEntry
        case .console: Self.consoleEntry
        default: Self.cookieEntry
        }
    }

    private static let pictureEntry = Self.screenshot.make("Take a picture", [
        "image", "capture", "picture", "see", "look", "photo"
    ], engines: pictures)

    private static let pictures: Engines = {
        var engines = Engines(
            "The whole front window of the browser", both: "The visible part of the page, one pixel for each CSS pixel",
            isScript: false, appleNeeds: [recording])
        engines.sendsEvents = false
        return engines
    }()

    /// Not that of get_app_state: here the missing picture is an error, and no window opens on a busy desktop.
    static let recording = Requirement.permission("""
        Screen Recording. Without it the call is an error, System Settings opens for the person, and the call can take \
        up to \(MacLimits.settingsSeconds) s longer. While another session holds the desktop focus longer than \
        the seconds in wait, nothing opens and the error is about the desktop focus
        """)

    private static let columns = "ID, method, status, type and address. "

    private static let filter = Parameter("filter", .text, "Part of the address, in any case")

    private static let networkEntry = Self.network.make("List the requests of the page", [
        "requests", "request", "http", "api", "xhr", "fetch", "traffic", "status", "calls", "response", "returned",
        "server"
    ], [filter, limit], engines: .init(
        """
            Type, status, time in ms, size in bytes and address of the requests of this page, from its performance \
            records. No method, no headers, no body, no ID
            """,
        columns + since + idle, columns + chosen)).with { entry in
        entry.limits = [Limit("requests that extension and devtools keep", MacLimits.keptRequests)]
        entry.effect = Effect(unproved: """
            headers and the body of a request are never shown; browser response_body gives the body of an answer
            """)
    }

    private static let bodyEntry = Self.responseBody.make("""
        Show the body that a server answered, such as its JSON. Not with apple_events
        """, [
        "json", "answer", "returned", "content", "api", "request", "network", "data", "show"
    ], [
        Parameter("request_id", .union([.string, .number]), """
            The ID in front of the row in browser network of the same engine
            """, required: true)
    ], more: #","request_id":"1234.56""#, engines: .init(nil, both: "")).with { entry in
        entry.limits = [Limit("text, the answer says when it is cut", MacLimits.bodyText, "characters")]
        entry.effect = Effect(proves: "the text of the body. Of a binary body only its size")
        entry.errors.append(Failure("unknown", """
            the browser no longer has the body, for example after another page was loaded
            """,
                                    cure: "Use browser reload, then browser network for the new ID"))
    }

    private static let consoleEntry = Self.console.make("""
        Read the messages of the JavaScript console and uncaught errors
        """, [
        "log", "logs", "errors", "messages", "warnings", "debug", "exceptions"
    ], [limit], engines: .init("""
        Only what the page wrote after the first script of mac-cu ran in it: log, info, warn, error and uncaught \
        errors
        """,
                               since + idle, chosen)).with { entry in
        entry.limits = [Limit("messages that are kept", MacLimits.keptMessages)]
    }

    private static let cookieEntry = Self.cookies.make("List the cookies of the page", [
        "cookie", "session", "login", "storage"
    ], engines: .init(
        "Names and values that the page itself can read. Cookies with HttpOnly are missing",
        both: "All cookies for the page, with domain, HttpOnly and Secure")).with { entry in
        entry.limits = [Limit("value with extension and devtools, … marks a cut", MacLimits.cookieText, "characters")]
        entry.effect = Effect(unproved: "the values are secrets of the person. Do not repeat them")
    }
}
