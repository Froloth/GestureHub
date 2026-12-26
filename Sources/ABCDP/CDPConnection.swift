public import ABCore

/// Moves whole CDP messages between the connection and the browser.
public protocol CDPTransport: Sendable {
    /// Runs until the transport ends or the task is cancelled.
    ///
    /// Writes every frame of `outbound` to the browser and calls `onFrame` for every frame read.
    /// `onFrame` is awaited before the next read, which gives the reader back pressure.
    func run(
        outbound: AsyncStream<[UInt8]>,
        onFrame: @escaping @Sendable ([UInt8]) async -> Void
    ) async throws
}

/// Correlates CDP commands with their responses and fans events out to subscribers.
public actor CDPConnection {
    /// Events kept per subscriber before the oldest are dropped.
    public static let eventBufferSize = 4096

    private var transport: (any CDPTransport)?
    private let outboundStream: AsyncStream<[UInt8]>
    private let outbound: AsyncStream<[UInt8]>.Continuation

    private var runTask: Task<Void, Never>?
    private var isClosed = false
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
    private var nextSubscriberID = 0
    private var subscribers: [Int: AsyncStream<CDPEvent>.Continuation] = [:]

    /// Events that could not be delivered because a subscriber's buffer was full.
    public private(set) var droppedEventCount = 0
    /// Inbound frames that were not valid CDP messages.
    public private(set) var malformedFrameCount = 0

    public init(transport: any CDPTransport) {
        self.transport = transport
        (self.outboundStream, self.outbound) = AsyncStream<[UInt8]>.makeStream()
    }

    /// Starts the read and write loops. Calling it again has no effect.
    public func start() {
        guard runTask == nil, !isClosed, let transport else { return }
        self.transport = nil
        let stream = outboundStream
        runTask = Task { [transport] in
            // A transport failure and a clean end mean the same thing here: the connection is gone.
            try? await transport.run(outbound: stream) { frame in
                await self.receive(frame)
            }
            self.finish()
        }
    }

    /// Sends a command and returns its result. A command whose caller left is not sent. `willSend` runs right before
    /// the command goes out and can still stop it, so the caller learns whether anything was sent.
    public func send(
        _ method: String, params: JSONValue? = nil, sessionID: String? = nil,
        willSend: @Sendable () throws -> Void = {}
    ) async throws -> JSONValue {
        guard !isClosed else { throw CDPError.connectionClosed }
        nextID += 1
        let id = nextID
        let frame = try CDPCodec.encode(CDPCommand(id: id, method: method, params: params, sessionId: sessionID))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    if CallerConnection.ended() { throw ABError.connectionEnded }
                    if Task.isCancelled { throw CancellationError() }
                    try willSend()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                pending[id] = continuation
                if let dispatch = CommandDispatch.current, Self.changesPage(method) { dispatch.record() }
                outbound.yield(frame)
            }
        } onCancel: {
            Task { await self.abandon(id) }
        }
    }

    /// Returns a stream of events. The stream ends when the connection closes.
    public func events() -> AsyncStream<CDPEvent> {
        let (stream, continuation) = AsyncStream<CDPEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(Self.eventBufferSize))
        guard !isClosed else {
            continuation.finish()
            return stream
        }
        nextSubscriberID += 1
        let id = nextSubscriberID
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(id) }
        }
        return stream
    }

    /// Returns once the connection has closed, or when the calling task is cancelled.
    public func waitUntilClosed() async {
        for await _ in events() {}
    }

    /// Closes the transport and fails everything that is still pending.
    public func close() async {
        runTask?.cancel()
        await runTask?.value
        finish()
    }

    private func receive(_ frame: [UInt8]) {
        let message: CDPInbound
        do {
            message = try CDPCodec.decode(frame)
        } catch {
            malformedFrameCount += 1
            return
        }
        switch message {
        case let .response(id, result):
            pending.removeValue(forKey: id)?.resume(with: result.mapError { $0 as any Error })
        case .event(let event):
            for subscriber in subscribers.values {
                if case .dropped = subscriber.yield(event) {
                    droppedEventCount += 1
                }
            }
        }
    }

    private func abandon(_ id: Int) {
        pending.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    private func unsubscribe(_ id: Int) {
        subscribers[id] = nil
    }

    private func finish() {
        guard !isClosed else { return }
        isClosed = true
        outbound.finish()
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values {
            continuation.resume(throwing: CDPError.connectionClosed)
        }
        let listeners = subscribers
        subscribers.removeAll()
        for listener in listeners.values {
            listener.finish()
        }
    }
}

// Resolving, checking actionability and looking up an option all precede input.
// Script and UA commands mark their own sends since probes and initial attachment share those methods.
extension CDPConnection {
    private static func changesPage(_ method: String) -> Bool {
        switch method {
        case "Page.navigate", "Page.navigateToHistoryEntry", "Page.reload", "Page.handleJavaScriptDialog",
             "DOM.focus", "DOM.setFileInputFiles", "Network.deleteCookies", "Network.clearBrowserCookies",
             "Target.createTarget", "Target.activateTarget", "Target.closeTarget", "Tracing.start", "Tracing.end",
             "Fetch.enable", "Fetch.disable", "Emulation.setDeviceMetricsOverride",
             "Emulation.clearDeviceMetricsOverride": true
        default: method.hasPrefix("Input.")
        }
    }
}
