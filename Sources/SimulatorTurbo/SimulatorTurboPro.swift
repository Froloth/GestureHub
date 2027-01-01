import Foundation
import CoreGraphics
import CoreML
import Darwin
import GestureCore
import ImageIO
import SimBridge
import SimulatorCoordination
import SimulatorEngine
import Vision

/// Runs a tool with its arguments: `Shell.run`, or the command of a controller, which refuses it after `closeInput()`.
/// How a device call of several commands reaches the device: directly, or through a controller, which refuses once it is
/// closed. `check` stands before each step and throws when that step must not run.
struct DeviceTools {
    var check: () throws -> Void
    var run: (String, [String]) throws -> String
    var start: (Process) throws -> Void
    var wake: (String) -> Void

    init(cancel: CancellationFlag? = nil, freezeManager: SimulatorFreezeManager = .shared) {
        wake = { freezeManager.thawIfNeeded(udid: $0) }
        check = { try cancel?.check() }
        run = { path, args in
            if args.first == "simctl", args.dropFirst().first == "bootstatus" {
                return try BoundedSimctl(cancel: cancel, seconds: .infinity).run(Array(args.dropFirst()))
            }
            return try Shell.run(path, args)
        }
        start = { try $0.runTool() }
    }

    init(_ controller: DeviceController, cancel: CancellationFlag? = nil) {
        self.init(cancel: cancel)
        check = {
            try cancel?.check()
            try controller.requireOpenInput()
        }
        run = { path, args in
            if args.starts(with: ["simctl", "bootstatus"]) {
                return try BoundedSimctl.waitingForBoot(cancel: cancel) { try controller.command(args, tool: path) }
            }
            return try controller.command(args, tool: path)
        }
        start = controller.start
    }

    /// Whether a value that was written is there. A write can fail without an error, or be undone at once.
    func reads(_ value: String, _ path: String, _ args: [String]) -> Bool {
        (try? run(path, args))?.trimmingCharacters(in: .whitespacesAndNewlines) == value
    }

    /// The thaw changes the device too, and it can take long enough for a cancel.
    func thaw(udid: String) throws {
        try check()
        wake(udid)
        try check()
    }
}

// MARK: - 1. Vision Pixel OCR (Works on Metal / Canvas / Games / Zero-AX Screens)

public struct SimulatorOCRItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(text)@\(Int(x * 1000)),\(Int(y * 1000))" }
    public var text: String
    public var confidence: Double
    /// Top-left normalized bounding box (0...1), matching GestureHub's touch coordinate system.
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public var centerX: Double { min(1, max(0, x + width * 0.5)) }
    public var centerY: Double { min(1, max(0, y + height * 0.5)) }

    public init(text: String, confidence: Double, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.confidence = confidence
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct SimulatorOCRReport: Codable, Equatable, Sendable {
    public var udid: String
    public var elapsedMs: Double
    public var imageWidth: Int
    public var imageHeight: Int
    public var items: [SimulatorOCRItem]

    public var fullText: String {
        items.map(\.text).joined(separator: "\n")
    }

    public init(udid: String, elapsedMs: Double, imageWidth: Int, imageHeight: Int, items: [SimulatorOCRItem]) {
        self.udid = udid
        self.elapsedMs = elapsedMs
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.items = items
    }
}

public enum SimulatorOCR {
    /// The names in Vision for `tags`: `de` stands for `de-DE`. Nil if one is unknown. Vision itself then finds no text and says nothing.
    package static func languages(for tags: [String]) throws -> [String]? {
        let known = try supportedLanguages()
        let found = tags.map { tag in known.filter { $0 == tag || $0.hasPrefix(tag + "-") } }
        return found.contains([]) ? nil : found.flatMap(\.self)
    }

    package static func supportedLanguages() throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return try request.supportedRecognitionLanguages()
    }

    /// Without `languages`, Vision detects the language.
    public static func recognize(controller: DeviceController,
                                 languages: [String]? = ["ko-KR", "en-US", "ja-JP"]) throws -> SimulatorOCRReport {
        guard let surface = controller.copySurface(),
              let image = SurfaceImage.cgImage(from: surface) else {
            throw GestureHubError(String(localized: "화면 프레임버퍼를 읽지 못했습니다"))
        }
        return try recognize(cgImage: image, udid: controller.udid, languages: languages)
    }

    public static func recognize(cgImage: CGImage,
                                 udid: String = "",
                                 languages: [String]? = ["ko-KR", "en-US", "ja-JP"]) throws -> SimulatorOCRReport {
        let start = CFAbsoluteTimeGetCurrent()
        let workImage = SurfaceImage.resized(cgImage, maxSide: 1280)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = languages == nil
        if let languages { request.recognitionLanguages = languages }
        // Pin Vision stages to Apple Silicon CPU/AMX to avoid the ~27s cold ANE JIT compile penalty on short-lived CLI processes (~120ms cold!).
        if let cpuDevice = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true }; return false }),
           let stages = try? request.supportedComputeStageDevices {
            for stage in stages.keys {
                request.setComputeDevice(cpuDevice, for: stage)
            }
        }

        let handler = VNImageRequestHandler(cgImage: workImage, options: [:])
        try handler.perform([request])

        let observations = request.results ?? []
        var items: [SimulatorOCRItem] = []
        items.reserveCapacity(observations.count)
        for obs in observations {
            guard let top = obs.topCandidates(1).first else { continue }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // Vision boundingBox uses bottom-left origin; convert to top-left (0...1).
            let box = obs.boundingBox
            let topLeftY = max(0, min(1, 1.0 - box.origin.y - box.size.height))
            items.append(SimulatorOCRItem(
                text: trimmed,
                confidence: Double(top.confidence),
                x: Double(max(0, min(1, box.origin.x))),
                y: Double(topLeftY),
                width: Double(max(0, min(1, box.size.width))),
                height: Double(max(0, min(1, box.size.height)))
            ))
        }
        // Sort reading order: top-to-bottom (tolerance 1.8% height), then left-to-right.
        items.sort { a, b in
            if abs(a.y - b.y) > 0.018 { return a.y < b.y }
            return a.x < b.x
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return SimulatorOCRReport(
            udid: udid,
            elapsedMs: elapsedMs,
            imageWidth: cgImage.width,
            imageHeight: cgImage.height,
            items: items
        )
    }

    public static func findMatch(query: String, exact: Bool = false, in report: SimulatorOCRReport) -> SimulatorOCRItem? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        if exact {
            return report.items.first { $0.text.caseInsensitiveCompare(needle) == .orderedSame }
        }
        if let exactHit = report.items.first(where: { $0.text.caseInsensitiveCompare(needle) == .orderedSame }) {
            return exactHit
        }
        return report.items.first { $0.text.range(of: needle, options: .caseInsensitive) != nil }
    }
}

// MARK: - 2. Simulator Process Tree (`ps`) & Instruments-Style CPU Sampling Profiler (`profile`)

public struct SimulatorProcessEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var ppid: Int32
    public var name: String
    public var state: String
    public var cpuPercent: Double
    public var rssMB: Double
    public var uptime: String
    public var command: String

    public init(pid: Int32, ppid: Int32, name: String, state: String, cpuPercent: Double,
                rssMB: Double, uptime: String, command: String) {
        self.pid = pid
        self.ppid = ppid
        self.name = name
        self.state = state
        self.cpuPercent = cpuPercent
        self.rssMB = rssMB
        self.uptime = uptime
        self.command = command
    }
}

public enum SimulatorProcessSort: String, Codable, CaseIterable, Sendable {
    case cpu, rss, pid, name
}

public enum SimulatorProcessInspector {
    public static func list(udid: String,
                            filter: String? = nil,
                            sortBy: SimulatorProcessSort = .cpu) -> [SimulatorProcessEntry] {
        let upper = udid.uppercased()
        let entries = SimulatorTelemetry.scanProcesses()
        var children: [Int32: [Int32]] = [:]
        var byPID: [Int32: HostProcEntry] = [:]
        var rootPID: Int32?

        for e in entries {
            byPID[e.pid] = e
            children[e.ppid, default: []].append(e.pid)
            if e.command.contains("launchd_sim") && e.command.uppercased().contains(upper) {
                rootPID = e.pid
            }
        }
        guard let rootPID else { return [] }
        let treePIDs = SimulatorTelemetry.collectTree(root: rootPID, children: children)
        let needle = filter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var out: [SimulatorProcessEntry] = []
        out.reserveCapacity(treePIDs.count)
        for pid in treePIDs {
            guard let info = byPID[pid] else { continue }
            let shortName = Self.executableName(from: info.command)
            if !needle.isEmpty,
               shortName.range(of: needle, options: .caseInsensitive) == nil,
               info.command.range(of: needle, options: .caseInsensitive) == nil,
               String(pid) != needle {
                continue
            }
            out.append(SimulatorProcessEntry(
                pid: info.pid,
                ppid: info.ppid,
                name: shortName,
                state: info.state,
                cpuPercent: info.cpu,
                rssMB: info.rssKB / 1024.0,
                uptime: SimulatorTelemetry.compactEtime(info.etime),
                command: info.command
            ))
        }

        switch sortBy {
        case .cpu:
            out.sort { ($0.cpuPercent, $0.rssMB) > ($1.cpuPercent, $1.rssMB) }
        case .rss:
            out.sort { ($0.rssMB, $0.cpuPercent) > ($1.rssMB, $1.cpuPercent) }
        case .pid:
            out.sort { $0.pid < $1.pid }
        case .name:
            out.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return out
    }

    public static func resolveTargetPID(udid: String, target: String) throws -> (pid: Int32, name: String) {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let procs = list(udid: udid, sortBy: .cpu)
        if let numeric = Int32(trimmed) {
            if let hit = procs.first(where: { $0.pid == numeric }) {
                return (hit.pid, hit.name)
            }
            throw GestureHubError("No process with PID \(numeric) runs in the simulator \(udid)")
        }
        let jobs = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "launchctl", "list"])
        if let hit = match(trimmed, jobs: jobs ?? "", processes: procs) { return hit }
        throw GestureHubError("No running app or process matches: \(trimmed)")
    }

    /// The process that a text names. An exact app or name goes before a part of one, so `com.example.app` is not
    /// `com.example.app2` or an extension of the app. `jobs` is the output of `launchctl list`: PID, status, label.
    static func match(_ trimmed: String, jobs: String, processes procs: [SimulatorProcessEntry]) -> (pid: Int32, name: String)? {
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        let running = jobs.split(separator: "\n").compactMap { line -> (pid: Int32, label: String, line: String)? in
            let columns = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = columns.first, let pid = Int32(first), pid > 1 else { return nil }
            return (pid, columns.last.map(String.init) ?? "", String(line))
        }
        let app = "UIKitApplication:"
        let named = running.first { job in
            guard job.label.hasPrefix(app) else { return same(job.label, trimmed) }
            return same(String(job.label.dropFirst(app.count).prefix { $0 != "[" }), trimmed)
        }
        func result(_ pid: Int32) -> (pid: Int32, name: String) { (pid, procs.first { $0.pid == pid }?.name ?? trimmed) }
        if let named { return result(named.pid) }
        if let exact = procs.first(where: { same($0.name, trimmed) }) { return (exact.pid, exact.name) }
        if let part = running.first(where: { $0.line.localizedCaseInsensitiveContains(trimmed) }) { return result(part.pid) }
        // Last the end of a bundle identifier, and a part of the command line.
        let tail = trimmed.split(separator: ".").last.map(String.init) ?? trimmed
        if let exact = procs.first(where: { same($0.name, tail) }) { return (exact.pid, exact.name) }
        if let sub = procs.first(where: { $0.command.localizedCaseInsensitiveContains(trimmed) || $0.name.localizedCaseInsensitiveContains(tail) }) {
            return (sub.pid, sub.name)
        }
        return nil
    }

    static func executableName(from command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "unknown" }
        // Split before space outside `.app/Contents` or paths. Look for `.app/` first for clean app binary names.
        if let appRange = trimmed.range(of: ".app/") {
            let afterApp = trimmed[appRange.upperBound...]
            let bin = afterApp.split(separator: " ").first ?? afterApp[...]
            return URL(fileURLWithPath: String(bin)).lastPathComponent
        }
        let token = String(trimmed.split(separator: " ").first ?? Substring(trimmed))
        return URL(fileURLWithPath: token).lastPathComponent
    }
}

