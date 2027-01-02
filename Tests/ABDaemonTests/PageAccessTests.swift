import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Foundation
import Synchronization
import Testing

@Suite struct PageAccessTests {
    private typealias Call = (RPCMethod, [String: JSONValue])
    private static let reads: [Call] = [
        (.pageSnapshot, [:]), (.pageScreenshot, [:]), (.pageGet, ["property": "title"]), (.pagePDF, [:]),
        (.cookieList, [:]), (.storageList, [:]), (.storageClear, [:]), (.storageGet, ["key": "a"]),
        (.storageSet, ["key": "a", "value": "b"]), (.storageDelete, ["key": "a"]), (.consoleList, [:]),
        (.networkList, [:]), (.networkHar, [:]), (.dialogStatus, [:]),
        (.pageScreencast, ["action": "start"]), (.pageScreencast, ["action": "frame"]),
        (.pageRead, [:]), (.pageTranscript, [:]), (.clipboardRead, [:]), (.historyList, [:])
    ]
    private static let inputs: [Call] = [
        (.pageClick, ["target": "@e1"]), (.pageType, ["target": "@e1", "text": "a"]),
        (.pageFill, ["target": "@e1", "value": "a"]), (.pagePress, ["key": "Enter"]),
        (.pageHover, ["target": "@e1"]), (.pageSelect, ["target": "@e1", "values": ["a"]]),
        (.pageDrag, ["source": "@e1", "destination": "@e2"]), (.pageScroll, [:]),
        (.pageUpload, ["target": "css=#file", "files": ["/bin/sh"]]), (.pageWait, ["text": "hello"]),
        (.pageEval, ["expression": "1"]), (.dialogAccept, [:]), (.cookieDelete, ["name": "test"]),
        (.cookieSet, ["name": "test", "value": "a"]),
        (.pageMedia, [:]), (.pageFrames, [:]), (.pageFeed, [:]), (.downloadStart, [:]),
        (.clipboardWrite, ["text": "a"])
    ]
    private static let setup: [Call] = [
        (.pageScreencast, ["action": "stop"]), (.consoleCapture, ["enabled": true]),
        (.consoleCapture, ["enabled": false]), (.networkClear, [:]), (.consoleClear, [:]),
        (.emulateViewport, ["width": 800, "height": 600]), (.emulateUserAgent, ["userAgent": "test"]),
        (.emulateReset, [:]), (.routeAdd, ["pattern": "*", "action": "block"]), (.routeList, [:]),
        (.routeRemove, ["id": "r1"]), (.routeClear, [:]), (.cookieClear, [:]),
        (.cookieSet, ["name": "test", "value": "a", "domain": "allowed.test"]),
        (.cookieDelete, ["name": "test", "url": "https://allowed.test/"]),
        (.permissionsGrant, ["permissions": ["geolocation"]]), (.permissionsReset, [:]),
        (.permissionsGeolocation, ["clear": true])
    ]

    @Test func everyMethodHasAnAccessClass() {
        let navigation: [RPCMethod] = [
            .pageOpen, .pageBack, .pageForward, .pageReload, .tabList, .tabNew, .tabSwitch, .tabClose
        ]
        let session: Set<RPCMethod> = [
            .hello, .daemonStatus, .daemonStop, .sessionOpen, .sessionList, .sessionClose, .sessionResume,
            .sessionRelaunch, .sessionConnect, .downloadList, .downloadWait, .eventsList, .eventsSubscribe,
            .controlStatus, .controlRequestHuman, .controlTakeover, .controlHandback, .controlWaitHumanDone,
            .traceStart, .traceStop, .recordStart, .recordStop, .recordStatus,
            .bookmarksList, .bookmarksAdd, .bookmarksRemove
        ]
        let special: [RPCMethod] = [.controlHumanInput, .dialogDismiss]
        let calls = Self.inputs + Self.reads + Self.setup
        let covered = Set(calls.map(\.0) + navigation + special)
        #expect(Set(RPCMethod.allCases) == covered.union(session))
        #expect(Set(RPCMethod.allCases.filter { Router.access($0) != .session }) == covered)
        for method in navigation { #expect(Router.access(method) == .leavesOrLists) }
        #expect(Router.access(.dialogDismiss) == .noContent)
        #expect(Router.access(.controlHumanInput) == .input)
    }

    @Test func deniedConnectedDocument() async throws {
        try await NavigationPolicyTests.withBrowser { fixture, daemon, browser, transport in
            _ = try await browser.activePage().startScreencast()
            fixture.destination.withLock { $0 = .denied }
            await Self.run(Self.reads, as: .content, daemon: daemon)
            await Self.run(Self.inputs, as: .input, daemon: daemon)
            await Self.run(Self.setup, as: .noContent, daemon: daemon)
            _ = try await daemon.command(.tabList, ["session": "default"])
            _ = try await daemon.command(.tabNew, ["session": "default"])
            _ = try await daemon.command(.tabSwitch, ["session": "default", "tab": "t2"])
            _ = try await daemon.command(.tabClose, ["session": "default", "tab": "t2"])
            let methods = transport.sentCommands.map(\.method)
            #expect(methods.contains("Page.stopScreencast"))
            #expect(!methods.contains("Page.navigate"))
            #expect(!methods.contains("Page.reload"))
            #expect(!methods.contains { $0.hasPrefix("Input.") })
            #expect(!methods.contains("Page.captureScreenshot"))
            #expect(!methods.contains("Page.printToPDF"))
        }
    }

    private static func run(_ calls: [Call], as access: Router.PageAccess, daemon: HostedDaemon) async {
        for (method, args) in calls {
            var params = args
            params["session"] = "default"
            #expect(Router.access(method, params: .object(params)) == access, "\(method)")
            do {
                _ = try await daemon.command(method, params)
                #expect(access == .noContent, "\(method) should refuse")
            } catch {
                #expect(access != .noContent && error.code == .policyBlocked, "\(method) gave \(error)")
            }
        }
    }
}
