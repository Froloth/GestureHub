@testable import MacControl
import Testing

/// With apple_events a call works on the tab that the person sees. The person can show another one after the question
/// for it. The call then stays in the tab that its answer names.
@Suite(.serialized) @MainActor
struct TabTests {
    private typealias Windows = [(id: String, tab: Int)]

    /// The answer of a call, and the tab of each of its scripts. `then`: the windows after the first question.
    private static func run(_ arguments: String, _ first: Windows = [("77", 1)],
                            then windows: Windows) throws -> (answer: String, pages: Set<String>) {
        let call = MacAnswer(id: "tab", tool: "browser", arguments: arguments)
        var browser: FakeBrowser?
        let run = try MacRun(call) { _, fake, _ in
            fake.windows = first
            fake.afterQuestion = { [weak fake] in fake?.windows = windows }
            browser = fake
        }
        let answer = try #require(run.recorded().answer)
        return try (answer, Set(#require(browser).pages))
    }

    private static let calls = [
        #"{"action":"js","code":"document.title"}"#, #"{"action":"js","code":"1","browser":"Safari"}"#,
        #"{"action":"page"}"#, #"{"action":"click","element":1}"#, #"{"action":"click","element":1,"read":true}"#,
        #"{"action":"navigate","url":"https://example.com/"}"#, #"{"action":"reload"}"#, #"{"action":"wait"}"#
    ]

    @Test(arguments: calls) func anotherTab(_ call: String) throws {
        let (answer, pages) = try Self.run(call, then: [("77", 2)])
        #expect(pages == ["77.1"] && answer.contains("Tab: 1.1"), "\(answer)")
    }

    /// The two tabs have the same number, so the number alone would not show it.
    @Test(arguments: calls) func anotherWindow(_ call: String) throws {
        let (answer, pages) = try Self.run(call, then: [("78", 1), ("77", 1)])
        #expect(pages == ["77.1"] && answer.contains("Tab: 1.1"), "\(answer)")
        let isRead = call.contains(#""page""#) || call.contains(#""wait""#)
        #expect(answer.contains("The current tab is 1.1, in another window.") == !isRead, "\(answer)")
    }

    /// Nothing was sent to the page, and a wait does not go on until its end.
    @Test(arguments: [calls[0], calls[3], calls[5], calls[7]]) func theWindowIsClosed(_ call: String) throws {
        let (answer, pages) = try Self.run(call, then: [("78", 1)])
        #expect(pages.isEmpty && answer.contains("The window of the tab was closed during the call."), "\(answer)")
        #expect(answer.contains(#""effect":"refused""#), "\(answer)")
    }

    /// The page that is read is the one that was selected. Tab 2 of the other window has the same number.
    @Test(arguments: ["Google Chrome", "Safari"]) func theSelectedTabIsRead(_ browser: String) throws {
        let call = #"{"action":"select_tab","tab":"1.2","read":true,"browser":"\#(browser)"}"#
        let (answer, pages) = try Self.run(call, then: [("78", 2), ("77", 1)])
        #expect(pages == ["77.2"] && answer.contains("Tab: 1.2"), "\(answer)")
        #expect(answer.contains("The current tab is 1.2, in another window."), "\(answer)")
    }

    /// The wait for the page stays in the tab that `open` made, and the answer names it.
    @Test(arguments: ["Google Chrome", "Safari"]) func theOpenedTab(_ browser: String) throws {
        let call = #"{"action":"open","url":"https://example.com/","browser":"\#(browser)"}"#
        let shown: [(Windows, String)] = [
            ([("77", 1)], "1.1."), ([("78", 3), ("77", 3)], "1.3, in another window.")
        ]
        for (windows, says) in shown {
            let (answer, pages) = try Self.run(call, [("77", 3)], then: windows)
            #expect(pages == ["77.3"] && answer.contains("Tab: 1.3"), "\(answer)")
            #expect(answer.contains("The current tab is " + says), "\(answer)")
        }
        #expect(try !Self.run(call, then: [("77", 1)]).answer.contains("The current tab is"))
    }

    /// The dictionary of Chrome says that the ID of a window is a text.
    @Test(arguments: ["B7E1-4C", #"a "b" \ c"#]) func anIDIsAText(_ id: String) throws {
        let call = #"{"action":"js","code":"document.title"}"#
        let (answer, pages) = try Self.run(call, [(id, 1)], then: [("78", 1), (id, 2)])
        #expect(pages == [id + ".1"] && answer.contains("Tab: 1.1"), "\(answer)")
        #expect(answer.contains("The current tab is 1.1, in another window."), "\(answer)")
    }
}