public enum SimulatorProfileFormat: String, Codable, CaseIterable, Sendable {
    case text
    case speedscope
    case gecko
}

public struct SimulatorProfileHotSymbol: Codable, Equatable, Sendable {
    public var symbol: String
    public var samples: Int
    public var percent: Double
}

public struct SimulatorProfileReport: Codable, Equatable, Sendable {
    public var udid: String
    public var pid: Int32
    public var processName: String
    public var seconds: Int
    public var totalSamples: Int
    public var format: SimulatorProfileFormat
    public var outputPath: String?
    public var hotSymbols: [SimulatorProfileHotSymbol]
    public var renderedOutput: String
}

public enum SimulatorProfiler {
    public struct WeightedStack: Equatable, Sendable {
        public var frames: [String]
        public var weight: Int
        public init(frames: [String], weight: Int) {
            self.frames = frames
            self.weight = weight
        }
    }

    public static func sample(udid: String,
                              target: String,
                              seconds: Int = 5,
                              format: SimulatorProfileFormat = .speedscope,
                              outputURL: URL? = nil) throws -> SimulatorProfileReport {
        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        let limits = SimulatorDefault.profileSeconds
        let clampedSecs = min(max(seconds, limits.lowerBound), limits.upperBound)
        let resolved = try SimulatorProcessInspector.resolveTargetPID(udid: udid, target: target)
        let tempRaw = FileManager.default.temporaryDirectory
            .appendingPathComponent("gesturehub-sample-\(resolved.pid)-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tempRaw) }

        _ = try Shell.run("/usr/bin/sample", [String(resolved.pid), String(clampedSecs), "1", "-mayDie", "-file", tempRaw.path])
        let rawText = (try? String(contentsOf: tempRaw, encoding: .utf8)) ?? ""
        let parsed = parseSampleCallGraph(rawText)
        let totalSamples = max(1, parsed.reduce(0) { $0 + $1.weight })

        var leafCounts: [String: Int] = [:]
        for s in parsed {
            if let leaf = s.frames.last {
                leafCounts[leaf, default: 0] += s.weight
            }
        }
        let hot = leafCounts
            .sorted { $0.value > $1.value }
            .prefix(12)
            .map { SimulatorProfileHotSymbol(
                symbol: $0.key,
                samples: $0.value,
                percent: (Double($0.value) / Double(totalSamples) * 1000.0).rounded() / 10.0
            ) }

        let rendered: String
        switch format {
        case .text:
            rendered = formatTextSummary(processName: resolved.name, pid: resolved.pid, seconds: clampedSecs,
                                         totalSamples: totalSamples, hot: hot, rawText: rawText)
        case .speedscope:
            let data = try encodeSpeedscopeJSON(processName: resolved.name, stacks: parsed, intervalMs: 1.0)
            rendered = String(decoding: data, as: UTF8.self)
        case .gecko:
            let data = try encodeGeckoJSON(processName: resolved.name, pid: resolved.pid, stacks: parsed, intervalMs: 1.0)
            rendered = String(decoding: data, as: UTF8.self)
        }

        var savedPath: String?
        if let outputURL {
            try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(rendered.utf8).write(to: outputURL, options: .atomic)
            savedPath = outputURL.path
        }

        return SimulatorProfileReport(
            udid: udid,
            pid: resolved.pid,
            processName: resolved.name,
            seconds: clampedSecs,
            totalSamples: totalSamples,
            format: format,
            outputPath: savedPath,
            hotSymbols: hot,
            renderedOutput: savedPath != nil && format != .text
                ? formatTextSummary(processName: resolved.name, pid: resolved.pid, seconds: clampedSecs,
                                    totalSamples: totalSamples, hot: hot, rawText: "")
                : rendered
        )
    }

    /// Parses `/usr/bin/sample` indented `Call graph:` output into leaf-weighted call stacks.
    public static func parseSampleCallGraph(_ rawText: String) -> [WeightedStack] {
        let lines = rawText.split(separator: "\n", omittingEmptySubsequences: false)
        var inGraph = false
        struct Node {
            var depth: Int
            var symbol: String
            var count: Int
            var childrenSum: Int = 0
            var path: [String]
        }
        var stack: [Node] = []
        var finalized: [WeightedStack] = []

        func flushNode(_ node: Node) {
            let selfWeight = max(0, node.count - node.childrenSum)
            if selfWeight > 0 && !node.path.isEmpty {
                finalized.append(WeightedStack(frames: node.path, weight: selfWeight))
            }
        }

        for rawLine in lines {
            let line = String(rawLine)
            if !inGraph {
                if line.hasPrefix("Call graph:") { inGraph = true }
                continue
            }
            if line.hasPrefix("Total number in stack") || line.hasPrefix("Sort by top of stack") || line.hasPrefix("Binary Images:") {
                break
            }
            guard let parsed = parseCallGraphLine(line) else { continue }
            while let last = stack.last, last.depth >= parsed.depth {
                let popped = stack.removeLast()
                flushNode(popped)
            }
            if !stack.isEmpty {
                stack[stack.count - 1].childrenSum += parsed.count
            }
            let nextPath: [String]
            if parsed.isThreadHeader {
                nextPath = [parsed.symbol]
            } else if let parent = stack.last {
                nextPath = parent.path + [parsed.symbol]
            } else {
                nextPath = [parsed.symbol]
            }
            stack.append(Node(depth: parsed.depth, symbol: parsed.symbol, count: parsed.count, path: nextPath))
        }
        while let popped = stack.popLast() {
            flushNode(popped)
        }
        return finalized
    }

    private static func parseCallGraphLine(_ line: String) -> (depth: Int, count: Int, symbol: String, isThreadHeader: Bool)? {
        // Sample lines look like:
        // "    2410 Thread_12345   DispatchQueue_1: com.apple.main-thread  (serial)"
        // "    + 2410 start  (in dyld) + 2840  [0x102345]"
        // "    +   1820 UIApplicationMain  (in UIKitCore) + 340  [0x19a000]"
        var idx = line.startIndex
        var depth = 0
        while idx < line.endIndex {
            let ch = line[idx]
            if ch == " " || ch == "+" || ch == "!" || ch == ":" || ch == "|" {
                depth += 1
                idx = line.index(after: idx)
            } else {
                break
            }
        }
        guard depth > 0, idx < line.endIndex else { return nil }
        let numStart = idx
        while idx < line.endIndex && line[idx].isNumber {
            idx = line.index(after: idx)
        }
        guard numStart < idx, let count = Int(line[numStart..<idx]), count > 0 else { return nil }
        guard idx < line.endIndex && line[idx] == " " else { return nil }
        let rest = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }

        let isThread = rest.hasPrefix("Thread_")
        // Trim raw hex addresses `[0x...]` at the tail for clean flamegraph grouping.
        var clean = rest
        if let bracket = clean.range(of: "  [0x", options: .backwards) {
            clean = String(clean[..<bracket.lowerBound])
        }
        if let plusOffset = clean.range(of: " + ", options: .backwards) {
            let tail = clean[plusOffset.upperBound...]
            if tail.allSatisfy({ $0.isNumber }) {
                clean = String(clean[..<plusOffset.lowerBound])
            }
        }
        return (depth, count, clean.trimmingCharacters(in: .whitespaces), isThread)
    }

