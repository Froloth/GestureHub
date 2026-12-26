import Foundation
@testable import HubCatalog
import Testing

/// A time limit only reports a test whose code blocks. This one ends the process, so that no check waits for ever.
private struct ProcessLimit: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase _: Test.Case?,
                      performing function: @Sendable () async throws -> Void) async throws {
        let ended = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            guard ended.wait(timeout: .now() + 90) == .timedOut else { return }
            fatalError("\(test.name) did not end within 90 seconds")
        }
        defer { ended.signal() }
        try await function()
    }
}

private extension Trait where Self == ProcessLimit {
    static var endsTheProcess: Self { Self() }
}

/// C12: a document is read once, with a limit, and the handler gets the bytes that were checked.
@Suite(.timeLimit(.minutes(1)), .endsTheProcess) struct Documents {
    private static let good = #"{"name":"a","steps":[]}"#

    private static func play(texts: Set<ToolList> = [], limit: Int? = nil) -> Catalog {
        let play = RealTools.play.with { entry in
            entry.lists = [.new, .simulator]
            entry.shape.fields[0].documentText = texts
        }
        return Catalog([play, RealTools.scenario.with { $0.byteLimit = limit ?? $0.byteLimit }], appVersion: "1")
    }

    private static func check(_ value: Any, on list: ToolList = .new, _ catalog: Catalog = play()) throws -> Arguments {
        try ServedList(catalog, on: list).check("app", ["action": "scenario", "scenario": value]).arguments
    }

    private static func error(_ value: Any, on list: ToolList = .new, _ catalog: Catalog = play()) -> String {
        do {
            _ = try check(value, on: list, catalog)
            return "accepted"
        } catch {
            return error.localizedDescription
        }
    }

    private static func folder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    /// The file changes after the check. The handler still has what was checked.
    @Test func theCheckedBytesRun() throws {
        try Self.folder { folder in
            let file = folder.appending(path: "demo.json")
            try Data(Self.good.utf8).write(to: file)
            let arguments = try Self.check(file.path)
            try Data("broken".utf8).write(to: file)
            let payload = try arguments.document("scenario")
            #expect(payload.data == Data(Self.good.utf8))
            #expect(payload.file?.path == file.path)
            #expect(try arguments.require("scenario") == file.path)
            var coverage = Coverage(RealTools.play)
            try coverage.add(arguments)
            try coverage.check()
        }
        let inline = try Self.check(["name": "a", "steps": [Any]()] as [String: Any]).document("scenario")
        #expect(inline.data == Data(Self.good.utf8) && inline.file == nil)
        #expect(throws: InputError.self) {
            try Self.check(["name": "a", "steps": [Any]()] as [String: Any]).document("other")
        }
    }

    /// A pipe has its content once. It is checked like a file, and the handler gets it.
    @Test func pipes() throws {
        let arguments = try Self.check(Self.piped(Self.good)), wrong = #"{"name":"a","typo":1,"steps":[]}"#
        #expect(try arguments.document("scenario").data == Data(Self.good.utf8))
        #expect(Self.error(try Self.piped(wrong)).hasPrefix("scenario.typo: unknown key"))
    }

    /// The writer of a named pipe may come after the reader.
    @Test func namedPipe() throws {
        try Self.folder { folder in
            let pipe = folder.appending(path: "pipe").path, text = Array(Self.good.utf8)
            #expect(mkfifo(pipe, 0o600) == 0)
            Thread.detachNewThread {
                // It can open only when somebody reads. 10 seconds at most.
                for _ in 0..<10_000 {
                    let writer = open(pipe, O_WRONLY | O_NONBLOCK)
                    guard writer < 0 else {
                        _ = text.withUnsafeBytes { write(writer, $0.baseAddress, $0.count) }
                        close(writer)
                        return
                    }
                    usleep(1000)
                }
            }
            let data = try Self.check(pipe).document("scenario").data
            #expect(data == Data(Self.good.utf8))
        }
    }

    /// A copy of a descriptor blocks like the first one, also when it is a named pipe at its end.
    @Test func namedPipeOfTheCaller() throws {
        try Self.folder { folder in
            let pipe = folder.appending(path: "pipe").path, text = Array(Self.good.utf8)
            try #require(mkfifo(pipe, 0o600) == 0)
            let reader = open(pipe, O_RDONLY | O_NONBLOCK), writer = open(pipe, O_WRONLY)
            try #require(reader >= 0 && writer >= 0 && fcntl(reader, F_SETFL, 0) == 0)
            defer { close(reader) }
            #expect(text.withUnsafeBytes { write(writer, $0.baseAddress, $0.count) } == text.count)
            close(writer)
            let data = try Self.check("/dev/fd/\(reader)").document("scenario").data
            #expect(data == Data(Self.good.utf8))
        }
    }

    /// A process with many open files gives a descriptor that does not fit into the set of the usual `select`.
    @Test func manyOpenFiles() throws {
        var files = rlimit()
        try #require(getrlimit(RLIMIT_NOFILE, &files) == 0)
        if files.rlim_cur < 4096 {
            files.rlim_cur = 4096
            try #require(setrlimit(RLIMIT_NOFILE, &files) == 0)
        }
        try Self.folder { folder in
            let pipe = folder.appending(path: "pipe").path, text = Array(Self.good.utf8)
            try #require(mkfifo(pipe, 0o600) == 0)
            let reader = open(pipe, O_RDONLY | O_NONBLOCK), writer = open(pipe, O_WRONLY)
            let file = fcntl(reader, F_DUPFD, 2000)
            close(reader)
            try #require(file >= 2000 && writer >= 0 && fcntl(file, F_SETFL, 0) == 0)
            defer { close(file) }
            #expect(text.withUnsafeBytes { write(writer, $0.baseAddress, $0.count) } == text.count)
            close(writer)
            #expect(try FileContent.content(of: file, pipe, 1000, S_IFIFO) {} == Data(Self.good.utf8))
        }
    }

    /// The path of a pipe whose writer is done. Its reading end stays open until the test process ends.
    private static func piped(_ text: String) throws -> String {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(text.utf8))
        try pipe.fileHandleForWriting.close()
        return "/dev/fd/\(dup(pipe.fileHandleForReading.fileDescriptor))"
    }

    @Test func limits() throws {
        try Self.folder { folder in
            let file = folder.appending(path: "demo.json")
            try Data(Self.good.utf8).write(to: file)
            let size = Self.good.utf8.count
            #expect(Self.error(file.path, Self.play(limit: size)) == "accepted")
            #expect(Self.error(file.path, Self.play(limit: size - 1))
                .hasPrefix("scenario: \(file.path) is larger than \(size - 1) bytes"))
            #expect(Self.error(try Self.piped(Self.good), Self.play(limit: size - 1)).contains("is larger than"))
            #expect(Self.error(folder.path).contains("is a folder"))
            #expect(Self.error(folder.path + "/none").contains("there is no file"))
        }
    }

    /// F8: what stands in the call itself has the limit of the file, with the spaces that came with it.
    @Test func limitsInsideTheCall() {
        let size = Self.good.utf8.count, spaced = Self.good + String(repeating: " ", count: 10)
        let object: [String: Any] = ["name": "a", "steps": [Any]()]
        for (value, own) in [(Self.good as Any, size), (spaced as Any, size + 10), (object as Any, size)] {
            #expect(Self.error(value, on: .simulator, Self.play(texts: [.simulator], limit: own)) == "accepted")
            #expect(Self.error(value, on: .simulator, Self.play(texts: [.simulator], limit: own - 1))
                .hasPrefix("scenario: is larger than \(own - 1) bytes"))
        }
        // The size comes before the content: this text is no JSON.
        let small = Self.play(texts: [.simulator], limit: size)
        #expect(Self.error("{" + spaced, on: .simulator, small).contains("is larger than"))
    }

    private struct Stop: Error {}

    /// F2, F4: a call that another process runs, or that is cancelled, leaves the pipe as it was.
    @Test(arguments: [true, false]) func aPipeThatNobodyMayRead(_ isElsewhere: Bool) throws {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(Self.good.utf8))
        try pipe.fileHandleForWriting.close()
        let path = "/dev/fd/\(pipe.fileHandleForReading.fileDescriptor)"
        let input: [String: Any] = ["action": "scenario", "scenario": path], served = ServedList(Self.play())
        if isElsewhere {
            let arguments = try served.check("app", input, files: .elsewhere).arguments
            #expect(try arguments.require("scenario") == path)
            #expect(throws: InputError.self) { try arguments.document("scenario") }
        } else {
            #expect(throws: Stop.self) { try served.check("app", input, files: .reading { throw Stop() }) }
        }
        #expect(try pipe.fileHandleForReading.readToEnd() == Data(Self.good.utf8))
    }

    /// F4: also a reader that has begun and gets nothing asks whether somebody still waits for it.
    @Test func aSilentPipe() throws {
        let pipe = Pipe(), path = "/dev/fd/\(pipe.fileHandleForReading.fileDescriptor)"
        var questions = 0
        #expect(throws: Stop.self) {
            try ServedList(Self.play()).check("app", ["action": "scenario", "scenario": path], files: .reading {
                questions += 1
                if questions == 4 { throw Stop() }
            })
        }
        #expect(questions == 4)
        // The flags belong to the pipe of the caller too.
        #expect(fcntl(pipe.fileHandleForReading.fileDescriptor, F_GETFL) & O_NONBLOCK == 0)
        try pipe.fileHandleForWriting.close()
    }

    /// The text of the document is a value only where it always was one.
    @Test func textOfTheDocument() throws {
        let old = Self.play(texts: [.simulator])
        #expect(try Self.check(" " + Self.good, on: .simulator, old).document("scenario").data == Data(Self.good.utf8))
        #expect(Self.error(#"{"typo":1}"#, on: .simulator, old).hasPrefix("scenario.typo: unknown key"))
        #expect(Self.error("[1]", on: .simulator, old).contains("the text does not hold a JSON object"))
        #expect(Self.error(Self.good, on: .new, old).contains("there is no file"))
    }

    /// The audit has no files, so an example that names one gets the example of the document, and that one is checked.
    @Test func examplesWithFiles() {
        #expect(Self.play().problems.isEmpty)
        let scenario = RealTools.scenario.with { $0.examples = [#"{"typo":1}"#] }
        let problems = Catalog([RealTools.play, scenario], appVersion: "1").problems
        #expect(problems.contains { $0.hasPrefix("app scenario: ") && $0.contains("scenario.typo: unknown key") })
    }
}
