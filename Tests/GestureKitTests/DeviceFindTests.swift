import Testing
import Foundation
@testable import GestureAutomationServer
@testable import HubCatalog

struct DeviceFindTests {
    private static let catalog = GestureMCPServer.catalog

    /// device-Q1 through device-Q8, in audit order.
    private static let auditQuestions: [(String, String)] = [
        ("I have a watchOS simulator with UDID W and an iPhone simulator with UDID P. Link them so the watch is paired to that phone.",
         "library pair"),
        ("Which simulators are on this Mac, and which ones is somebody else already using?",
         "device list"),
        ("On my iPad connected by USB, scroll the list by dragging a finger from point (400, 900) up to (400, 300).",
         "physical ipad_touch"),
        ("Keep a copy of the current state of the simulator I am holding under the name logged-in, but do not touch an older copy if one with that name already exists.",
         "device saved"),
        ("Last month I added a simulator called QA iPhone through your simulator library. I no longer need it, so remove it from this Mac.",
         "device delete"),
        ("On my unlocked iPhone on the cable, keep a finger down for one and a half seconds at 100 points from the left and 400 points from the top.",
         "physical tap"),
        ("Take one picture of the whole web page inside my simulator app, including the part below the visible area.",
         "webinspector full_page"),
        ("Get me the simulator with UDID U. If someone is on it, stay in line for up to three minutes, and let the others see that I use it for checkout tests.",
         "device acquire"),
    ]

    static let questions: [(String, String)] = [
        ("Which simulators are free and which ones are protected?", "device list"),
        ("Reserve an iPhone simulator for my tests and give me the lease token", "device acquire"),
        ("Who else is using the simulators and what are they doing?", "device sessions"),
        ("Ask the holder to hand over their busy simulator", "device handoff_request"),
        ("Can this Mac boot any more simulators including previews?", "device budget"),
        ("Pause the running processes to save CPU", "device freeze"),
        ("Restart my leased simulator", "device restart"),
        ("Save a snapshot of the simulator before testing", "device saved"),
        ("Prewarm a pool of three iPhones", "device pool"),
        ("Pair a simulated watch with a phone", "library pair"),
        ("Which iOS beta runtimes can Xcode download?", "library runtimes"),
        ("Create a simulator of a particular model", "library create_device"),
        ("Check the progress of a runtime installation", "library job_status"),
        ("Which WKWebView pages can I inspect?", "webinspector list"),
        ("Run JavaScript in the web view and await a promise", "webinspector eval"),
        ("Show requests and response bodies in a webview", "webinspector network"),
        ("Can I capture a full page screenshot of a WKWebView including content below the fold?", "webinspector full_page"),
        ("Control my real Apple TV box", "physical apple_tv"),
        ("Can I automate a physical Vision Pro headset?", "physical vision_pro"),
        ("Tap raw pixel coordinates on a real iPad", "physical ipad_touch"),
        ("Can I swipe an element with the physical XCTest runner?", "physical xctest_swipe"),
        ("Long press the home button on a real iPhone", "physical button"),
        ("How long can the physical XCTest session stay idle?", "physical xctest_start"),
        ("Can I take a screenshot of a locked iPhone?", "physical screenshot"),
        ("Wait for an element with a label in my app on a physical iPad", "physical xctest_wait")
    ]

    private static let commandQuestions: [(String, String)] = [
        ("List all lease holders", "gesturectl lease list"),
        ("My lease expires, how do I extend it?", "gesturectl lease renew"),
        ("Which agents are waiting in line?", "gesturectl queue"),
        ("Block agents from my private simulator", "gesturectl protect"),
        ("Remove protection from my simulator", "gesturectl unprotect"),
        ("Who created the registered pool members?", "gesturectl pool list"),
        ("Borrow a warm simulator", "gesturectl pool take"),
        ("Return my warm simulator", "gesturectl pool release"),
        ("Delete the unused pool simulators", "gesturectl pool prune"),
        ("Show incoming handoff requests", "gesturectl handoff list"),
        ("Install a runtime from a dmg without the network", "gesturectl runtime add"),
        ("Reset the device catalog cache", "gesturectl catalog clear"),
        ("Check my catalog JSON file", "gesturectl catalog validate"),
        ("Start a web server on the LAN", "gesturectl serve start"),
        ("Is the web hub running?", "gesturectl serve status"),
        ("Share my simulator screen with a colleague for one hour", "gesturectl serve link"),
        ("Run the MCP server over stdio", "gesturectl mcp")
    ]

