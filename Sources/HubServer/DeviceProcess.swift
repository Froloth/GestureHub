import Darwin
import Foundation
import GestureAutomationServer
import HubCore
import HubIPC
import HubMCP
import Synchronization

final class DeviceProcess: DeviceHelper {
    private let process = Process()
    private let channel: FrameChannel
    private let done = DispatchGroup()
    private let ending = NSLock()
    private let movement = Mutex<DispatchTime?>(nil)
    private let executing = DispatchGroup()

    init(binary: URL, session: HelperSession) throws {
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.executableURL = binary
        process.arguments = ["--as", "gesturectl", "helper"]
        process.environment = HostEnvironment.deviceHelper(buildRoots: session.hello.buildRoots)
        let readEnd = dup(output.fileHandleForReading.fileDescriptor)
        let writeEnd = dup(input.fileHandleForWriting.fileDescriptor)
        channel = FramedChannels.adopt(input: readEnd, output: writeEnd)
        guard readEnd >= 0, writeEnd >= 0 else { throw ChannelError.system(errno) }
        done.enter()
        process.terminationHandler = { [done] _ in done.leave() }
        do { try process.run() } catch {
            done.leave()
            throw error
        }
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        do { try channel.write(JSONEncoder().encode(session), deadline: .now() + 5) } catch {
            end(force: true)
            throw error
        }
    }

    func execute(_ request: Data, cancellation: Data, cancelled: @Sendable () -> Bool) throws -> Data {
        guard process.isRunning else { throw ChannelError.ended }
        executing.enter()
        defer {
            movement.withLock { $0 = nil }
            executing.leave()
        }
        try channel.write(request, deadline: .now() + 10)
        var deadline: DispatchTime?
        while true {
            if cancelled(), deadline == nil {
                deadline = .now() + 5
                try channel.write(cancellation, deadline: deadline)
            }
            if let deadline, DispatchTime.now() >= max(deadline, movement.withLock({ $0 ?? deadline })) {
                throw ChannelError.timeout
            }
            do {
                guard let frame = try channel.read(deadline: .now() + .milliseconds(100)) else {
                    throw ChannelError.ended
                }
                if let limit = HelperMovement.deadline(frame) {
                    movement.withLock { $0 = limit }
                    continue
                }
                return frame
            } catch ChannelError.timeout {
                continue
            }
        }
    }

    func end(force: Bool) {
        ending.lock()
        defer { ending.unlock() }
        // closeConnection also ends a helper whose call is still draining after cancellation.
        if let limit = movement.withLock({ $0 }) { _ = executing.wait(timeout: limit) }
        if !force, process.isRunning {
            try? channel.write(Data("end".utf8), deadline: .now() + 1)
            _ = done.wait(timeout: .now() + 2)
        }
        channel.close()
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            _ = done.wait(timeout: .now() + 5)
        }
    }
}
