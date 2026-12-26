import Darwin
import Foundation

/// 외부 명령 실행 도우미.
public enum Shell {
    /// simctl 실행 파일 경로. xcrun을 거치지 않으면 호출마다 조금 빨라진다. Xcode가 없으면 없는 경로이고, 실행은 `DeveloperTools`가 막는다.
    public static var simctl: String { DeveloperTools.current.simctl }

    /// `timeout`(초)이 지나도 끝나지 않으면 SIGTERM, 2초 뒤 SIGKILL로 끝내고 `ShellTimeout`을 던진다.
    @discardableResult
    public static func run(_ path: String, _ args: [String], input: Data? = nil, timeout: Double? = nil) throws -> String {
        try autoreleasepool { try execute(path, args, input: input, timeout: timeout) }
    }

    private static func execute(_ path: String, _ args: [String], input: Data?, timeout: Double?) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        // simctl pbcopy·pbpaste 등은 로캘이 없으면 글자를 Mac Roman으로 읽어 한글·이모지가 깨진다.
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        task.environment = env
        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err
        let inPipe = input.map { _ in Pipe() }
        if let inPipe { task.standardInput = inPipe }
        // A child can close both pipes before exiting. A timed call must bound both waits.
        let exited = DispatchSemaphore(value: 0)
        let deadline = timeout.map { DispatchTime.now() + max(0, $0) }
        if deadline != nil { task.terminationHandler = { _ in exited.signal() } }
        try task.runTool()
        if let input, let inPipe {
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
        }
        // 두 파이프를 따로 읽는다. 한쪽 버퍼가 차서 자식이 멈추는 일을 막는다.
        let outBox = ShellBox(), errBox = ShellBox(), reads = DispatchGroup()
        for (pipe, box) in [(out, outBox), (err, errBox)] {
            DispatchQueue.global(qos: .userInitiated).async(group: reads) { box.data = pipe.fileHandleForReading.readDataToEndOfFile() }
        }
        if let timeout, let deadline,
           reads.wait(timeout: deadline) == .timedOut || exited.wait(timeout: deadline) == .timedOut {
            // 손자 프로세스가 파이프를 쥐고 있을 수 있으므로 읽기 완료는 기다리지 않는다.
            terminate(task, grace: 2)
            throw ShellTimeout(command: ([path] + args).joined(separator: " "), seconds: timeout)
        }
        reads.wait()
        task.waitUntilExit()
        let outData = outBox.data, errData = errBox.data
        let output = String(decoding: outData, as: UTF8.self)
        guard task.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GestureHubError(String(localized: "\(([path] + args).joined(separator: " ")) 실패: \(message.isEmpty ? output : message)"))
        }
        return output
    }

    /// SIGTERM을 보내고 `grace`초 안에 끝나지 않으면 SIGKILL을 보낸다. 끝없이 기다리지 않는다.
    public static func terminate(_ process: Process, grace: Double) {
        guard process.isRunning else { return }
        process.terminate()
        let end = Date().addingTimeInterval(grace)
        while process.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        let killed = Date().addingTimeInterval(1)
        while process.isRunning && Date() < killed { Thread.sleep(forTimeInterval: 0.02) }
    }
}

/// `Shell.run`이 시한 안에 끝나지 않았다.
public struct ShellTimeout: LocalizedError, Equatable, Sendable {
    public let command: String
    public let seconds: Double

    public init(command: String, seconds: Double) {
        self.command = command
        self.seconds = seconds
    }

    public var errorDescription: String? { "\(command.prefix(200)) did not finish within \(Int(seconds.rounded())) seconds and was stopped." }
}

private final class ShellBox: @unchecked Sendable { var data = Data() }
