import ABCore
import Testing

@testable import ABPortal

@Suite struct PortalInputQueueTests {
    private let tabA = TabID.first
    private var tabB: TabID { get throws { try TabID(number: 2) } }

    /// A queue with one input in flight, so everything enqueued after it waits.
    private func busyQueue() -> PortalInputQueue {
        var queue = PortalInputQueue()
        queue.enqueue(.key("a"))
        #expect(queue.next() == .key("a"))
        return queue
    }

    @Test func oneInputIsInFlightAtATime() {
        var queue = PortalInputQueue()
        #expect(queue.isIdle)
        #expect(queue.next() == nil)
        queue.enqueue(.key("a"))
        queue.enqueue(.key("b"))
        #expect(queue.next() == .key("a"))
        #expect(queue.inFlight == .key("a"))
        #expect(queue.next() == nil)
        #expect(!queue.isIdle)
        queue.finish(succeeded: true)
        #expect(queue.next() == .key("b"))
        queue.finish(succeeded: true)
        #expect(queue.isIdle)
    }

    @Test func aNewerHoverReplacesTheWaitingOne() {
        var queue = busyQueue()
        queue.enqueue(.hover(x: 1, y: 1))
        queue.enqueue(.hover(x: 2, y: 2))
        queue.enqueue(.hover(x: 3, y: 3))
        #expect(queue.waiting == [.hover(x: 3, y: 3)])
    }

    @Test func aHoverMovesBehindWhatWasQueuedSince() {
        var queue = busyQueue()
        queue.enqueue(.hover(x: 1, y: 1))
        queue.enqueue(.key("x"))
        queue.enqueue(.hover(x: 2, y: 2))
        #expect(queue.waiting == [.key("x"), .hover(x: 2, y: 2)])
    }

    @Test func aNewerDragMoveReplacesTheWaitingOneOfItsTab() throws {
        var queue = busyQueue()
        queue.enqueue(.dragMove(x: 1, y: 1, tab: tabA))
        queue.enqueue(.dragMove(x: 2, y: 2, tab: tabA))
        queue.enqueue(.dragMove(x: 3, y: 3, tab: tabA))
        #expect(queue.waiting == [.dragMove(x: 3, y: 3, tab: tabA)])
        // Another tab is another gesture: both moves stay.
        queue.enqueue(.dragMove(x: 4, y: 4, tab: try tabB))
        #expect(queue.waiting == [.dragMove(x: 3, y: 3, tab: tabA), .dragMove(x: 4, y: 4, tab: try tabB)])
    }

