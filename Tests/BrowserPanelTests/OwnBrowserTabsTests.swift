import BrowserKit
@testable import BrowserPanel
import Foundation
import Testing

@MainActor
@Suite struct OwnBrowserTabsTests {
    private let chrome = OwnBrowser(id: "com.google.Chrome", name: "Google Chrome")
    private let safari = OwnBrowser(id: "com.apple.Safari", name: "Safari")
    private let news = BrowserTab.list("""
        Tabs (window.tab, * = shown in its window; window 1 is the front window):
        1.1 * News — https://news.example.com/
        """)

    /// Answers only when the test says so.
    @MainActor
    private final class Browsers {
        var asked: [String] = []
        var selected: [String] = []
        var shown: [String] = []
        /// What the person does while the browser goes to the tab.
        var meanwhile: () -> Void = {}
        private var waiting: [CheckedContinuation<[BrowserTab], any Error>] = []

        var list: OwnBrowserTabs {
            OwnBrowserTabs { [self] browser in
                asked.append(browser.name)
                return try await withCheckedThrowingContinuation { waiting.append($0) }
            } select: { [self] browser, _ in
                selected.append(browser.name)
                meanwhile()
            } activate: { [self] in shown.append($0.name) }
        }

        func answer(_ result: Result<[BrowserTab], any Error>) async {
            while waiting.isEmpty { await Task.yield() }
            waiting.removeFirst().resume(with: result)
        }
    }

    @Test func oneReadAtATime() async throws {
        let browsers = Browsers(), list = browsers.list
        list.chosen = chrome
        list.load()
        let first = try #require(list.task)
        list.load()
        #expect(list.isLoading)
        await browsers.answer(.success(news))
        await first.value
        #expect(browsers.asked == ["Google Chrome"])
        #expect(list.tabs == news && !list.isLoading)
    }

    /// The slow answer of the browser that the person left says nothing about the next one.
    @Test func aLateAnswerOfAnotherBrowserIsDropped() async throws {
        let late: [Result<[BrowserTab], any Error>] = [.success(news), .failure(OwnBrowserProblem(text: "late"))]
        for answer in late {
            let browsers = Browsers(), list = browsers.list
            list.chosen = chrome
            list.load()
            let slow = try #require(list.task)
            while browsers.asked.isEmpty { await Task.yield() }
            list.chosen = safari
            #expect(!list.isLoading)
            list.load()
            await browsers.answer(answer)
            await slow.value
            #expect(list.tabs == nil && list.problem == nil && list.isLoading)
            await browsers.answer(.success([]))
            await list.task?.value
            #expect(list.tabs?.isEmpty == true && !list.isLoading)
        }
    }

    /// A browser that the person left does not come to the front.
    @Test func aTabOfAnotherBrowserIsNotShown() async throws {
        let browsers = Browsers(), list = browsers.list
        let tab = try #require(news.first)
        list.chosen = chrome
        list.show(tab)
        let slow = try #require(list.task)
        while browsers.asked.isEmpty { await Task.yield() }
        list.chosen = safari
        await browsers.answer(.success(news))
        await slow.value
        #expect(browsers.shown.isEmpty)
        list.show(tab)
        await browsers.answer(.success(news))
        await browsers.answer(.success(news))
        await list.task?.value
        #expect(browsers.shown == ["Safari"] && list.tabs == news)
    }

    /// The same when the person leaves while the browser goes to the tab, and that browser is not asked again.
    @Test(arguments: [false, true]) func aBrowserLeftMeanwhileStaysBehind(_ isClosed: Bool) async throws {
        let browsers = Browsers(), list = browsers.list
        let tab = try #require(news.first)
        list.chosen = chrome
        browsers.meanwhile = { [safari] in
            if isClosed { list.stop() } else { list.chosen = safari }
        }
        list.show(tab)
        let slow = try #require(list.task)
        await browsers.answer(.success(news))
        for _ in 0..<1000 where browsers.asked.count == 1 { await Task.yield() }
        // Without its answer a second read would keep the test waiting.
        if browsers.asked.count > 1 { await browsers.answer(.success(news)) }
        await slow.value
        #expect(browsers.selected == ["Google Chrome"])
        #expect(browsers.shown.isEmpty && browsers.asked == ["Google Chrome"] && !list.isLoading)
        // The page can come back, and then it works again.
        list.load()
        #expect(list.isLoading)
        await browsers.answer(.success(news))
        await list.task?.value
        #expect(list.tabs == news)
    }
}
