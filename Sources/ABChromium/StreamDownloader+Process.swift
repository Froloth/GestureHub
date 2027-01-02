internal import ABCore
internal import Darwin
internal import Foundation
internal import Synchronization

extension StreamDownloader {
    struct SubprocessResult: Sendable {
        var exitCode: Int32
        var stdout: String
        var stderr: String
    }

    static func locateBinary(
        named name: String, overrideKey: String, environment: [String: String]
    ) throws(ABError) -> String {
        if let explicit = environment[overrideKey], !explicit.isEmpty,
           FileManager.default.isExecutableFile(atPath: explicit) {
            return explicit
        }
        let envDirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in envDirs + ["/opt/homebrew/bin", "/usr/local/bin"] {
            let candidate = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        throw missingDependency(name)
    }

    static func missingDependency(_ binary: String) -> ABError {
        ABError(
            .actionFailed, "missing required media tool: \(binary)",
            hint: "install \(binary) with Homebrew (`brew install \(binary)`)",
            details: ["reason": .string("dependency_missing"), "binary": .string(binary)])
    }

    static func classifyFailure(exitCode: Int32, stderr: String) -> ABError {
        let lower = stderr.lowercased()
        if lower.contains("drm protected") || lower.contains("known drm") {
            return ABError(
                .policyBlocked, "stream is DRM-protected and cannot be downloaded",
                details: ["reason": .string("drm_protected")])
        }
        let snippet = String(stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        return ABError(
            .actionFailed, "stream download failed (exit \(exitCode)): \(snippet)",
            hint: "update yt-dlp (`brew upgrade yt-dlp`)",
            details: ["reason": .string("extractor_failed")])
    }

    static func runSubprocess(
        executable: String, arguments: [String], environment: [String: String], timeout: Duration
    ) async throws(ABError) -> SubprocessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            throw ABError(.actionFailed, "cannot run \(executable): \(error.localizedDescription)")
        }
        let outBox = Mutex<Data>(Data())
        let errBox = Mutex<Data>(Data())
        let group = DispatchGroup()
        drain(stdout, group: group) { data in outBox.withLock { $0 = data } }
        drain(stderr, group: group) { data in errBox.withLock { $0 = data } }
        let seconds = max(1, Int(timeout.components.seconds))
        let timedOut = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = waitForProcess(
                        process, exited: exited, group: group, pipes: [stdout, stderr], seconds: seconds)
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            process.terminate()
        }
        if timedOut {
            throw ABError(.timeout, "stream download timed out after \(seconds)s")
        }
        let outText = String(bytes: outBox.withLock { $0 }, encoding: .utf8) ?? ""
        let errText = String(bytes: errBox.withLock { $0 }, encoding: .utf8) ?? ""
        return SubprocessResult(exitCode: process.terminationStatus, stdout: outText, stderr: errText)
    }

    private static func waitForProcess(
        _ process: Process, exited: DispatchSemaphore, group: DispatchGroup, pipes: [Pipe], seconds: Int
    ) -> Bool {
        let waitOutcome = exited.wait(timeout: .now() + .seconds(seconds))
        let timedOut = waitOutcome == .timedOut
        if timedOut {
            process.terminate()
            _ = exited.wait(timeout: .now() + .seconds(3))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        if group.wait(timeout: .now() + .seconds(2)) == .timedOut {
            for pipe in pipes { try? pipe.fileHandleForReading.close() }
        }
        return timedOut
    }

    private static func drain(_ pipe: Pipe, group: DispatchGroup, into sink: @escaping @Sendable (Data) -> Void) {
        group.enter()
        let handle = pipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            sink(handle.readDataToEndOfFile())
            group.leave()
        }
    }
}