    @Test func aDragMoveNeverCrossesAPressOrARelease() {
        var queue = busyQueue()
        queue.enqueue(.dragMove(x: 1, y: 1, tab: tabA))
        queue.enqueue(.mouseUp(x: 1, y: 1, tab: tabA))
        queue.enqueue(.mouseDown(x: 5, y: 5, tab: tabA))
        queue.enqueue(.dragMove(x: 6, y: 6, tab: tabA))
        queue.enqueue(.dragMove(x: 7, y: 7, tab: tabA))
        #expect(
            queue.waiting == [
                .dragMove(x: 1, y: 1, tab: tabA), .mouseUp(x: 1, y: 1, tab: tabA), .mouseDown(x: 5, y: 5, tab: tabA),
                .dragMove(x: 7, y: 7, tab: tabA)
            ])
    }

    @Test func wheelTurnsAddUpAtTheLatestPoint() {
        var queue = busyQueue()
        queue.enqueue(.scroll(x: 1, y: 1, deltaY: 10))
        queue.enqueue(.scroll(x: 2, y: 2, deltaY: 15))
        queue.enqueue(.scroll(x: 3, y: 3, deltaY: -5))
        #expect(queue.waiting == [.scroll(x: 3, y: 3, deltaY: 20)])
        // A hover in between holds nothing back: the turns still add up.
        queue.enqueue(.hover(x: 4, y: 4))
        queue.enqueue(.scroll(x: 5, y: 5, deltaY: 1))
        #expect(queue.waiting == [.scroll(x: 5, y: 5, deltaY: 21), .hover(x: 4, y: 4)])
        // A key in between does: the wheel after it is a new turn.
        queue.enqueue(.key("a"))
        queue.enqueue(.scroll(x: 6, y: 6, deltaY: 2))
        #expect(queue.waiting.suffix(2) == [.key("a"), .scroll(x: 6, y: 6, deltaY: 2)])
    }

    @Test func pressesReleasesKeysTextAndDialogAnswersKeepTheirOrder() {
        var queue = busyQueue()
        let inputs: [PortalInput] = [
            .mouseDown(x: 1, y: 1, tab: tabA), .mouseUp(x: 1, y: 1, tab: tabA), .mouseDown(x: 1, y: 1, tab: tabA),
            .mouseUp(x: 1, y: 1, tab: tabA), .key("a"), .key("a"), .insertText(Redacted("한")),
            .insertText(Redacted("한")), .dialogAccept(nil), .dialogAccept(Redacted("yes")), .dialogDismiss,
            .dialogDismiss
        ]
        inputs.forEach { queue.enqueue($0) }
        #expect(queue.waiting == inputs)
        queue.finish(succeeded: true)
        var sent: [PortalInput] = []
        while let input = queue.next() {
            sent.append(input)
            queue.finish(succeeded: true)
        }
        #expect(sent == inputs)
    }

    @Test func theHeldDragFollowsWhatTheDaemonWasSent() {
        var queue = PortalInputQueue()
        queue.enqueue(.mouseDown(x: 10, y: 20, tab: tabA))
        // Pressed in the window, not yet sent: the page holds nothing.
        #expect(queue.isButtonHeld)
        #expect(queue.heldDrag == nil)
        #expect(queue.next() == .mouseDown(x: 10, y: 20, tab: tabA))
        // Sent: it counts as held before the daemon answers, so a lost answer still gets a release.
        #expect(queue.heldDrag == PortalHeldDrag(tab: tabA, x: 10, y: 20))
        queue.finish(succeeded: true)
        queue.enqueue(.dragMove(x: 30, y: 40, tab: tabA))
        #expect(queue.next() == .dragMove(x: 30, y: 40, tab: tabA))
        #expect(queue.heldDrag == PortalHeldDrag(tab: tabA, x: 30, y: 40))
        queue.finish(succeeded: true)
        queue.enqueue(.mouseUp(x: 50, y: 60, tab: tabA))
        #expect(queue.next() == .mouseUp(x: 50, y: 60, tab: tabA))
        #expect(queue.heldDrag != nil && queue.isButtonHeld)
        queue.finish(succeeded: true)
        #expect(queue.heldDrag == nil)
        #expect(!queue.isButtonHeld)
    }

    @Test func aReleaseTheDaemonRefusedIsStillOwed() {
        var queue = PortalInputQueue()
        queue.enqueue(.mouseDown(x: 10, y: 20, tab: tabA))
        _ = queue.next()
        queue.finish(succeeded: true)
        queue.enqueue(.mouseUp(x: 11, y: 21, tab: tabA))
        _ = queue.next()
        queue.finish(succeeded: false)
        #expect(!queue.isButtonHeld)
        #expect(queue.close() == PortalHeldDrag(tab: tabA, x: 11, y: 21))
    }

    @Test func closingOwesAReleaseAtTheLastPointOfTheGesture() {
        var queue = PortalInputQueue()
        queue.enqueue(.mouseDown(x: 10, y: 20, tab: tabA))
        _ = queue.next()
        queue.finish(succeeded: true)
        queue.enqueue(.dragMove(x: 30, y: 40, tab: tabA))
        _ = queue.next()
        // The newest move never left the window; the release goes where the person had the pointer.
        queue.enqueue(.dragMove(x: 70, y: 80, tab: tabA))
        queue.enqueue(.key("a"))
        #expect(queue.close() == PortalHeldDrag(tab: tabA, x: 70, y: 80))
        #expect(queue.isClosed && queue.waiting.isEmpty && queue.heldDrag == nil && !queue.isButtonHeld)
        // Only once.
        #expect(queue.close() == nil)
    }

    @Test func closingOwesNothingWithoutASentPress() {
        var idle = PortalInputQueue()
        #expect(idle.close() == nil)

        var unsent = busyQueue()
        unsent.enqueue(.mouseDown(x: 1, y: 1, tab: tabA))
        unsent.enqueue(.dragMove(x: 2, y: 2, tab: tabA))
        #expect(unsent.close() == nil)
    }

    @Test func aClosedQueueTakesAndGivesNothing() {
        var queue = PortalInputQueue()
        queue.enqueue(.key("a"))
        _ = queue.close()
        queue.enqueue(.key("b"))
        queue.enqueue(.mouseDown(x: 1, y: 1, tab: nil))
        #expect(queue.waiting.isEmpty)
        #expect(queue.next() == nil)
        #expect(!queue.isButtonHeld)
    }

    @Test func typedTextIsNeverPrinted() {
        let input = PortalInput.insertText(Redacted("hunter2"))
        #expect(!String(describing: input).contains("hunter2"))
        #expect(!String(reflecting: PortalInput.dialogAccept(Redacted("hunter2"))).contains("hunter2"))
    }
}
