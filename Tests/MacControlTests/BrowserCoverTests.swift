import Foundation
@testable import MacControl
import Synchronization
import Testing
import WebKit

/// What the page answered, as JSON.
private final class Reply: Sendable {
    let answer = Mutex<Result<Data, any Error>>(.success(Data("null".utf8)))
    let ready = DispatchSemaphore(value: 0)
}

/// A page in WebKit, which has a layout. It is in no window.
@MainActor private final class RealPage: NSObject, WKNavigationDelegate {
    private let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    private var loaded: CheckedContinuation<Void, Never>?

    func load(_ body: String) async {
        view.navigationDelegate = self
        await withCheckedContinuation { next in
            loaded = next
            view.loadHTMLString("<!doctype html><style>*{margin:0;box-sizing:border-box}</style>" + body, baseURL: nil)
        }
    }

    func webView(_: WKWebView, didFinish _: WKNavigation?) {
        loaded?.resume()
        loaded = nil
    }

    func run(_ script: String, _ reply: Reply) {
        view.evaluateJavaScript(script) { value, error in
            let answer = Result {
                if let error { throw error }
                return try JSONSerialization.data(withJSONObject: value ?? NSNull(), options: .fragmentsAllowed)
            }
            reply.answer.withLock { $0 = answer }
            reply.ready.signal()
        }
    }

    func text(_ script: String) async throws -> String {
        try await view.evaluateJavaScript(script) as? String ?? ""
    }
}

/// The scripts of an engine, run in the page from another thread, as a call does.
private func evaluate(_ page: RealPage, _ script: String) throws -> Any? {
    let reply = Reply()
    DispatchQueue.main.async { MainActor.assumeIsolated { page.run(script, reply) } }
    try #require(reply.ready.wait(timeout: .now() + 20) == .success)
    return try JSONSerialization.jsonObject(with: reply.answer.withLock { $0 }.get(), options: .fragmentsAllowed)
}

private final class ScriptEngine: BrowserEngine {
    var page: RealPage?
    override func evaluate(_ expression: String) throws -> Any? {
        try MacControlTests.evaluate(#require(page), expression)
    }
}

/// A place in the page over the field: x 0, 200 wide and 40 high.
private func over(_ inside: String) -> String {
    "<div style='position:relative;width:200px;height:40px'>\(inside)</div>"
}
private let box = "position:absolute;left:0;top:0;width:200px;height:40px"
private let cover = "<div id=cover style='\(box);z-index:2'>Cookies \(String(repeating: "x", count: 60))</div>"

struct BrowserCoverTests {
    enum Engine: CaseIterable, Sendable { case script, devtools }

    private static let kinds = [
        ("<input data-mcu=3 style='\(box)' value=old>", "new"), ("<input data-mcu=3 style='\(box)' value=old>", ""),
        ("<textarea data-mcu=3 style='\(box)'>old</textarea>", "new"),
        ("<input type=date data-mcu=3 style='\(box)' value=2026-01-01>", "2026-01-03"),
        ("<input type=password data-mcu=3 style='\(box)' value=old>", "new"),
        ("<select data-mcu=3 style='\(box)'><option value=old>Old<option value=new>New</select>", "new"),
        ("<div contenteditable data-mcu=3 style='\(box)'>old</div>", "new")
    ]
    private static let state = """
        (() => { const e = document.querySelector('[data-mcu]');
          return JSON.stringify([e.value ?? e.textContent, document.activeElement === e, window.events ?? 0]); })()
        """
    private static let counter = """
        <script>for (const name of ['focusin', 'input', 'change'])
          addEventListener(name, () => { window.events = (window.events ?? 0) + 1; }, true)</script>
        """

    /// Runs `fill` on element 3. Gives the refusal, or nil, and the number of texts that went out as input.
    private func fill(_ page: RealPage, _ engine: Engine, _ text: String) async throws -> (String?, Int) {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<(String?, Int), any Error>) in
            Thread.detachNewThread {
                let probe = ProbeBrowser(), script = ScriptEngine(appName: "test", call: MacCall(AgentSession()))
                probe.probe = { try evaluate(page, $0) }
                script.page = page
                do {
                    _ = try (engine == .script ? script : probe).fill(3, text)
                    done.resume(returning: (nil, probe.events.count))
                } catch let error as ToolError {
                    done.resume(returning: (error.message, probe.events.count))
                } catch { done.resume(throwing: error) }
            }
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: Engine.allCases) @MainActor
    func aCoveredFieldKeepsItsValue(_ engine: Engine) async throws {
        let page = RealPage()
        for (field, text) in Self.kinds {
            await page.load(over(field + cover) + Self.counter)
            let before = try await page.text(Self.state)
            let (refusal, sent) = try await fill(page, engine, text)
            #expect(refusal == "Element 3 is covered by div#cover \"Cookies " + String(repeating: "x", count: 32)
                + "\". Nothing was changed.", "\(field)")
            #expect(try await page.text(Self.state) == before && sent == 0, "\(field)")
        }
    }

    /// The hit is the field, a part of it, or its label.
    @Test(.timeLimit(.minutes(1)), arguments: Engine.allCases) @MainActor
    func aFieldThatAHandReachesIsFilled(_ engine: Engine) async throws {
        let label = "<label for=f style='\(box);z-index:2'><b>Name</b></label>"
        let host = "<my-field data-mcu=3 contenteditable style='\(box)'></my-field>"
            + "<script>document.querySelector('my-field').attachShadow({mode:'open'})"
            + ".innerHTML = '<p style=\"height:40px\">x</p><slot></slot>'</script>"
        let pages = Self.kinds.map { (over($0.0), $0.1) } + [
            (over("<input id=f data-mcu=3 style='\(box)'>" + label), "new"),
            (over("<label><i style='\(box);z-index:2'>Name</i><input data-mcu=3 style='\(box)'></label>"), "new"),
            (over("<div contenteditable data-mcu=3 style='\(box)'><p style='height:40px'>old</p></div>"), "new"),
            (over("<input data-mcu=3 style='\(box)'><i style='\(box);pointer-events:none'>Name</i>"), "new"),
            (over(host), "new"),
            ("<div style='height:3000px'></div>" + over("<input data-mcu=3 style='\(box)'>"), "new")
        ]
        let page = RealPage()
        for (body, text) in pages {
            await page.load(body)
            let (refusal, _) = try await fill(page, engine, text)
            #expect(refusal == nil, "\(body)")
        }
    }

    /// The label of another field covers like anything else, and so does a layer in a shadow root.
    @Test(.timeLimit(.minutes(1)), arguments: Engine.allCases) @MainActor
    func othersOverTheField(_ engine: Engine) async throws {
        let field = "<input data-mcu=3 style='\(box)'>", page = RealPage()
        let layer = "<my-layer></my-layer><script>document.querySelector('my-layer').attachShadow({mode:'open'})"
            + ".innerHTML = '<div style=\"\(box);z-index:2\">x</div>'</script>"
        let cases = [
            (field + "<input id=g><label for=g style='\(box);z-index:2'>B</label>", "is covered by label \"B\"."),
            (field + layer, "is covered by my-layer \"\"."),
            ("<input data-mcu=3 style='\(box);opacity:0'>", "is hidden or has no size.")
        ]
        for (body, words) in cases {
            await page.load(over(body))
            #expect(try await fill(page, engine, "new").0 == "Element 3 \(words) Nothing was changed.")
        }
    }
}
