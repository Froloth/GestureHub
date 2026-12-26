import AppKit

typealias JSON = [String: Any]

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Sleeps while the main run loop keeps `NSWorkspace` current.
func pause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    repeat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        usleep(5_000)
    } while Date() < end
}

@discardableResult
func waitUntil(_ timeout: Double, _ condition: () throws -> Bool) rethrows -> Bool {
    let end = Date().addingTimeInterval(timeout)
    repeat {
        if try condition() { return true }
        pause(0.05)
    } while Date() < end
    return try condition()
}

struct Output { let status: Int32, text: String }

@discardableResult
func run(_ path: String, _ arguments: [String] = [], timeout: Double = 30, environment: [String: String]? = nil) -> Output {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    if let environment { process.environment = environment }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    FileManager.default.createFile(atPath: file.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: file) }
    guard let handle = FileHandle(forWritingAtPath: file.path) else { return Output(status: -1, text: "no scratch file") }
    process.standardOutput = handle
    process.standardError = handle
    process.standardInput = FileHandle.nullDevice
    do { try process.run() } catch { return Output(status: -1, text: "\(error)") }
    let finished = waitUntil(timeout) { !process.isRunning }
    if !finished { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    return Output(status: finished ? process.terminationStatus : -1, text: text)
}

struct Proc { let pid: pid_t, command: String }

func processes() -> [Proc] {
    run("/bin/ps", ["-axww", "-o", "pid=,command="]).text.split(separator: "\n").compactMap { line in
        let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let pid = pid_t(parts[0]) else { return nil }
        return Proc(pid: pid, command: String(parts[1]))
    }
}

func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

func encode(_ object: Any) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    return String(decoding: data, as: UTF8.self)
}

func decode(_ text: String) -> JSON? {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? JSON
}

func short(_ text: String, _ limit: Int = 300) -> String {
    let flat = text.replacingOccurrences(of: "\n", with: " | ")
    return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
}

func emit(_ type: String, _ body: JSON) {
    var line = body
    line["type"] = type
    print("@@LIVE " + encode(line))
    fflush(stdout)
}

func note(_ text: String) {
    print(text)
    fflush(stdout)
}
