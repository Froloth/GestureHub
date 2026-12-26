import ABCore
import Testing

@testable import ABPortal

@Suite struct PortalOptionsTests {
    private func parse(_ words: [String], environment: [String: String] = [:]) throws -> PortalOptions {
        guard case .open(let options) = try PortalOptions.parse(words, environment: environment, pid: 4242) else {
            throw PortalUsageError(message: "expected options")
        }
        return options
    }

    @Test func defaultsComeFromTheEnvironmentAndTheProcess() throws {
        let plain = try parse([])
        #expect(plain.session == .default)
        #expect(plain.owner.ownerToken == "portal-4242")
        #expect(plain.isAutoGate)
        #expect(!plain.explicitFull && plain.explicitCrop == nil && !plain.withParent)

        let fromEnvironment = try parse([], environment: ["BROWSERHUB_SESSION": "work"])
        #expect(fromEnvironment.session.rawValue == "work")
    }

    @Test func theSpawnerSyntaxIsParsed() throws {
        let options = try parse(
            ["--session", "shop", "--owner", "tui-77", "--crop", "10,20.5,300,200", "--with-parent"],
            environment: ["BROWSERHUB_SESSION": "ignored"])
        #expect(options.session.rawValue == "shop")
        #expect(options.owner.ownerToken == "tui-77")
        #expect(options.explicitCrop == ViewportRect(x: 10, y: 20.5, width: 300, height: 200))
        #expect(options.withParent)
        #expect(!options.isAutoGate)

        let full = try parse(["--session", "shop", "--full"])
        #expect(full.explicitFull && full.explicitCrop == nil && !full.isAutoGate)
    }

    @Test(arguments: [["--help"], ["-h"], ["--session", "shop", "--help"]])
    func helpNeedsNothingElse(words: [String]) throws {
        #expect(try PortalOptions.parse(words, environment: [:], pid: 1) == .help)
    }

    @Test(arguments: [
        ["--full", "--crop", "0,0,10,10"], ["--crop", "0,0,10,10", "--full"], ["--session"], ["--crop"],
        ["--session", "bad name"], ["--session", ""], ["--owner", "no spaces"], ["--bogus"], ["extra"],
        ["--crop", "1,2,3"], ["--crop", "1,2,3,4,5"], ["--crop", "a,b,c,d"], ["--crop", "0,0,0,10"],
        ["--crop", "0,0,10,-1"], ["--crop", "0,0,inf,10"], ["--crop", "nan,0,10,10"]
    ])
    func badArgumentsAreUsageErrors(words: [String]) {
        #expect(throws: PortalUsageError.self) {
            try PortalOptions.parse(words, environment: [:], pid: 1)
        }
    }

    @Test func anInvalidSessionOfTheEnvironmentIsRefused() {
        #expect(throws: PortalUsageError.self) {
            try PortalOptions.parse([], environment: ["BROWSERHUB_SESSION": "../etc"], pid: 1)
        }
    }

    @Test(arguments: ["1", "true", "TRUE", "Yes", "yes"])
    func theGuardVariableDisablesThePortal(value: String) {
        #expect(PortalOptions.isDisabled(environment: ["BROWSERHUB_NO_PORTAL": value]))
    }

    @Test(arguments: ["", "0", "false", "no", "2", "on"])
    func otherValuesLeaveThePortalOn(value: String) {
        #expect(!PortalOptions.isDisabled(environment: ["BROWSERHUB_NO_PORTAL": value]))
        #expect(!PortalOptions.isDisabled(environment: [:]))
    }

    @Test func theUsageNamesEveryOption() {
        for word in ["--session", "--owner", "--full", "--crop", "--with-parent", "BROWSERHUB_NO_PORTAL"] {
            #expect(PortalOptions.usage.contains(word))
        }
    }

    /// The window of the app looks at the whole page. The end of a gate never closes it.
    @Test func aWindowOptionsShowTheWholePage() throws {
        for isWatching in [true, false] {
            let options = try PortalOptions(session: "shop", owner: "GestureHub", isWatching: isWatching)
            #expect(options.sessionName == "shop" && options.ownerName == "GestureHub")
            #expect(options.isWatching == isWatching && options.explicitFull && !options.isAutoGate)
        }
        var watching = try parse([])
        watching.isWatching = true
        #expect(!watching.isAutoGate)
        #expect(throws: PortalUsageError.self) {
            try PortalOptions(session: "no name", owner: "GestureHub", isWatching: true)
        }
    }
}
