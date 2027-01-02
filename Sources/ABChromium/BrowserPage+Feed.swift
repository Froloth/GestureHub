internal import ABCDP
public import ABCore
internal import Foundation

public struct FeedRequest: Sendable, Equatable {
    public var op: String
    public var target: ActionTarget?
    public var sortBy: String?
    public var expand: Bool
    public var maxItems: Int
    public var maxScrolls: Int

    public init(
        op: String = "load_more",
        target: ActionTarget? = nil,
        sortBy: String? = nil,
        expand: Bool = false,
        maxItems: Int = 20,
        maxScrolls: Int = 5
    ) {
        self.op = op
        self.target = target
        self.sortBy = sortBy
        self.expand = expand
        self.maxItems = min(max(1, maxItems), 100)
        self.maxScrolls = min(max(1, maxScrolls), 20)
    }
}

public struct FeedStepOutcome: Sendable, Equatable {
    public var snapshot: Snapshot
    public var scrollsPerformed: Int
    public var expandedCount: Int
    public var hasMore: Bool
    public var cursor: String
}

/// Bounded infinite-scroll, comment-expansion, and feed-sorting driver on `BrowserPage`.
extension BrowserPage {
    public func runFeed(
        _ request: FeedRequest,
        timeout: Duration = .seconds(30)
    ) async throws(ABError) -> FeedStepOutcome {
        try await ensureAttached()
        let deadline = clock.now + timeout
        if request.op == "comments" {
            await scrollCommentsIntoView()
        }
        if request.op == "sort", let sortBy = request.sortBy, !sortBy.isEmpty {
            await trySort(label: sortBy)
        }
        var scrollsPerformed = 0
        var expandedCount = 0
        var lastHeight = await readDocumentHeight()
        var lastDOMSeq = await PageInspector.readDOMSequence(
            frameID: mainFrameID, sessionID: mainSessionID, on: self) ?? 0
        var hasMore = false
        for step in 0..<request.maxScrolls {
            if clock.now >= deadline { break }
            if request.expand || request.op == "expand" {
                expandedCount += await clickSafeExpanders()
            }
            if step > 0 || request.op == "load_more" || request.op == "comments" {
                await scrollFeedStep(target: request.target)
                scrollsPerformed += 1
            }
            try? await clock.sleep(for: .milliseconds(350))
            if await probeGate(timeout: .milliseconds(600)) != .clear {
                // Stop early on any gate so the router can pause cleanly with human_required.
                break
            }
            let newHeight = await readDocumentHeight()
            let newDOMSeq = await PageInspector.readDOMSequence(
                frameID: mainFrameID, sessionID: mainSessionID, on: self) ?? lastDOMSeq
            hasMore = newHeight > lastHeight + 4 || newDOMSeq > lastDOMSeq
            if !hasMore, step > 0 { break }
            lastHeight = newHeight
            lastDOMSeq = newDOMSeq
        }
        let snap = try await snapshot(request: SnapshotRequest(mode: .full))
        let cursor = "gen=\(snap.generation):scroll=\(scrollsPerformed):h=\(Int(lastHeight))"
        return FeedStepOutcome(
            snapshot: snap, scrollsPerformed: scrollsPerformed,
            expandedCount: expandedCount, hasMore: hasMore, cursor: cursor)
    }

    private func scrollCommentsIntoView() async {
        let script = """
            (() => {
              const target = document.querySelector('#comments, ytd-comments, [data-testid*="comment"]');
              if (target) { target.scrollIntoView({ block: 'start' }); return true; }
              return false;
            })()
            """
        _ = try? await evaluateInMainFrame(script, deadline: clock.now + .seconds(2), what: "comments anchor")
    }

    private func trySort(label: String) async {
        let encoded = PageInspector.jsString(label.lowercased())
        let script = """
            (() => {
              const wanted = \(encoded);
              const banned = ['cart', 'buy', 'checkout', 'pay', 'order', 'sign in', 'login', '결제', '장바구니', '주문'];
              const items = Array.from(document.querySelectorAll('button, [role=menuitem], [role=option], a'));
              const match = items.find((el) => {
                const explicitType = (el.getAttribute('type') || '').toLowerCase();
                if (el.disabled || explicitType === 'submit' || (el.tagName === 'BUTTON' && !explicitType && el.form)) {
                  return false;
                }
                const text = (el.innerText || '').trim().toLowerCase();
                return text.includes(wanted) && !banned.some((b) => text.includes(b));
              });
              if (match) { match.click(); return true; }
              return false;
            })()
            """
        let response = try? await evaluateInMainFrame(script, deadline: clock.now + .seconds(2), what: "feed sort")
        if response?["result"]?["value"] == .bool(true) { CommandDispatch.current?.record() }
    }

    private func clickSafeExpanders() async -> Int {
        // Strictly match expansion buttons and exclude cart, checkout, payment, or link navigation.
        let script = """
            (() => {
              const expandPhrases = ['show more', 'read more', 'more replies', 'load more', '더보기', '댓글 더보기'];
              const banned = ['cart', 'buy', 'checkout', 'pay', 'order', 'sign in', 'login', '결제', '장바구니', '주문'];
              const buttons = Array.from(document.querySelectorAll('button, [role=button]'));
              let clicked = 0;
              for (const el of buttons) {
                if (clicked >= 5) break;
                const explicitType = (el.getAttribute('type') || '').toLowerCase();
                if (el.disabled || explicitType === 'submit' || (el.tagName === 'BUTTON' && !explicitType && el.form)) {
                  continue;
                }
                const r = el.getBoundingClientRect();
                if (r.width <= 0 || r.height <= 0) continue;
                const text = (el.innerText || el.getAttribute('aria-label') || '').trim().toLowerCase();
                if (!text || banned.some((b) => text.includes(b))) continue;
                const isExpandable = el.getAttribute('aria-expanded') === 'false'
                  || expandPhrases.some((p) => text.includes(p));
                if (!isExpandable) continue;
                el.click();
                clicked += 1;
              }
              return clicked;
            })()
            """
        let response = try? await evaluateInMainFrame(script, deadline: clock.now + .seconds(3), what: "feed expand")
        let clicked = response?["result"]?["value"]?.intValue ?? 0
        if clicked > 0 { CommandDispatch.current?.record() }
        return clicked
    }

    private func scrollFeedStep(target: ActionTarget?) async {
        CommandDispatch.current?.record()
        if let target,
           let resolved = try? await TargetResolver.resolveOnce(target, expectedGeneration: nil, on: self) {
            _ = try? await PageInspector.callElementFunction(
                resolved.objectID,
                "function() { this.scrollBy(0, Math.max(400, this.clientHeight * 0.85)); }",
                sessionID: mainSessionID, on: self)
            return
        }
        let script = "window.scrollBy(0, Math.max(400, window.innerHeight * 0.85))"
        _ = try? await evaluateInMainFrame(script, deadline: clock.now + .seconds(2), what: "feed scroll")
    }

    private func readDocumentHeight() async -> Double {
        let script = "Math.max(document.documentElement?.scrollHeight || 0, document.body?.scrollHeight || 0)"
        let response = try? await evaluateInMainFrame(script, deadline: clock.now + .seconds(2), what: "doc height")
        if case .number(let height) = response?["result"]?["value"], height.isFinite {
            return height
        }
        return 0
    }
}
