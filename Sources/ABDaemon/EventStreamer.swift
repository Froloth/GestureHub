internal import ABCore
internal import ABProtocol
internal import HubIPC

/// A watcher that `events.subscribe` started, waiting for its connection to take it over.
struct EventStreamPlan: Sendable {
    var hub: SessionEventHub
    var subscription: SessionEventHub.Subscription
    var maxEvents: Int?
    var timeout: Duration?
}

/// Writes the events of a subscription as `EventStreamFrame` lines until `maxEvents` or the timeout is
/// reached, the event log closes, or the client goes away. The last line names the reason; a client that
/// went away gets nothing more.
enum EventStreamer {
    static func run(
        _ plan: EventStreamPlan, outbound: FrameChannel,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        didTimeOut: @Sendable () -> Void = {}
    ) async {
        let progress = EventStreamProgress()
        let reason = await withTaskGroup(of: EventStreamEndReason?.self) { group in
            group.addTask {
                await deliver(plan, progress: progress, outbound: outbound)
            }
            if let timeout = plan.timeout {
                group.addTask {
                    (try? await sleep(timeout)) == nil ? nil : .timeout
                }
            }
            let first: EventStreamEndReason? = await group.next().flatMap(\.self)
            if first == .timeout {
                // Cancelling a partial write tears down the channel. Finish that frame before the end line.
                progress.stop()
                await plan.hub.unsubscribe(plan.subscription.id)
                didTimeOut()
            } else {
                group.cancelAll()
            }
            return first
        }
        let id = plan.subscription.id
        await plan.hub.unsubscribe(id)
        guard let reason, !Task.isCancelled else { return }
        let end = EventStreamEnd(
            reason: reason, delivered: progress.delivered, dropped: await plan.hub.droppedCount(of: id))
        do {
            try await outbound.sendFrame(try RPCCodec.encode(EventStreamFrame(end: end)))
        } catch {
            outbound.close()
        }
    }

    /// Returns `.maxEvents` or `.closed`, or nil when the task was cancelled or a write failed.
    private static func deliver(
        _ plan: EventStreamPlan,
        progress: EventStreamProgress,
        outbound: FrameChannel
    ) async -> EventStreamEndReason? {
        for await event in plan.subscription.events {
            guard !progress.stopped, !Task.isCancelled else { return nil }
            do {
                try await outbound.sendFrame(try RPCCodec.encode(EventStreamFrame(event: event)))
            } catch {
                outbound.close()
                return nil
            }
            let delivered = progress.increment()
            if let maxEvents = plan.maxEvents, delivered >= maxEvents {
                return .maxEvents
            }
        }
        return Task.isCancelled ? nil : .closed
    }
}
