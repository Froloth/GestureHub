public import Foundation

/// Run on a dispatch worker. A fresh process avoids CoreGraphics' cached permission state.
public enum ScreenRecordingProbe {
    public static let granted = Data("granted\n".utf8)
    public static let arguments = ["--as", "gesturectl", "--check-screen-recording"]

    public static func check(
        executable: URL, arguments: [String] = arguments, timeout: TimeInterval = 5
    ) -> Bool {
        let child = Process()
        let output = Pipe()
        let done = DispatchSemaphore(value: 0)
        child.executableURL = executable
        child.arguments = arguments
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        child.terminationHandler = { _ in done.signal() }
        do {
            try child.run()
        } catch {
            return false
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            if child.isRunning { child.terminate() }
            if done.wait(timeout: .now() + 1) == .timedOut && child.isRunning {
                kill(child.processIdentifier, SIGKILL)
            }
            return false
        }
        guard child.terminationReason == .exit, child.terminationStatus == 0 else { return false }
        // A descendant may still have the write end. Never wait for EOF.
        let descriptor = output.fileHandleForReading.fileDescriptor
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: granted.count + 1)
        let count = read(descriptor, &bytes, bytes.count)
        return count == granted.count && Data(bytes.prefix(count)) == granted
    }
}