    private static let reviewQuestions: [(String, String)] = [
        ("Stop other agents from using my simulator", "device acquire"),
        ("delete the simulator I created", "device delete"),
        ("delete a simulator", "device delete"),
        ("erase simulator", "device delete"),
        ("rename a simulator", "device delete"),
        ("create a simulator", "library create_device"),
        ("delete a simulator runtime to free disk space", "library delete_runtime"),
        ("uninstall runtime", "library delete_runtime"),
        ("create an iPhone 16 Pro simulator", "library create_device"),
        ("which iPhone models can I create", "library device_types"),
        ("new iPad simulator", "library create_device"),
        ("Lease an iPhone 16 Pro", "device acquire"),
        ("pair apple watch with iphone simulator", "library pair"),
        ("connect a watch simulator to an iPhone", "library pair"),
        ("Which iOS versions are installed?", "library runtimes"),
        ("stop the runtime install", "library cancel_job"),
        ("install a runtime from a dmg file", "gesturectl runtime add"),
        ("get the page title", "webinspector eval"),
        ("get the HTML of the page", "webinspector eval"),
        ("read local storage of the page", "webinspector eval"),
        ("set a cookie", "webinspector change_cookies"),
        ("delete cookies", "webinspector change_cookies"),
        ("cookie", "webinspector cookies"),
        ("get a cookie", "webinspector cookies"),
        ("read the session cookie", "webinspector cookies"),
        ("console.log output of the web view", "webinspector console"),
        ("click an element", "gesture tap"),
        ("Press the volume up button on a real iPhone", "physical button"),
        ("Change the volume on my real iPhone", "physical button"),
        ("Type text on a real iPhone", "physical type"),
        ("Tap a button on a real iPhone", "physical tap"),
        ("Switch to another physical device", "physical allow"),
        ("Set up UI testing on a real iPad", "physical xctest_start"),
        ("which real devices are connected", "physical list"),
        ("Pinch to zoom on a real iPhone", "physical multi_touch"),
        ("Uninstall an app on a real iPad", "physical app_control"),
        ("Unlock my real iPhone", "physical unlock"),
        ("Feed heart rate to an app on a real Apple Watch", "physical sensor_replay"),
        ("Fake GPS location on a real iPhone", "physical sensor_replay"),
        ("Take a screenshot of my iPhone simulator", "inspect screenshot"),
        ("Type text on the iPhone simulator", "input type"),
        ("Press the home button on an iPhone simulator", "input button"),
        ("Swipe on an Apple Watch", "gesture swipe"),
        ("Tap on an iPad", "gesture tap"),
        ("Reboot a physical iPhone", "physical app_control"),
        ("Open a URL on a real iPhone", "physical app_control"),
        ("Quit an app on a real iPhone", "physical app_control"),
        ("Rotate a real iPhone to landscape", "physical multi_touch"),
        ("quit an app", "app terminate"),
        ("Scroll on an iPad", "gesture swipe"),
        ("Type text on an iPad", "input type"),
        ("Press the home button on an iPad", "input button"),
        ("Press the side button on an Apple Watch", "input control"),
        ("Launch an app on a real iPad", "physical xctest_activate"),
        ("Tap an element on a real Apple Watch", "physical xctest_tap")
    ]

    // "Which iOS versions are installed?" has the same stems. Both actions must be hits.
    @Test func installOrList() {
        let answer = Self.catalog.help(query: "install an iOS version")
        #expect(!answer.contains("Closest entries:"))
        #expect(answer.contains("library runtimes:"))
        #expect(answer.contains("library install_runtime:"))
    }

    @Test func everyPublicCommand() {
        let names = DeviceCommand.allCases.filter { $0 != .helper }.map { $0.entry.name }
        #expect(Set(names) == Set(Self.commandQuestions.map(\.1)))
    }

    private static let allQuestions: [(String, String)] = [
        auditQuestions, questions, AuditFindTests.questions, AuditFindTests.plainQuestions, commandQuestions, reviewQuestions
    ].flatMap { $0 }

    @Test(arguments: allQuestions)
    func find(_ query: String, _ expected: String) throws {
        let answer = try Self.catalog.help(["query": query], on: .new)
        let first = try #require(answer.components(separatedBy: "Closest entries:\n").last)
        #expect([":", " "].contains { first.hasPrefix(expected + $0) }, "\(query) -> \(first.prefix(120))")
        let missing = Self.catalog.entries.contains { $0.name == expected && $0.kind == .unsupported }
        #expect(first.prefix { $0 != "\n" }.contains("(does not exist)") == missing)
    }
}