    public static func encodeSpeedscopeJSON(processName: String,
                                            stacks: [WeightedStack],
                                            intervalMs: Double = 1.0) throws -> Data {
        var frameIndexByName: [String: Int] = [:]
        var framesList: [[String: Any]] = []
        var samplesList: [[Int]] = []
        var weightsList: [Double] = []

        for st in stacks where st.weight > 0 && !st.frames.isEmpty {
            var indices: [Int] = []
            indices.reserveCapacity(st.frames.count)
            for name in st.frames {
                if let existing = frameIndexByName[name] {
                    indices.append(existing)
                } else {
                    let next = framesList.count
                    frameIndexByName[name] = next
                    framesList.append(["name": name])
                    indices.append(next)
                }
            }
            samplesList.append(indices)
            weightsList.append(Double(st.weight) * intervalMs)
        }

        let endVal = weightsList.reduce(0, +)
        let doc: [String: Any] = [
            "$schema": "https://www.speedscope.app/file-format-schema.json",
            "exporter": "GestureHub SimulatorProfiler",
            "name": "\(processName) CPU Profile",
            "activeProfileIndex": 0,
            "shared": [
                "frames": framesList
            ],
            "profiles": [
                [
                    "type": "sampled",
                    "name": processName,
                    "unit": "milliseconds",
                    "startValue": 0,
                    "endValue": max(intervalMs, endVal),
                    "samples": samplesList,
                    "weights": weightsList
                ]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    public static func encodeGeckoJSON(processName: String,
                                       pid: Int32,
                                       stacks: [WeightedStack],
                                       intervalMs: Double = 1.0) throws -> Data {
        var stringTable: [String] = []
        var stringIndex: [String: Int] = [:]
        func intern(_ s: String) -> Int {
            if let idx = stringIndex[s] { return idx }
            let idx = stringTable.count
            stringIndex[s] = idx
            stringTable.append(s)
            return idx
        }

        var funcNameIdx: [Int] = []
        var frameFuncIdx: [Int] = []
        var frameBySymbol: [String: Int] = [:]
        func frameFor(_ sym: String) -> Int {
            if let f = frameBySymbol[sym] { return f }
            let sIdx = intern(sym)
            let fnIdx = funcNameIdx.count
            funcNameIdx.append(sIdx)
            let frIdx = frameFuncIdx.count
            frameFuncIdx.append(fnIdx)
            frameBySymbol[sym] = frIdx
            return frIdx
        }

        var stackPrefix: [Any] = []
        var stackFrame: [Int] = []
        var stackMap: [String: Int] = [:]

        func stackIndex(for frames: [String]) -> Int {
            var prefix: Int?
            var key = ""
            for sym in frames {
                let fIdx = frameFor(sym)
                key += "/\(fIdx)"
                if let hit = stackMap[key] {
                    prefix = hit
                } else {
                    let sIdx = stackFrame.count
                    stackPrefix.append(prefix as Any? ?? NSNull())
                    stackFrame.append(fIdx)
                    stackMap[key] = sIdx
                    prefix = sIdx
                }
            }
            return prefix ?? 0
        }

        var sampleStacks: [Int] = []
        var sampleTimes: [Double] = []
        var t = 0.0
        for st in stacks where st.weight > 0 && !st.frames.isEmpty {
            let sIdx = stackIndex(for: st.frames)
            for _ in 0..<st.weight {
                sampleStacks.append(sIdx)
                sampleTimes.append(t)
                t += intervalMs
            }
        }

        let doc: [String: Any] = [
            "meta": [
                "version": 24,
                "preprocessedProfileVersion": 48,
                "interval": intervalMs,
                "startTime": Date().timeIntervalSince1970 * 1000.0,
                "product": processName
            ],
            "threads": [
                [
                    "name": processName,
                    "pid": Int(pid),
                    "tid": Int(pid),
                    "stringArray": stringTable,
                    "funcTable": ["name": funcNameIdx, "length": funcNameIdx.count],
                    "frameTable": ["func": frameFuncIdx, "length": frameFuncIdx.count],
                    "stackTable": ["prefix": stackPrefix, "frame": stackFrame, "length": stackFrame.count],
                    "samples": ["stack": sampleStacks, "time": sampleTimes, "length": sampleStacks.count]
                ]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func formatTextSummary(processName: String, pid: Int32, seconds: Int,
                                          totalSamples: Int, hot: [SimulatorProfileHotSymbol], rawText: String) -> String {
        var lines: [String] = [
            "▸ CPU 샘플링 프로파일: \(processName) (PID \(pid)) · \(seconds)초 · 총 \(totalSamples) 샘플"
        ]
        if hot.isEmpty {
            lines.append("  (활성 호출 스택 샘플 없음 — 유휴 상태)")
        } else {
            lines.append("  상위 핫 심볼 (Leaf Samples):")
            for item in hot {
                lines.append(String(format: "    %5.1f%%  (%4d)  %@", item.percent, item.samples, item.symbol))
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 3. Proxy-Free In-Process Network Capture & HTTP / Failure Mocker (`net`)

public struct SimulatorNetworkMockRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var url: String
    public var status: Int
    public var body: String?
    public var latencyMs: Int?
    /// Optional simulated transport failure: `timeout`, `offline`, `dns`, `reset`, `tls`, `refused`.
    public var fail: String?
    public var createdAt: Date

    public init(id: String = String(UUID().uuidString.prefix(8)).lowercased(),
                url: String, status: Int = 200, body: String? = nil,
                latencyMs: Int? = nil, fail: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.url = url
        self.status = status
        self.body = body
        self.latencyMs = latencyMs
        self.fail = fail
        self.createdAt = createdAt
    }
}

public struct SimulatorNetworkEvent: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(ts)-\(method)-\(url)" }
    public var ts: Double
    public var bundleID: String
    public var method: String
    public var url: String
    public var status: Int
    public var mocked: Bool
    public var fail: String?
    public var error: String?
    public var durationMs: Double
    public var bytes: Int
}

public final class SimulatorNetworkManager: @unchecked Sendable {
    public static let shared = SimulatorNetworkManager()

    private let lock = NSLock()
    private init() {}

    public func directory(for udid: String) -> URL {
        let dir = URL(fileURLWithPath: "/tmp/gesturehub-net", isDirectory: true)
            .appendingPathComponent(udid.uppercased(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func findInterceptorDylib() -> URL? {
        try? SimHelperBuilder.resolveNetInterceptorDylib()
    }

    public func capturedBundles(udid: String) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let url = directory(for: udid).appendingPathComponent("captured_bundles.json")
        guard let data = try? Data(contentsOf: url),
              let arr = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(arr)
    }

    @discardableResult
    public func setCapture(udid: String, bundleID: String, enabled: Bool, relaunch: Bool = false,
                           cancel: CancellationFlag? = nil) throws -> String {
        try cancel?.check()
        let match = try SimulatorHub().devices().first { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }
        try Self.requireIOS(DeviceFamily(productFamily: match?.productFamily ?? ""))
        return try setCapture(udid: udid, bundleID: bundleID, enabled: enabled, relaunch: relaunch, tools: DeviceTools(cancel: cancel))
    }

    private static func requireIOS(_ family: DeviceFamily) throws {
        guard family == .phone || family == .pad else {
            throw GestureHubError("Network capture requires an iOS simulator. Device family: \(family.rawValue)")
        }
    }

    /// Relaunches through the controller, which refuses it after `closeInput()`.
    @discardableResult
    public func setCapture(controller: DeviceController, bundleID: String, enabled: Bool, relaunch: Bool = false,
                           cancel: CancellationFlag? = nil) throws -> String {
        try cancel?.check()
        try controller.requireOpenInput()
        try Self.requireIOS(controller.family)
        return try setCapture(udid: controller.udid, bundleID: bundleID, enabled: enabled, relaunch: relaunch,
                       tools: DeviceTools(controller, cancel: cancel))
    }

    func setCapture(udid: String, bundleID: String, enabled: Bool, relaunch: Bool, tools: DeviceTools) throws -> String {
        try tools.check()
        if LeaseStore.shared.isProtected(udid) {
            throw GestureHubError("Cannot set network capture on a protected device: \(udid)")
        }
        let netDir = directory(for: udid)
        try lock.withLock {
            let bundlesURL = netDir.appendingPathComponent("captured_bundles.json")
            var current = FileManager.default.fileExists(atPath: bundlesURL.path)
                ? try JSONDecoder().decode([String].self, from: Data(contentsOf: bundlesURL)) : []
            if enabled {
                if !current.contains(bundleID) { current.append(bundleID) }
            } else {
                current.removeAll { $0 == bundleID }
            }
            try tools.check()
            try JSONEncoder().encode(current).write(to: bundlesURL, options: .atomic)
        }

        if relaunch {
            var applied = ["capture setting \(bundleID)=\(enabled)"]
            do {
                try tools.thaw(udid: udid)
                if (try? tools.run("/usr/bin/xcrun", ["simctl", "terminate", udid, bundleID])) != nil {
                    applied.append("terminated \(bundleID)")
                }
                try tools.check()
                if enabled {
                    let dylib = try SimHelperBuilder.resolveNetInterceptorDylib()
                    try tools.check()
                    try launchWithEnv(udid: udid, bundleID: bundleID, env: [
                        "SIMCTL_CHILD_DYLD_INSERT_LIBRARIES": dylib.path,
                        "SIMCTL_CHILD_GESTUREHUB_NET_DIR": netDir.path,
                        "SIMCTL_CHILD_GESTUREHUB_BUNDLE_ID": bundleID,
                        "SIMCTL_CHILD_CFNETWORK_DIAGNOSTICS": "1"
                    ], start: tools.start)
                    return "네트워크 인프로세스 캡처 활성화 및 앱 재실행 완료: \(bundleID)"
                }
                _ = try tools.run("/usr/bin/xcrun", ["simctl", "launch", udid, bundleID])
                return "네트워크 캡처 해제 및 앱 재실행 완료: \(bundleID)"
            } catch { throw PartialChange(applied: applied, cause: error) }
        }
        return enabled
            ? "아직 캡처하지 않습니다: \(bundleID). --relaunch로 앱을 다시 실행해야 캡처가 시작됩니다"
            : "다음 실행부터 캡처하지 않습니다: \(bundleID). 이미 캡처 중인 앱은 종료될 때까지 계속 기록합니다. "
                + "지금 멈추려면 --relaunch로 앱을 다시 실행하세요"
    }

    private func launchWithEnv(udid: String, bundleID: String, env extra: [String: String], start: (Process) throws -> Void) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        proc.arguments = ["simctl", "launch", udid, bundleID]
        var env = ProcessInfo.processInfo.environment
        for (k, v) in extra { env[k] = v }
        proc.environment = env
        let out = Pipe(), err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        try start(proc)
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw GestureHubError("Could not launch \(bundleID): \(msg.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    public func listMocks(udid: String) -> [SimulatorNetworkMockRule] {
        lock.lock()
        defer { lock.unlock() }
        return loadMocksUnlocked(udid: udid)
    }

    @discardableResult
    public func addMock(udid: String, url: String, status: Int? = nil, body: String? = nil,
                        latencyMs: Int? = nil, fail: String? = nil) throws -> SimulatorNetworkMockRule {
        // The interceptor multiplies latencyMs by NSEC_PER_MSEC for dispatch_after.
        if let latencyMs { try SimulatorDefault.checkInputDuration(Double(latencyMs) / 1_000) }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GestureHubError("The URL pattern of the mock is empty") }
        if let fail {
            let allowed = SimulatorDefault.mockFailures
            guard allowed.contains(fail) else {
                throw GestureHubError("Unknown kind of network failure: \(fail) (\(allowed.joined(separator: "|")))")
            }
        }
        let limits = SimulatorDefault.mockStatus
        let code = min(max(status ?? SimulatorDefault.mockSuccess, limits.lowerBound), limits.upperBound)
        let rule = SimulatorNetworkMockRule(url: trimmed, status: code, body: body, latencyMs: latencyMs, fail: fail)
        try lock.withLock {
            var rules = loadMocksUnlocked(udid: udid)
            rules.removeAll { $0.url == trimmed }
            rules.append(rule)
            try saveMocksUnlocked(udid: udid, rules: rules)
        }
        return rule
    }

    public func removeMock(udid: String, idOrURL: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var rules = loadMocksUnlocked(udid: udid)
        rules.removeAll { $0.id == idOrURL || $0.url == idOrURL }
        try saveMocksUnlocked(udid: udid, rules: rules)
    }

    public func clearMocks(udid: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try saveMocksUnlocked(udid: udid, rules: [])
    }

    public func clearLogs(udid: String) {
        let logURL = directory(for: udid).appendingPathComponent("requests.jsonl")
        try? FileManager.default.removeItem(at: logURL)
    }

    public func logs(udid: String, bundleID: String? = nil, filter: String? = nil, limit: Int = SimulatorDefault.networkEvents) -> [SimulatorNetworkEvent] {
        let logURL = directory(for: udid).appendingPathComponent("requests.jsonl")
        var events: [SimulatorNetworkEvent] = []
        if let text = try? String(contentsOf: logURL, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                guard let data = line.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
                let ev = SimulatorNetworkEvent(
                    ts: (obj["ts"] as? NSNumber)?.doubleValue ?? 0,
                    bundleID: obj["bundleID"] as? String ?? "",
                    method: obj["method"] as? String ?? "GET",
                    url: obj["url"] as? String ?? "",
                    status: (obj["status"] as? NSNumber)?.intValue ?? 0,
                    mocked: (obj["mocked"] as? NSNumber)?.boolValue ?? false,
                    fail: obj["fail"] as? String,
                    error: obj["error"] as? String,
                    durationMs: (obj["durationMs"] as? NSNumber)?.doubleValue ?? 0,
                    bytes: (obj["bytes"] as? NSNumber)?.intValue ?? 0
                )
                if let bundleID, !bundleID.isEmpty,
                   ev.bundleID.caseInsensitiveCompare(bundleID) != .orderedSame {
                    continue
                }
                if let filter, !filter.isEmpty,
                   ev.url.range(of: filter, options: .caseInsensitive) == nil,
                   ev.method.range(of: filter, options: .caseInsensitive) == nil {
                    continue
                }
                events.append(ev)
            }
        }
        if events.count > limit {
            events = Array(events.suffix(limit))
        }
        return events
    }

    /// Whether an app that was started for capture runs now. Mocks reach only such an app.
    package func capturedAppRuns(controller: DeviceController) -> Bool {
        let bundles = capturedBundles(udid: controller.udid)
        guard !bundles.isEmpty,
              let jobs = try? controller.command(["simctl", "spawn", controller.udid, "launchctl", "list"]) else { return false }
        return jobs.split(separator: "\n").contains { job in
            // PID, last status, label. A job that does not run has "-" for its PID.
            job.first?.isNumber == true && bundles.contains { job.contains("UIKitApplication:\($0)[") }
        }
    }

    private func loadMocksUnlocked(udid: String) -> [SimulatorNetworkMockRule] {
        let url = directory(for: udid).appendingPathComponent("mocks.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([SimulatorNetworkMockRule].self, from: data)) ?? []
    }

    private func saveMocksUnlocked(udid: String, rules: [SimulatorNetworkMockRule]) throws {
        let url = directory(for: udid).appendingPathComponent("mocks.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(rules)
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - 4. Instant APFS Copy-on-Write Saved Device State Snapshots (`saved`)

public struct SimulatorSavedState: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var sourceUDID: String
    public var sourceDeviceName: String
    public var deviceTypeIdentifier: String
    public var runtimeIdentifier: String
    public var createdAt: Date
    public var sizeMB: Double?
}

public enum SimulatorSavedStates {
    public static var rootDirectory: URL {
        let dir = EngineEnvironment.shared.stateDirectory.appendingPathComponent("saved_states", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func simulatorDeviceDirectory(udid: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(udid.uppercased())", isDirectory: true)
    }

    package static func incomplete(in base: URL = rootDirectory, devices: URL? = nil) -> [String] {
        var names = SnapshotCommit.inactive(in: base)
        if let devices {
            let entries = (try? FileManager.default.contentsOfDirectory(at: devices, includingPropertiesForKeys: nil)) ?? []
            for folder in entries where UUID(uuidString: folder.lastPathComponent) != nil {
                guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { continue }
                names += SnapshotCommit.inactive(in: folder).map { folder.lastPathComponent + "/" + $0 }
            }
        }
        return names.sorted()
    }

    package static func listing(includeSizes: Bool = true) -> (states: [SimulatorSavedState], incomplete: [String]) {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        let fixture = env["GESTUREHUB_TEST_INVENTORY"] != nil || env["GESTUREHUB_3C_FIXTURE"] != nil
        let devices = fixture ? nil : simulatorDeviceDirectory(udid: "U").deletingLastPathComponent()
        #else
        let devices = simulatorDeviceDirectory(udid: "U").deletingLastPathComponent()
        #endif
        return (list(includeSizes: includeSizes), incomplete(devices: devices))
    }

    public static func list(includeSizes: Bool = false, baseDirectory: URL = rootDirectory) -> [SimulatorSavedState] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var out: [SimulatorSavedState] = []
        for dir in items where !dir.lastPathComponent.hasPrefix(SnapshotCommit.prefix) {
            guard fm.fileExists(atPath: dir.appendingPathComponent("data").path) else { continue }
            let metaURL = dir.appendingPathComponent("metadata.json")
            guard let data = try? Data(contentsOf: metaURL),
                  var meta = try? decoder.decode(SimulatorSavedState.self, from: data) else { continue }
            if includeSizes {
                meta.sizeMB = directorySizeMB(dir.appendingPathComponent("data"))
            }
            out.append(meta)
        }
        return out.sorted { $0.createdAt > $1.createdAt }
    }

    public static func save(udid: String,
                            name: String,
                            replace: Bool = false,
                            hub: SimulatorHub,
                            baseDirectory: URL = rootDirectory, store: LeaseStore = .shared,
                            token: String? = nil, beforeShutdown: (String) -> Void = { _ in },
                            cancel: CancellationFlag? = nil, checkBoot: () throws -> Void = {}) throws -> SimulatorSavedState {
        try cancel?.check()
        if store.isProtected(udid) {
            throw GestureHubError("Cannot shut down a protected device to save its state: \(udid)")
        }
        let safeName = try checkedName(name)
        guard let dev = hub.devices().first(where: { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }) else {
            throw GestureHubError("Simulator not found: \(udid)")
        }

        try store.checkReadable()
        let lease = store.lease(for: dev.udid)
        guard let held = token ?? (lease?.kind == .human ? lease?.token : nil) else {
            throw GestureHubError("The simulator lease is no longer held.")
        }
        return try save(dev, named: safeName, in: baseDirectory, replace: replace,
                        source: simulatorDeviceDirectory(udid: dev.udid).appendingPathComponent("data", isDirectory: true),
                        store: store, token: held, devices: { hub.devices() }, beforeShutdown: beforeShutdown,
                        cancel: cancel, checkBoot: checkBoot, shutdown: SimulatorLifecycle.shutdown,
                        boot: { try DevicePool.boot(udid: $0, cancel: cancel) })
    }

    static func save(_ dev: GHSimDeviceInfo, named safeName: String, in baseDirectory: URL, replace: Bool,
                     source srcData: URL, store: LeaseStore, token: String, devices: () -> [GHSimDeviceInfo],
                     beforeShutdown: (String) -> Void = { _ in }, afterCopy: () throws -> Void = {},
                     cancel: CancellationFlag?, checkBoot: () throws -> Void,
                     shutdown: (String) throws -> Void, boot: (String) throws -> Void) throws -> SimulatorSavedState {
        let destDir = try directory(safeName, in: baseDirectory)
        let fm = FileManager.default
        guard fm.fileExists(atPath: srcData.path), try srcData.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw GestureHubError("Missing or symbolic data folder at \(srcData.path).")
        }
        let wasOn = dev.stateName != "Shutdown"
        if wasOn { try checkBoot() }
        guard !fm.fileExists(atPath: destDir.path) || replace else {
            throw GestureHubError("A saved copy named \(safeName) already exists. Choose another name or explicitly allow replacement.")
        }
        try SnapshotCommit.preflight(destDir, replace: replace)
        let record = SimulatorSavedState(name: safeName, sourceUDID: dev.udid, sourceDeviceName: dev.name,
                                         deviceTypeIdentifier: dev.deviceTypeIdentifier, runtimeIdentifier: dev.runtimeIdentifier,
                                         createdAt: Date(), sizeMB: nil)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let metadata = try encoder.encode(record)
        try cancel?.check()
        try store.authorize(.command, udid: dev.udid, intent: .operate, token: token)
        if wasOn {
            beforeShutdown(dev.udid)
            try shutdown(dev.udid)
        }
        try SnapshotCommit.publish(dev.udid, token: token, store: store, devices: devices, source: srcData,
                                   destination: destDir, metadata: metadata, replace: replace, cancel: cancel,
                                   afterCopy: afterCopy, restart: {
            if wasOn {
                try cancel?.check()
                try boot(dev.udid)
            }
        })
        return record
    }

    /// Restores a saved APFS snapshot either onto an existing device (matched by UDID or name when `replace` is true)
    /// or into a freshly created simulator device named `targetDeviceNameOrUDID`. Returns target UDID.
    @discardableResult
    public static func restore(name: String,
                               targetDeviceNameOrUDID: String, token: String? = nil,
                               replace: Bool = false,
                               bootAfter: Bool = false,
                               hub: SimulatorHub,
                               baseDirectory: URL = rootDirectory) throws -> String {
        try restoreChecked(name: name, destination: targetDeviceNameOrUDID, replace: replace, bootAfter: bootAfter,
                           hub: hub, baseDirectory: baseDirectory, caller: .command, token: token)
    }

    package static func restoreChecked(name: String, destination: String?, replace: Bool, bootAfter: Bool,
                                       hub: SimulatorHub, baseDirectory: URL = rootDirectory, store: LeaseStore = .shared,
                                       caller: SimulatorCaller, force: Bool = false, token: String? = nil, wait: Double = 0, strict: Bool = false,
                                       owner: String? = nil, beforeRestore: (String) -> Void = { _ in }, cancel: CancellationFlag? = nil,
                                       checkBoot: () throws -> Void = {}) throws -> String {
        try restoreChecked(name: name, destination: destination, replace: replace, bootAfter: bootAfter,
                           baseDirectory: baseDirectory, store: store, caller: caller, force: force, token: token,
                           wait: wait, strict: strict, owner: owner, beforeRestore: beforeRestore, cancel: cancel,
                           checkBoot: checkBoot, devices: { hub.devices() },
                           create: { name, meta in
                               try Shell.run("/usr/bin/xcrun", [
                                   "simctl", "create", name, meta.deviceTypeIdentifier, meta.runtimeIdentifier
                               ]).trimmingCharacters(in: .whitespacesAndNewlines)
                           }, data: { simulatorDeviceDirectory(udid: $0).appendingPathComponent("data", isDirectory: true) },
                           shutdown: SimulatorLifecycle.shutdown, boot: { try DevicePool.boot(udid: $0, cancel: cancel) })
    }

    static func restoreChecked(name: String, destination: String?, replace: Bool, bootAfter: Bool,
                               baseDirectory: URL, store: LeaseStore, caller: SimulatorCaller, force: Bool = false,
                               token: String? = nil, wait: Double = 0, strict: Bool = false, owner: String? = nil,
                               beforeRestore: (String) -> Void = { _ in }, cancel: CancellationFlag? = nil,
                               checkBoot: () throws -> Void = {}, afterCopy: () throws -> Void = {}, devices: () -> [GHSimDeviceInfo],
                               create: (String, SimulatorSavedState) throws -> String, data: (String) -> URL,
                               shutdown: (String) throws -> Void, boot: (String) throws -> Void) throws -> String {
        let safeName = try checkedName(name, strict: strict)
        let srcDir = try directory(safeName, in: baseDirectory)
        let srcData = srcDir.appendingPathComponent("data", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: srcData.path), (try? srcData.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else {
            throw GestureHubError("No saved copy named \(safeName).")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let meta = try decoder.decode(SimulatorSavedState.self, from: Data(contentsOf: srcDir.appendingPathComponent("metadata.json")))
        let existing = try destinationDevice(destination, in: devices(), meta: meta, replace: replace, strict: strict, caller: caller)
        try cancel?.check()
        if bootAfter { try checkBoot() }
        let id: String
        if let existing {
            id = existing.udid
        } else {
            id = try create(destination ?? "\(safeName)-restored", meta)
            guard UUID(uuidString: id) != nil else { throw GestureHubError("Could not identify the new simulator.") }
        }
        var grant: String?
        do {
            return try store.withAccess(caller, devices: [id], token: existing == nil ? nil : token, force: existing != nil && force,
                                        wait: wait, owner: owner, purpose: "saved restore", cancel: cancel,
                                        granted: { grant = $0.first?.token }) { _ in
                guard let grant else { throw GestureHubError("Missing restore lease.") }
                let live = try SnapshotCommit.waitForDevice(id, shutdown: false, cancel: cancel, devices: devices)
                func validateSource() throws {
                    let source = try directory(safeName, in: baseDirectory)
                    let current = try decoder.decode(SimulatorSavedState.self, from: Data(contentsOf: source.appendingPathComponent("metadata.json")))
                    guard current == meta, (try srcData.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true else {
                        throw GestureHubError("The saved copy \(safeName) changed during restore. Try again.")
                    }
                    _ = try destinationDevice(id, in: [live], meta: current, replace: true, strict: true)
                }
                try validateSource()
                let destination = data(id)
                try SnapshotCommit.preflight(destination, replace: true)
                try store.authorize(.command, udid: id, intent: .operate, token: grant)
                beforeRestore(id)
                if live.stateName != "Shutdown" { try shutdown(id) }
                try SnapshotCommit.publish(id, token: grant, store: store, devices: devices, source: srcData,
                                           destination: destination, replace: true, cancel: cancel, validate: validateSource,
                                           afterCopy: afterCopy, restart: {
                    if bootAfter { try boot(id) }
                })
                return id
            }
        } catch {
            if existing != nil { throw error }
            throw GestureHubError("Created simulator \(id). Restore failed: \(error.localizedDescription) The new simulator \(id) remains. Retry the restore onto it and allow replacement (overwrite or --replace).")
        }
    }

    static func destinationDevice(_ target: String?, in devices: [GHSimDeviceInfo], meta: SimulatorSavedState,
                                  replace: Bool, strict: Bool, caller: SimulatorCaller = .command) throws -> GHSimDeviceInfo? {
        guard let target else { return nil }
        guard !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw GestureHubError("Empty destination.") }
        if !strict && UUID(uuidString: target) == nil &&
            !devices.contains(where: { $0.udid.caseInsensitiveCompare(target) == .orderedSame || $0.name.caseInsensitiveCompare(target) == .orderedSame }) {
            return nil
        }
        let device = try resolveSimulator(target, in: devices, changing: true, caller: caller)
        if strict && device.udid.caseInsensitiveCompare(target) != .orderedSame { throw GestureHubError("Give an existing simulator UDID.") }
        guard replace else { throw GestureHubError("The destination exists. Choose another name or explicitly allow replacement.") }
        guard device.deviceTypeIdentifier == meta.deviceTypeIdentifier, device.runtimeIdentifier == meta.runtimeIdentifier else {
            throw GestureHubError("Restore requires the saved model \(meta.deviceTypeIdentifier) and runtime \(meta.runtimeIdentifier).")
        }
        return device
    }

    private static func directory(_ name: String, in base: URL) throws -> URL {
        let dir = base.appendingPathComponent(name, isDirectory: true)
        guard (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else {
            throw GestureHubError("A saved copy cannot be a symbolic link.")
        }
        return dir
    }

    package static func checkedName(_ raw: String, strict: Bool = false) throws -> String {
        let value = sanitizeName(raw)
        guard !["", ".", ".."].contains(value), !strict || raw == value else {
            throw GestureHubError("Use a snapshot name with letters, digits, dot, underscore or hyphen, excluding . and ..")
        }
        return value
    }

    /// The name on disk of the copy that `save` would replace, or nil when the name is free.
    /// Different names can share one copy: "a b" is kept as "a_b".
    package static func existingCopy(for raw: String, baseDirectory: URL = rootDirectory) throws -> String? {
        let name = try checkedName(raw)
        return FileManager.default.fileExists(atPath: try directory(name, in: baseDirectory).path) ? name : nil
    }

    public static func delete(name: String, baseDirectory: URL = rootDirectory) throws {
        let safeName = try checkedName(name)
        let dir = try directory(safeName, in: baseDirectory)
        guard FileManager.default.fileExists(atPath: dir.path) else {
            throw GestureHubError("No saved state to delete: \(safeName)")
        }
        try SnapshotCommit.delete(dir)
    }

    static func sanitizeName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let scalars = raw.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map {
            allowed.contains($0) ? Character($0) : "_"
        }
        return String(scalars)
    }

    private static func directorySizeMB(_ url: URL) -> Double {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        var bytes: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let sz = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                bytes += Int64(sz)
            }
        }
        return (Double(bytes) / (1024.0 * 1024.0) * 10.0).rounded() / 10.0
    }
}

// MARK: - 5. Warm 0%-CPU Frozen Simulator Pool (`pool up / status / take / release / down`)

public struct WarmPoolDeviceStatus: Codable, Equatable, Sendable {
    public var udid: String
    public var name: String
    public var runtime: String
    public var booted: Bool
    public var frozen: Bool
    public var leasedBy: String?
}

public struct WarmPoolSummary: Codable, Equatable, Sendable {
    public var totalCount: Int
    public var idleWarmCount: Int
    public var leasedCount: Int
    public var devices: [WarmPoolDeviceStatus]
}

public enum WarmPoolManager {
    public static func status(hub: SimulatorHub, store: LeaseStore = .shared) -> WarmPoolSummary {
        let poolRecords = store.poolDevices()
        let byUDID = Dictionary(uniqueKeysWithValues: hub.devices().map { ($0.udid.uppercased(), $0) })
        let leases = Dictionary(store.leases().map { ($0.udid.uppercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let frozen = SimulatorFreezeManager.shared.frozenUDIDs()

        var list: [WarmPoolDeviceStatus] = []
        var idleWarm = 0
        var leased = 0
        for rec in poolRecords {
            let key = rec.udid.uppercased()
            let dev = byUDID[key]
            let isBooted = dev?.isBooted ?? false
            let isFrozen = frozen.contains(key)
            let holder = leases[key]?.owner
            if holder != nil { leased += 1 }
            else if isBooted { idleWarm += 1 }
            list.append(WarmPoolDeviceStatus(
                udid: rec.udid,
                name: dev?.name ?? rec.name,
                runtime: dev?.runtimeName ?? "—",
                booted: isBooted,
                frozen: isFrozen,
                leasedBy: holder
            ))
        }
        return WarmPoolSummary(totalCount: list.count, idleWarmCount: idleWarm, leasedCount: leased, devices: list)
    }

    /// Pre-warms `count` pool devices matching `query`, booting them and freezing idle ones at 0% CPU.
    public static func up(count: Int,
                          query: DeviceQuery = DeviceQuery(family: "iPhone"),
                          owner: String = "warm-pool",
                          freezeIdle: Bool = true,
                          hub: SimulatorHub,
                          store: LeaseStore = .shared, cancel: CancellationFlag? = nil,
                          checkBoot: (String?) throws -> Void = { _ in }) throws -> WarmPoolSummary {
        try store.checkReadable()
        let targetCount = max(1, min(8, count))
        let existingPool = store.poolDevices()
        let allDevices = hub.devices()
        let matching = try query.matching(allDevices)
        let templateModel = matching[0]
        let members = Set(existingPool.map(\.udid))
        var activeUDIDs = matching.filter { members.contains($0.udid.uppercased()) }.map(\.udid)
        try cancel?.check()
        while activeUDIDs.count < targetCount {
            try cancel?.check()
            try checkBoot(nil)
            let idx = activeUDIDs.count + 1
            let basePrefix = EngineEnvironment.shared.poolDevicePrefix
            let warmPrefix = basePrefix == "GestureHub Pool" ? "GestureHub WarmPool" : "\(basePrefix) WarmPool"
            let newName = "\(warmPrefix) \(templateModel.deviceTypeName) #\(idx)"
            let createdUDID = try Shell.run("/usr/bin/xcrun", [
                "simctl", "create", newName, templateModel.deviceTypeIdentifier, templateModel.runtimeIdentifier
            ]).trimmingCharacters(in: .whitespacesAndNewlines)
            try store.registerPool(PoolDevice(udid: createdUDID, name: newName, createdAt: Date(), createdBy: owner))
            activeUDIDs.append(createdUDID)
        }

        for udid in activeUDIDs.prefix(targetCount) {
            if store.isProtected(udid) || store.lease(for: udid) != nil { continue }
            try store.withAccess(.command, devices: [udid], owner: owner, purpose: "pool up", cancel: cancel) { _ in
                if !hub.isBooted(udid: udid) {
                    try checkBoot(udid)
                    try DevicePool.boot(udid: udid, cancel: cancel)
                }
                try cancel?.check()
                if freezeIdle { _ = try? SimulatorFreezeManager.shared.freeze(udid: udid) }
            }
        }
        return status(hub: hub, store: store)
    }

    /// Takes a warm pool simulator, instantly thawing it (<150ms) and returning an active `DeviceLease`.
    public static func take(query: DeviceQuery = DeviceQuery(),
                            owner: String, identity: AgentIdentity = .detectedFromEnvironment(),
                            ttl: TimeInterval = 900,
                            wait: TimeInterval = 30,
                            hub: SimulatorHub,
                            store: LeaseStore = .shared, cancel: CancellationFlag? = nil) throws -> DeviceLease {
        let req = LeaseStore.Request(udid: "", owner: owner, purpose: "warm-pool", kind: .agent,
                                     ttl: ttl, pid: 0, wait: wait,
                                     identity: identity)
        // Prefer pre-warmed pool devices first!
        let poolUDIDs = Set(store.poolDevices().map { $0.udid.uppercased() })
        for dev in hub.devices() where poolUDIDs.contains(dev.udid.uppercased()) && query.matches(dev) {
            if store.lease(for: dev.udid) == nil && !store.isProtected(dev.udid) {
                var direct = req
                direct.udid = dev.udid
                direct.wait = 0
                do {
                    return try DevicePool.acquireDirect(direct, store: store, cancel: cancel) { id in
                        if !dev.isBooted { try DevicePool.boot(udid: id, cancel: cancel) }
                        SimulatorFreezeManager.shared.thawIfNeeded(udid: id)
                    }
                } catch LeaseError.busy { continue }
            }
        }
        let lease = try DevicePool.acquire(hub: hub, store: store, query: query, template: req,
                                           options: .init(boot: true, create: true), cancel: cancel)
        SimulatorFreezeManager.shared.thawIfNeeded(udid: lease.udid)
        return lease
    }

    public static func release(token: String?,
                               udid: String?,
                               force: Bool = false, freezeAfter: Bool = true,
                               store: LeaseStore = .shared) throws -> String? {
        guard token != nil || (udid != nil && force) else {
            throw GestureHubError("Give a lease token, or a simulator with explicit force.")
        }
        let lease: DeviceLease
        if let token {
            guard let current = try store.checkedLease(token: token) else { return nil }
            if let udid, udid.uppercased() != current.udid {
                throw LeaseError.wrongDevice(token: token, leased: current.udid, requested: udid)
            }
            lease = current
        } else if let udid, let current = store.lease(for: udid) {
            lease = current
        } else if let udid, store.poolDevices().contains(where: { $0.udid == udid.uppercased() }) {
            return try store.withAccess(.command, devices: [udid], purpose: "pool release") { _ in
                if freezeAfter { _ = try? SimulatorFreezeManager.shared.freeze(udid: udid) }
                return udid
            }
        } else { return nil }
        // Keep the lease until after the signal. A subsequent borrower must never be frozen by this release.
        if freezeAfter, store.poolDevices().contains(where: { $0.udid == lease.udid }),
           (try? store.authorize(.command, udid: lease.udid, intent: .operate, token: lease.token)) != nil {
            _ = try? SimulatorFreezeManager.shared.freeze(udid: lease.udid)
        }
        return try store.release(token: lease.token)?.udid
    }

    package static func down(deleteDevices: Bool = false, hub: SimulatorHub, store: LeaseStore = .shared,
                             caller: SimulatorCaller = .command, token: String? = nil, inherited: Bool = false, force: Bool = false, owner: String? = nil,
                             cancel: CancellationFlag? = nil,
                             released: (DeviceLease) -> Void = { _ in }) throws -> Int {
        defer { SimulatorTelemetry.shared.invalidate() }
        return try down(devices: hub.devices(), deleteDevices: deleteDevices, store: store, caller: caller, token: token, inherited: inherited,
                        force: force, owner: owner, cancel: cancel, shutdown: SimulatorLifecycle.shutdown,
                        delete: { _ = try Shell.run("/usr/bin/xcrun", ["simctl", "delete", $0]) }, released: released)
    }

    static func down(devices: [GHSimDeviceInfo], deleteDevices: Bool = false, store: LeaseStore, caller: SimulatorCaller,
                     token: String? = nil, inherited: Bool = false, force: Bool = false, owner: String? = nil, cancel: CancellationFlag? = nil,
                     shutdown: (String) throws -> Void, delete: (String) throws -> Void, released: (DeviceLease) -> Void) throws -> Int {
        try store.checkReadable()
        let members = store.poolDevices().filter { !store.isProtected($0.udid) }
        guard !devices.isEmpty || members.isEmpty else { throw GestureHubError("Empty simulator list. Pool registrations kept.") }
        let targets = members.compactMap { member in devices.first { $0.udid.uppercased() == member.udid.uppercased() } }
        let ids = Set(targets.map { $0.udid.uppercased() })
        let selected = inherited ? token.flatMap { store.lease(token: $0) }.flatMap { ids.contains($0.udid) ? $0.token : nil } : token
        var grants = PoolGrants()
        return try store.withAccess(caller, devices: targets.map(\.udid), token: selected, force: force, owner: owner,
                                    purpose: "pool down", cancel: cancel, granted: { grants = PoolGrants($0) }) { held in
            var applied: [String] = [], count = 0
            do {
                for device in targets {
                    let id = device.udid
                    try cancel?.check()
                    guard grants.allows(id, store) else { continue }
                    if device.isBooted {
                        try shutdown(id)
                        applied.append("stopped \(id)")
                    }
                    if deleteDevices {
                        try cancel?.check()
                        guard grants.allows(id, store) else {
                            if device.isBooted { count += 1 }
                            continue
                        }
                        try delete(id)
                        applied.append("deleted \(id)")
                        try store.unregisterPool(udid: id)
                    }
                    if device.isBooted || deleteDevices { count += 1 }
                    if let lease = held.first(where: { $0.udid == id }), let ended = try store.release(token: lease.token) {
                        applied.append("released \(id)")
                        released(ended)
                    }
                }
                if deleteDevices {
                    for member in members where !ids.contains(member.udid.uppercased()) {
                        try cancel?.check()
                        try store.unregisterPool(udid: member.udid)
                        applied.append("unregistered \(member.udid)")
                    }
                }
                return count
            } catch {
                guard !applied.isEmpty else { throw error }
                throw PartialChange(applied: applied, cause: error)
            }
        }
    }
}

// MARK: - 6. Pure-Swift Mach-O `LC_UUID` Incremental App Bundle Cache (`app-cache`)

public struct MachOSliceFingerprint: Codable, Equatable, Sendable {
    public var relativePath: String
    public var uuid: String
}

public struct AppBundleFingerprint: Codable, Equatable, Sendable {
    public var bundleID: String
    public var bundleName: String
    public var appPath: String
    public var slices: [MachOSliceFingerprint]
    public var combinedDigest: String
}

public struct AppCacheDiffReport: Codable, Equatable, Sendable {
    public var udid: String
    public var bundleID: String
    public var hasCachedInstall: Bool
    public var identical: Bool
    public var changedSlices: [String]
}

public enum MachOAppCache {
    static var cacheFileURL: URL {
        let dir = EngineEnvironment.shared.stateDirectory.appendingPathComponent("app_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("fingerprints.json")
    }

    public static func inspect(appURL: URL) throws -> AppBundleFingerprint {
        let resolved = appURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: resolved.path) else {
            throw GestureHubError("App bundle not found: \(resolved.path)")
        }
        let infoURL = resolved.appendingPathComponent("Info.plist")
        var bundleID = resolved.deletingPathExtension().lastPathComponent
        var bundleName = bundleID
        if let plistData = try? Data(contentsOf: infoURL),
           let plist = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any] {
            if let bid = plist["CFBundleIdentifier"] as? String, !bid.isEmpty { bundleID = bid }
            if let bname = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String), !bname.isEmpty {
                bundleName = bname
            }
        }

        var slices: [MachOSliceFingerprint] = []
        if let enumerator = FileManager.default.enumerator(
            at: resolved,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .producesRelativePathURLs]
        ) {
            for case let fileURL as URL in enumerator {
                guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let uuids = extractMachOUUIDs(from: fileURL)
                guard !uuids.isEmpty else { continue }
                for u in uuids.sorted() {
                    slices.append(MachOSliceFingerprint(relativePath: fileURL.relativePath, uuid: u))
                }
            }
        }
        slices.sort { ($0.relativePath, $0.uuid) < ($1.relativePath, $1.uuid) }
        guard !slices.isEmpty else {
            throw GestureHubError("The app bundle has no Mach-O executable or library with an LC_UUID: \(resolved.lastPathComponent)")
        }
        let combined = slices.map { "\($0.relativePath)=\($0.uuid)" }.joined(separator: ";")
        return AppBundleFingerprint(
            bundleID: bundleID,
            bundleName: bundleName,
            appPath: resolved.path,
            slices: slices,
            combinedDigest: String(format: "%016llx", fnv1a64(combined))
        )
    }

    public static func diff(udid: String, appURL: URL) throws -> AppCacheDiffReport {
        let fp = try inspect(appURL: appURL)
        let store = loadStore()
        let key = "\(udid.uppercased())::\(fp.bundleID)"
        guard let cached = store[key] else {
            return AppCacheDiffReport(
                udid: udid,
                bundleID: fp.bundleID,
                hasCachedInstall: false,
                identical: false,
                changedSlices: fp.slices.map(\.relativePath)
            )
        }
        let oldMap = Dictionary(grouping: cached.slices, by: \.relativePath).mapValues { $0.map(\.uuid) }
        let newMap = Dictionary(grouping: fp.slices, by: \.relativePath).mapValues { $0.map(\.uuid) }
        let allPaths = Set(oldMap.keys).union(newMap.keys).sorted()
        let changed = allPaths.filter { oldMap[$0] != newMap[$0] }
        return AppCacheDiffReport(
            udid: udid,
            bundleID: fp.bundleID,
            hasCachedInstall: true,
            identical: changed.isEmpty,
            changedSlices: changed
        )
    }

    public static func installSmart(udid: String,
                                    appURL: URL,
                                    ifChanged: Bool = true,
                                    cancel: CancellationFlag? = nil) throws -> (skipped: Bool, fingerprint: AppBundleFingerprint, elapsedMs: Double) {
        try installSmart(udid: udid, appURL: appURL, ifChanged: ifChanged, tools: DeviceTools(cancel: cancel))
    }

    /// Installs through the controller, so nothing follows its `closeInput()`.
    public static func installSmart(controller: DeviceController, appURL: URL,
                                    ifChanged: Bool = true,
                                    cancel: CancellationFlag? = nil) throws -> (skipped: Bool, fingerprint: AppBundleFingerprint, elapsedMs: Double) {
        try installSmart(udid: controller.udid, appURL: appURL, ifChanged: ifChanged, tools: DeviceTools(controller, cancel: cancel))
    }

    static func installSmart(udid: String, appURL: URL, ifChanged: Bool, tools: DeviceTools,
                             cache: URL = cacheFileURL) throws -> (skipped: Bool, fingerprint: AppBundleFingerprint, elapsedMs: Double) {
        if LeaseStore.shared.isProtected(udid) {
            throw GestureHubError("Cannot install an app on a protected device: \(udid)")
        }
        try tools.check()
        let start = CFAbsoluteTimeGetCurrent()
        let fp = try inspect(appURL: appURL)
        let key = "\(udid.uppercased())::\(fp.bundleID)"
        if ifChanged {
            let store = loadStore(cache)
            if let cached = store[key], cached.slices == fp.slices {
                try tools.check()
                // An install outside this cache or a restore may have replaced the app.
                if let result = try? tools.run("/usr/bin/xcrun", ["simctl", "get_app_container", udid, fp.bundleID]),
                   case let path = result.trimmingCharacters(in: .whitespacesAndNewlines), path.hasPrefix("/"),
                   let installed = try? inspect(appURL: URL(fileURLWithPath: path)), installed.slices == fp.slices {
                    let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                    return (true, fp, ms)
                }
            }
        }
        try tools.thaw(udid: udid)
        _ = try tools.run("/usr/bin/xcrun", ["simctl", "install", udid, appURL.path])
        change(cache) { $0[key] = fp }
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return (false, fp, ms)
    }

    @discardableResult
    public static func clear(udid: String? = nil) -> Int {
        change { store in
            let before = store.count
            if let udid {
                let prefix = udid.uppercased() + "::"
                store = store.filter { !$0.key.hasPrefix(prefix) }
            } else {
                store.removeAll()
            }
            return before - store.count
        }
    }

    /// Reads Mach-O 64-bit (`MH_MAGIC_64`) and Universal (`FAT_MAGIC`) headers directly to extract `LC_UUID` (0x1B).
    public static func extractMachOUUIDs(from fileURL: URL) -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: fileURL) else { return [] }
        defer { try? fh.close() }
        guard let head = try? fh.read(upToCount: 65536), head.count >= 32 else { return [] }

        func readU32LE(_ d: Data, _ off: Int) -> UInt32 {
            guard off + 4 <= d.count else { return 0 }
            return UInt32(d[off]) | (UInt32(d[off + 1]) << 8) | (UInt32(d[off + 2]) << 16) | (UInt32(d[off + 3]) << 24)
        }
        func readU32BE(_ d: Data, _ off: Int) -> UInt32 {
            guard off + 4 <= d.count else { return 0 }
            return (UInt32(d[off]) << 24) | (UInt32(d[off + 1]) << 16) | (UInt32(d[off + 2]) << 8) | UInt32(d[off + 3])
        }
        func parseThinSlice(_ slice: Data) -> String? {
            guard slice.count >= 32 else { return nil }
            let magic = readU32LE(slice, 0)
            let is64: Bool
            if magic == 0xFEEDFACF { is64 = true }
            else if magic == 0xFEEDFACE { is64 = false }
            else { return nil }
            let ncmds = Int(readU32LE(slice, 16))
            var cmdOff = is64 ? 32 : 28
            for _ in 0..<min(ncmds, 512) {
                guard cmdOff + 8 <= slice.count else { break }
                let cmd = readU32LE(slice, cmdOff)
                let cmdsize = Int(readU32LE(slice, cmdOff + 4))
                guard cmdsize >= 8 else { break }
                if cmd == 0x1B, cmdOff + 24 <= slice.count { // LC_UUID
                    let b = Array(slice[(cmdOff + 8)..<(cmdOff + 24)])
                    return String(
                        format: "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
                        b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                        b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]
                    )
                }
                cmdOff += cmdsize
            }
            return nil
        }

        let magicLE = readU32LE(head, 0)
        if magicLE == 0xFEEDFACF || magicLE == 0xFEEDFACE {
            return parseThinSlice(head).map { [$0] } ?? []
        }
        let magicBE = readU32BE(head, 0)
        if magicBE == 0xCAFEBABE { // FAT_MAGIC (big-endian fat_header + fat_arch)
            let narch = Int(readU32BE(head, 4))
            guard narch > 0, narch <= 8 else { return [] }
            var uuids: [String] = []
            for i in 0..<narch {
                let archOff = 8 + i * 20
                let sliceOffset = UInt64(readU32BE(head, archOff + 8))
                guard (try? fh.seek(toOffset: sliceOffset)) != nil,
                      let sliceHead = try? fh.read(upToCount: 32768),
                      let uuid = parseThinSlice(sliceHead) else { continue }
                uuids.append(uuid)
            }
            return uuids
        }
        return []
    }

    private static func fnv1a64(_ s: String) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        for b in s.utf8 {
            h ^= UInt64(b)
            h &*= 1099511628211
        }
        return h
    }

    /// All devices share one file, and the helper of each device is a process of its own. Without the lock an install on one
    /// device removes what another has just recorded.
    private static func change<T>(_ url: URL = cacheFileURL, _ body: (inout [String: AppBundleFingerprint]) -> T) -> T {
        let lock = open(url.path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        defer { if lock >= 0 { close(lock) } }
        while lock >= 0, flock(lock, LOCK_EX) != 0, errno == EINTR {}
        var store = loadStore(url)
        defer { saveStore(store, url) }
        return body(&store)
    }

    private static func loadStore(_ url: URL = cacheFileURL) -> [String: AppBundleFingerprint] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: AppBundleFingerprint].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveStore(_ store: [String: AppBundleFingerprint], _ url: URL = cacheFileURL) {
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - 7. Dual Foldable Posture Screenshot (`screenshot --dual`) & Deterministic Env / Pointer / Compare

public struct DualScreenshotReport: Codable, Equatable, Sendable {
    public var udid: String
    public var foldedPath: String
    public var unfoldedPath: String
    public var elapsedMs: Double
}

public enum FoldableDualScreenshot {
    public static func capture(controller: DeviceController,
                               baseOutputURL: URL,
                               settleSeconds: TimeInterval = 1.2,
                               cancel: CancellationFlag? = nil) throws -> DualScreenshotReport {
        try cancel?.check()
        guard controller.isFoldable else {
            throw GestureHubError("A dual screenshot (--dual) needs a foldable device (iPhone Duo)")
        }
        let start = CFAbsoluteTimeGetCurrent()
        SimulatorFreezeManager.shared.thawIfNeeded(udid: controller.udid)
        let originalHinge = controller.hingePosition
        let dir = baseOutputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = baseOutputURL.pathExtension.isEmpty ? "png" : baseOutputURL.pathExtension
        let stem = baseOutputURL.deletingPathExtension().lastPathComponent
        let foldedURL = dir.appendingPathComponent("\(stem)-folded.\(ext)")
        let unfoldedURL = dir.appendingPathComponent("\(stem)-unfolded.\(ext)")

        // 1) Folded (0 deg -> cover display)
        try controller.setHinge(position: 0.0, duration: 0.35, waitForSensor: true, cancel: cancel)
        GestureRunner.sleep(for: max(SimulatorDefault.leastDualSettle, settleSeconds), cancel: cancel)
        try cancel?.check()
        _ = controller.followLitDisplay()
        try controller.screenshotPNG().write(to: foldedURL, options: .atomic)

        // 2) Unfolded (180 deg -> main inner display)
        try controller.setHinge(position: 1.0, duration: 0.35, waitForSensor: true, cancel: cancel)
        GestureRunner.sleep(for: max(SimulatorDefault.leastDualSettle, settleSeconds), cancel: cancel)
        try cancel?.check()
        _ = controller.followLitDisplay()
        try controller.screenshotPNG().write(to: unfoldedURL, options: .atomic)

        // Restore original posture if it wasn't unfolded
        if let originalHinge, abs(originalHinge - 1.0) > 0.05 {
            try? controller.setHinge(position: originalHinge, duration: 0.25, waitForSensor: false, cancel: cancel)
            _ = controller.followLitDisplay()
        }

        try cancel?.check()
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return DualScreenshotReport(
            udid: controller.udid,
            foldedPath: foldedURL.path,
            unfoldedPath: unfoldedURL.path,
            elapsedMs: ms
        )
    }
}

typealias PartialChange = AppliedChange

public struct ScreenCompareReport: Codable, Equatable, Sendable {
    public var passed: Bool
    public var recordedMissing: Bool
    public var differenceRatio: Double
    public var tolerance: Double
    public var baselinePath: String
    public var diffPath: String?
}

public enum SimulatorDeterministicTools {
    public static func compareScreen(controller: DeviceController,
                                     baselineURL: URL,
                                     tolerance: Double = 0.01,
                                     channelThreshold: Int = 24,
                                     diffOutURL: URL? = nil,
                                     recordMissing: Bool = false) throws -> ScreenCompareReport {
        guard let surface = controller.copySurface(),
              let current = SurfaceImage.cgImage(from: surface) else {
            throw GestureHubError(String(localized: "화면 프레임버퍼를 읽지 못했습니다"))
        }
        let fm = FileManager.default
        if !fm.fileExists(atPath: baselineURL.path) {
            if recordMissing {
                try fm.createDirectory(at: baselineURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try SurfaceImage.png(current).write(to: baselineURL, options: .atomic)
                return ScreenCompareReport(
                    passed: true, recordedMissing: true, differenceRatio: 0,
                    tolerance: tolerance, baselinePath: baselineURL.path, diffPath: nil
                )
            }
            throw GestureHubError("The baseline screenshot does not exist: \(baselineURL.path)")
        }
        guard let baseline = ScreenComparator.load(baselineURL) else {
            throw GestureHubError("Cannot read the baseline screenshot: \(baselineURL.path)")
        }
        let cmp = ScreenComparator.compare(baseline, current, channelThreshold: channelThreshold)
        let passed = cmp.differenceRatio <= max(0, tolerance)
        var savedDiff: String?
        if let diffOutURL, let diffImg = cmp.diffImage {
            try fm.createDirectory(at: diffOutURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try SurfaceImage.png(diffImg).write(to: diffOutURL, options: .atomic)
            savedDiff = diffOutURL.path
        }
        return ScreenCompareReport(
            passed: passed,
            recordedMissing: false,
            differenceRatio: (cmp.differenceRatio * 10000.0).rounded() / 10000.0,
            tolerance: tolerance,
            baselinePath: baselineURL.path,
            diffPath: savedDiff
        )
    }

    public static func applyEnvironment(udid: String,
                                        appearance: String? = nil,
                                        language: String? = nil,
                                        locale: String? = nil,
                                        timezone: String? = nil,
                                        location: (Double, Double)? = nil,
                                        grants: [(service: String, bundleID: String)] = [],
                                        resetKeychain: Bool = false,
                                        restart: Bool = false,
                                        cancel: CancellationFlag? = nil) throws -> [String] {
        try applyEnvironment(udid: udid, appearance: appearance, language: language, locale: locale, timezone: timezone,
                             location: location, grants: grants, resetKeychain: resetKeychain,
                             restart: restart, tools: DeviceTools(cancel: cancel))
    }

    /// Applies through the controller: once it is closed, the next setting is refused.
    public static func applyEnvironment(controller: DeviceController,
                                        appearance: String? = nil,
                                        language: String? = nil,
                                        locale: String? = nil,
                                        timezone: String? = nil,
                                        location: (Double, Double)? = nil,
                                        grants: [(service: String, bundleID: String)] = [],
                                        resetKeychain: Bool = false,
                                        restart: Bool = false,
                                        cancel: CancellationFlag? = nil) throws -> [String] {
        try applyEnvironment(udid: controller.udid, appearance: appearance, language: language, locale: locale,
                                           timezone: timezone, location: location, grants: grants, resetKeychain: resetKeychain,
                                           restart: restart, tools: DeviceTools(controller, cancel: cancel))
    }

    static func applyEnvironment(udid: String, appearance: String?, language: String?, locale: String?, timezone: String?,
                                         location: (Double, Double)?, grants: [(service: String, bundleID: String)],
                                         resetKeychain: Bool, restart: Bool, tools: DeviceTools) throws -> [String] {
        if LeaseStore.shared.isProtected(udid) {
            throw GestureHubError("Cannot override the test environment of a protected device: \(udid)")
        }
        let langs = language?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } ?? []
        guard language == nil || !langs.isEmpty else { throw GestureHubError("language needs at least one language") }
        try tools.thaw(udid: udid)
        var applied: [String] = []
        do {
            if let appearance, ["light", "dark"].contains(appearance.lowercased()) {
                try tools.check()
                _ = try tools.run("/usr/bin/xcrun", ["simctl", "ui", udid, "appearance", appearance.lowercased()])
                applied.append("appearance=\(appearance.lowercased())")
            }
            if !langs.isEmpty {
                let arrayArg = "(" + langs.map { "\"\($0)\"" }.joined(separator: ",") + ")"
                try tools.check()
                _ = try tools.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "-g", "AppleLanguages", arrayArg])
                applied.append("language=\(langs.joined(separator: ","))")
            }
            if let locale, !locale.isEmpty {
                try tools.check()
                _ = try tools.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "-g", "AppleLocale", locale])
                applied.append("locale=\(locale)")
            }
            if let timezone, !timezone.isEmpty {
                let tz = timezone == "host" ? TimeZone.current.identifier : timezone
                try tools.check()
                let settings = ["simctl", "spawn", udid, "defaults"], key = ["com.apple.preferences.datetime", "timezone"]
                let wrote = (try? tools.run("/usr/bin/xcrun", settings + ["write"] + key + [tz])) != nil
                try tools.check()
                // Not every runtime has the setting. The caller sees that it is missing in the list.
                if wrote && tools.reads(tz, "/usr/bin/xcrun", settings + ["read"] + key) { applied.append("timezone=\(tz)") }
            }
            if let (lat, lon) = location {
                try tools.check()
                _ = try tools.run("/usr/bin/xcrun", ["simctl", "location", udid, "set", "\(lat),\(lon)"])
                applied.append(String(format: "location=%.4f,%.4f", lat, lon))
            }
            for g in grants {
                try tools.check()
                _ = try tools.run("/usr/bin/xcrun", ["simctl", "privacy", udid, "grant", g.service, g.bundleID])
                applied.append("grant=\(g.service):\(g.bundleID)")
            }
            if resetKeychain {
                try tools.check()
                _ = try tools.run("/usr/bin/xcrun", ["simctl", "keychain", udid, "reset"])
                applied.append("keychain=reset")
            }
            if restart {
                try SimulatorLifecycle.restart(udid: udid, tools: tools)
                applied.append("restarted=true")
            }
        } catch let change as PartialChange {
            throw PartialChange(applied: applied + change.applied, cause: change.cause)
        } catch {
            guard !applied.isEmpty else { throw error }
            throw PartialChange(applied: applied, cause: error)
        }
        guard !applied.isEmpty else { throw GestureHubError("No settings applied. Check the language and time zone.") }
        return applied
    }

    public static func fidelity(udid: String, mode: String? = nil) throws -> String { try fidelity(udid: udid, mode: mode, tools: DeviceTools()) }

    /// Reads or changes it through the controller, which refuses it after `closeInput()`.
    public static func fidelity(controller: DeviceController, mode: String? = nil) throws -> String {
        let result = try fidelity(udid: controller.udid, mode: mode, tools: DeviceTools(controller))
        try controller.requireOpenInput()
        return result
    }

    static func fidelity(udid: String, mode: String?, tools: DeviceTools) throws -> String {
        try tools.check()
        if let mode {
            let low = mode.lowercased()
            guard low == "fast" || low == "high" else {
                throw GestureHubError("The fidelity mode must be fast or high: \(mode)")
            }
            let isFast = low == "fast"
            let motion = isFast ? "1" : "0"
            do {
                let removeOverride = isFast ? false : try graphicsOverride(tools) != nil
                try tools.check()
                _ = try tools.run("/usr/bin/xcrun", accessibility(udid, "write", "ReduceMotionEnabled") + ["-int", motion])
                try tools.check()
                if isFast {
                    _ = try tools.run("/usr/bin/defaults", simulator("write", "GraphicsQualityOverride") + ["-int", "10"])
                } else if removeOverride {
                    _ = try tools.run("/usr/bin/defaults", simulator("delete", "GraphicsQualityOverride"))
                }
            } catch { throw GestureHubError("fidelity \(low): could not change both settings. \(error.localizedDescription)") }
            try tools.check()
            var failed: [String] = []
            if (try? graphics(tools)) != low { failed.append("the graphics quality of the simulators on this Mac") }
            if !tools.reads(motion, "/usr/bin/xcrun", accessibility(udid, "read", "ReduceMotionEnabled")) {
                failed.append("Reduce Motion of \(udid)")
            }
            guard failed.isEmpty else { throw GestureHubError("fidelity \(low): could not change \(failed.joined(separator: " and "))") }
            return low
        }
        return try graphics(tools)
    }

    private static func graphicsOverride(_ tools: DeviceTools) throws -> Any? {
        guard let xml = try? tools.run("/usr/bin/defaults", simulator("export", "-")),
              let domain = try? PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any] else {
            throw GestureHubError("Unreadable Simulator preferences")
        }
        return domain["GraphicsQualityOverride"]
    }

    private static func graphics(_ tools: DeviceTools) throws -> String {
        guard let override = try graphicsOverride(tools) else { return "high" }
        guard String(describing: override) == "10" else { throw GestureHubError("Unexpected GraphicsQualityOverride: \(override)") }
        return "fast"
    }

    /// `defaults` for a setting of the device, and for one of Simulator on this Mac.
    private static func accessibility(_ udid: String, _ verb: String, _ key: String) -> [String] {
        ["simctl", "spawn", udid, "defaults", verb, "com.apple.Accessibility", key]
    }

    private static func simulator(_ verb: String, _ key: String) -> [String] { [verb, "com.apple.iphonesimulator", key] }

    /// Drives pointer / cursor interactions (`at`, `move`, `click`, `down`, `up`, `scroll`, `remove`) on iPadOS / iOS / visionOS.
    public static func pointer(controller: DeviceController,
                               action: String,
                               dx: Double? = nil,
                               dy: Double? = nil,
                               nx: Double? = nil,
                               ny: Double? = nil,
                               cancel: CancellationFlag? = nil) throws -> NPoint {
        try cancel?.check()
        let stateURL = URL(fileURLWithPath: "/tmp/gesturehub-pointer-\(controller.udid.uppercased()).json")
        var pos = (try? JSONDecoder().decode(NPoint.self, from: Data(contentsOf: stateURL))) ?? NPoint(0.5, 0.5)
        let runner = GestureRunner(controller: controller)

        switch action.lowercased() {
        case "at":
            pos = NPoint(nx ?? pos.x, ny ?? pos.y).clamped
        case "move":
            let px = max(1, controller.pixelSize.width)
            let py = max(1, controller.pixelSize.height)
            let stepX = (dx ?? 0) / Double(px)
            let stepY = (dy ?? 0) / Double(py)
            pos = NPoint(pos.x + stepX, pos.y + stepY).clamped
        case "click":
            if let nx, let ny { pos = NPoint(nx, ny).clamped }
            var tap = GestureSpec(kind: .tap)
            tap.center = pos
            try runner.run(.gesture(tap), cancel: cancel)
            try cancel?.check()
        case "down":
            if let nx, let ny { pos = NPoint(nx, ny).clamped }
            try controller.send(TouchSample(t: 0, phase: .began, points: [pos]))
            if cancel?.isCancelled == true {
                controller.releaseIfNeeded(at: [pos])
                throw CancellationError()
            }
        case "up":
            try controller.send(TouchSample(t: 0, phase: .ended, points: [pos]))
        case "scroll":
            let px = max(1, controller.pixelSize.width)
            let py = max(1, controller.pixelSize.height)
            let end = NPoint(pos.x + (dx ?? 0) / Double(px), pos.y + (dy ?? SimulatorDefault.scrollPixels) / Double(py)).clamped
            var drag = GestureSpec(kind: .drag)
            drag.center = pos
            drag.end = end
            drag.duration = 0.22
            try runner.run(.gesture(drag), cancel: cancel)
            try cancel?.check()
        case "remove":
            try? FileManager.default.removeItem(at: stateURL)
            return pos
        default:
            throw GestureHubError("Unknown pointer action: \(action) (at|move|click|down|up|scroll|remove)")
        }
        if let encoded = try? JSONEncoder().encode(pos) {
            try? encoded.write(to: stateURL, options: .atomic)
        }
        return pos
    }

    /// For the app, which shows no result. Use `changeTrackpad` where a failure matters.
    public static func setTrackpad(udid: String, enabled: Bool) { try? changeTrackpad(udid: udid, enabled: enabled) }

    /// Switches it through the controller, which refuses it after `closeInput()`.
    public static func setTrackpad(controller: DeviceController, enabled: Bool) throws {
        try setTrackpad(udid: controller.udid, enabled: enabled, tools: DeviceTools(controller))
    }

    package static func changeTrackpad(udid: String, enabled: Bool) throws {
        try setTrackpad(udid: udid, enabled: enabled, tools: DeviceTools())
    }

    static func setTrackpad(udid: String, enabled: Bool, tools: DeviceTools) throws {
        try tools.check()
        let value = enabled ? "1" : "0"
        do {
            _ = try tools.run("/usr/bin/defaults", simulator("write", "CapturePointer") + ["-bool", enabled ? "true" : "false"])
            try tools.check()
            _ = try tools.run("/usr/bin/xcrun", accessibility(udid, "write", "AssistiveTouchMouseEnabled") + ["-int", value])
        } catch { throw GestureHubError("trackpad: could not change both settings. \(error.localizedDescription)") }
        try tools.check()
        var failed: [String] = []
        if !tools.reads(value, "/usr/bin/defaults", simulator("read", "CapturePointer")) {
            failed.append("the pointer capture of Simulator on this Mac")
        }
        if !tools.reads(value, "/usr/bin/xcrun", accessibility(udid, "read", "AssistiveTouchMouseEnabled")) {
            failed.append("AssistiveTouch of \(udid)")
        }
        guard failed.isEmpty else { throw GestureHubError("trackpad: could not change \(failed.joined(separator: " and "))") }
    }
}
