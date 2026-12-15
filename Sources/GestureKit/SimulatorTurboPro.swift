import Foundation
import CoreGraphics
import CoreML
import Darwin
import ImageIO
import SimBridge
import Vision

// MARK: - 1. Vision Neural-Engine Pixel OCR (Works on Metal / Canvas / Games / Zero-AX Screens)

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
    public static func recognize(controller: DeviceController,
                                 languages: [String] = ["ko-KR", "en-US", "ja-JP"]) throws -> SimulatorOCRReport {
        guard let surface = controller.copySurface(),
              let image = SurfaceImage.cgImage(from: surface) else {
            throw GestureHubError(String(localized: "화면 프레임버퍼를 읽지 못했습니다"))
        }
        return try recognize(cgImage: image, udid: controller.udid, languages: languages)
    }

    public static func recognize(cgImage: CGImage,
                                 udid: String = "",
                                 languages: [String] = ["ko-KR", "en-US", "ja-JP"]) throws -> SimulatorOCRReport {
        let start = CFAbsoluteTimeGetCurrent()
        let workImage = SurfaceImage.resized(cgImage, maxSide: 1280)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = false
        request.recognitionLanguages = languages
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
            throw GestureHubError("시뮬레이터(\(udid)) 안에서 PID \(numeric) 프로세스를 찾지 못했습니다")
        }
        // 1) Try `simctl spawn <udid> launchctl list` for exact UIKit app bundle match (`UIKitApplication:<bundleID>[...]`).
        if let launchOut = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "launchctl", "list"]) {
            for line in launchOut.split(separator: "\n") {
                if line.localizedCaseInsensitiveContains(trimmed) {
                    let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                    if let first = cols.first, let pid = Int32(first), pid > 1 {
                        let name = procs.first(where: { $0.pid == pid })?.name ?? trimmed
                        return (pid, name)
                    }
                }
            }
        }
        // 2) Match process short name or bundle suffix or command line.
        let tail = trimmed.split(separator: ".").last.map(String.init) ?? trimmed
        if let exact = procs.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame || $0.name.caseInsensitiveCompare(tail) == .orderedSame }) {
            return (exact.pid, exact.name)
        }
        if let sub = procs.first(where: { $0.command.localizedCaseInsensitiveContains(trimmed) || $0.name.localizedCaseInsensitiveContains(tail) }) {
            return (sub.pid, sub.name)
        }
        throw GestureHubError("실행 중인 대상 앱/프로세스를 찾지 못했습니다: \(trimmed)")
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
        let clampedSecs = max(1, min(120, seconds))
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
        let fm = FileManager.default
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("SimNetInterceptor.dylib"))
        }
        let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let execDir = execURL.deletingLastPathComponent()
        candidates.append(execDir.appendingPathComponent("SimNetInterceptor.dylib"))
        candidates.append(execDir.appendingPathComponent("../Resources/SimNetInterceptor.dylib").standardizedFileURL)
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("SimHelper/build/SimNetInterceptor.dylib"))
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/SimNetInterceptor.dylib"))
        candidates.append(URL(fileURLWithPath: "/Applications/GestureHub.app/Contents/Resources/SimNetInterceptor.dylib"))
        return candidates.first { fm.fileExists(atPath: $0.path) }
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
    public func setCapture(udid: String, bundleID: String, enabled: Bool, relaunch: Bool = false) throws -> String {
        if LeaseStore.shared.isProtected(udid) {
            throw GestureHubError("보호 기기에는 네트워크 캡처를 설정할 수 없습니다: \(udid)")
        }
        let netDir = directory(for: udid)
        lock.lock()
        let bundlesURL = netDir.appendingPathComponent("captured_bundles.json")
        var current = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: bundlesURL))) ?? []
        if enabled {
            if !current.contains(bundleID) { current.append(bundleID) }
        } else {
            current.removeAll { $0 == bundleID }
        }
        if let encoded = try? JSONEncoder().encode(current) {
            try? encoded.write(to: bundlesURL, options: .atomic)
        }
        lock.unlock()

        if relaunch {
            SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "terminate", udid, bundleID])
            if enabled {
                guard let dylib = Self.findInterceptorDylib() else {
                    throw GestureHubError("SimNetInterceptor.dylib를 찾지 못했습니다 (zsh SimHelper/build.sh 실행 필요)")
                }
                try launchWithEnv(udid: udid, bundleID: bundleID, env: [
                    "SIMCTL_CHILD_DYLD_INSERT_LIBRARIES": dylib.path,
                    "SIMCTL_CHILD_GESTUREHUB_NET_DIR": netDir.path,
                    "SIMCTL_CHILD_GESTUREHUB_BUNDLE_ID": bundleID,
                    "SIMCTL_CHILD_CFNETWORK_DIAGNOSTICS": "1"
                ])
                return "네트워크 인프로세스 캡처 활성화 및 앱 재실행 완료: \(bundleID)"
            } else {
                _ = try Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, bundleID])
                return "네트워크 캡처 해제 및 앱 재실행 완료: \(bundleID)"
            }
        }
        return enabled
            ? "네트워크 캡처 예약됨: \(bundleID) (--relaunch로 즉시 인프로세스 후킹 적용 가능)"
            : "네트워크 캡처 해제됨: \(bundleID)"
    }

    private func launchWithEnv(udid: String, bundleID: String, env extra: [String: String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        proc.arguments = ["simctl", "launch", udid, bundleID]
        var env = ProcessInfo.processInfo.environment
        for (k, v) in extra { env[k] = v }
        proc.environment = env
        let out = Pipe(), err = Pipe()
        proc.standardOutput = out
        proc.standardError = err
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw GestureHubError("앱 실행 실패(\(bundleID)): \(msg.trimmingCharacters(in: .whitespacesAndNewlines))")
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
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GestureHubError("모킹할 URL 패턴이 비어 있습니다") }
        if let fail {
            let allowed = ["timeout", "offline", "dns", "reset", "tls", "refused"]
            guard allowed.contains(fail) else {
                throw GestureHubError("지원하지 않는 네트워크 오류 종류입니다: \(fail) (\(allowed.joined(separator: "|")))")
            }
        }
        let code = min(599, max(100, status ?? 200))
        let rule = SimulatorNetworkMockRule(url: trimmed, status: code, body: body, latencyMs: latencyMs, fail: fail)
        lock.lock()
        var rules = loadMocksUnlocked(udid: udid)
        rules.removeAll { $0.url == trimmed }
        rules.append(rule)
        try saveMocksUnlocked(udid: udid, rules: rules)
        lock.unlock()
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

    public func logs(udid: String, bundleID: String? = nil, filter: String? = nil, limit: Int = 200) -> [SimulatorNetworkEvent] {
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
                   !ev.bundleID.isEmpty,
                   ev.bundleID.range(of: bundleID, options: .caseInsensitive) == nil {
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
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("GestureHub/saved_states", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func simulatorDeviceDirectory(udid: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(udid.uppercased())", isDirectory: true)
    }

    public static func list(includeSizes: Bool = false, baseDirectory: URL = rootDirectory) -> [SimulatorSavedState] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var out: [SimulatorSavedState] = []
        for dir in items {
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
                            baseDirectory: URL = rootDirectory) throws -> SimulatorSavedState {
        if LeaseStore.shared.isProtected(udid) {
            throw GestureHubError("보호 기기는 상태 스냅샷 저장을 위해 종료할 수 없습니다: \(udid)")
        }
        let safeName = sanitizeName(name)
        guard !safeName.isEmpty else { throw GestureHubError("스냅샷 이름이 올바르지 않습니다: \(name)") }
        guard let dev = hub.devices().first(where: { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }) else {
            throw GestureHubError("시뮬레이터를 찾지 못했습니다: \(udid)")
        }

        let destDir = baseDirectory.appendingPathComponent(safeName, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: destDir.path) {
            guard replace else {
                throw GestureHubError("이미 존재하는 저장 상태입니다: \(safeName) (--replace로 덮어쓰기 가능)")
            }
            try fm.removeItem(at: destDir)
        }

        let wasBooted = dev.isBooted
        if wasBooted {
            try SimulatorLifecycle.shutdown(udid: dev.udid)
        }

        let srcData = simulatorDeviceDirectory(udid: dev.udid).appendingPathComponent("data", isDirectory: true)
        guard fm.fileExists(atPath: srcData.path) else {
            throw GestureHubError("시뮬레이터 데이터 폴더를 찾지 못했습니다: \(srcData.path)")
        }
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let dstData = destDir.appendingPathComponent("data", isDirectory: true)
        // APFS Copy-on-Write (`cp -cR`) clones gigabytes instantaneously with zero additional disk blocks.
        do {
            _ = try Shell.run("/bin/cp", ["-cR", srcData.path, dstData.path])
        } catch {
            _ = try Shell.run("/bin/cp", ["-R", srcData.path, dstData.path])
        }

        let record = SimulatorSavedState(
            name: safeName,
            sourceUDID: dev.udid,
            sourceDeviceName: dev.name,
            deviceTypeIdentifier: dev.deviceTypeIdentifier,
            runtimeIdentifier: dev.runtimeIdentifier,
            createdAt: Date(),
            sizeMB: nil
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(record).write(to: destDir.appendingPathComponent("metadata.json"), options: .atomic)

        if wasBooted {
            try? SimulatorLifecycle.boot(udid: dev.udid)
        }
        return record
    }

    /// Restores a saved APFS snapshot either onto an existing device (matched by UDID or name when `replace` is true)
    /// or into a freshly created simulator device named `targetDeviceNameOrUDID`. Returns target UDID.
    @discardableResult
    public static func restore(name: String,
                               targetDeviceNameOrUDID: String,
                               replace: Bool = true,
                               bootAfter: Bool = false,
                               hub: SimulatorHub,
                               baseDirectory: URL = rootDirectory) throws -> String {
        let safeName = sanitizeName(name)
        let srcDir = baseDirectory.appendingPathComponent(safeName, isDirectory: true)
        let metaURL = srcDir.appendingPathComponent("metadata.json")
        let srcData = srcDir.appendingPathComponent("data", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: metaURL.path), fm.fileExists(atPath: srcData.path) else {
            throw GestureHubError("저장된 상태 스냅샷을 찾지 못했습니다: \(safeName)")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let meta = try decoder.decode(SimulatorSavedState.self, from: Data(contentsOf: metaURL))

        let existing = hub.devices().first {
            $0.udid.caseInsensitiveCompare(targetDeviceNameOrUDID) == .orderedSame ||
            $0.name == targetDeviceNameOrUDID
        }

        let targetUDID: String
        if let existing {
            if LeaseStore.shared.isProtected(existing.udid) {
                throw GestureHubError("보호 기기에는 스냅샷을 복원할 수 없습니다: \(existing.udid)")
            }
            guard replace else {
                throw GestureHubError("이미 같은 기기가 존재합니다: \(existing.name) (--replace 필요)")
            }
            if existing.isBooted {
                try SimulatorLifecycle.shutdown(udid: existing.udid)
            }
            targetUDID = existing.udid
        } else {
            targetUDID = try Shell.run("/usr/bin/xcrun", [
                "simctl", "create", targetDeviceNameOrUDID, meta.deviceTypeIdentifier, meta.runtimeIdentifier
            ]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let dstData = simulatorDeviceDirectory(udid: targetUDID).appendingPathComponent("data", isDirectory: true)
        if fm.fileExists(atPath: dstData.path) {
            try fm.removeItem(at: dstData)
        }
        do {
            _ = try Shell.run("/bin/cp", ["-cR", srcData.path, dstData.path])
        } catch {
            _ = try Shell.run("/bin/cp", ["-R", srcData.path, dstData.path])
        }

        if bootAfter {
            try SimulatorLifecycle.boot(udid: targetUDID)
        }
        return targetUDID
    }

    public static func delete(name: String, baseDirectory: URL = rootDirectory) throws {
        let safeName = sanitizeName(name)
        let dir = baseDirectory.appendingPathComponent(safeName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: dir.path) else {
            throw GestureHubError("삭제할 저장 상태를 찾지 못했습니다: \(safeName)")
        }
        try FileManager.default.removeItem(at: dir)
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
                          store: LeaseStore = .shared) throws -> WarmPoolSummary {
        let targetCount = max(1, min(8, count))
        let existingPool = store.poolDevices()
        let allDevices = hub.devices()
        guard let templateModel = allDevices.first(where: query.matches) ?? allDevices.first else {
            throw GestureHubError("풀 생성에 사용할 기준 시뮬레이터 모델을 찾지 못했습니다: \(query.description)")
        }

        var activeUDIDs: [String] = existingPool.map(\.udid)
        while activeUDIDs.count < targetCount {
            let idx = activeUDIDs.count + 1
            let newName = "GestureHub WarmPool \(templateModel.deviceTypeName) #\(idx)"
            let createdUDID = try Shell.run("/usr/bin/xcrun", [
                "simctl", "create", newName, templateModel.deviceTypeIdentifier, templateModel.runtimeIdentifier
            ]).trimmingCharacters(in: .whitespacesAndNewlines)
            try store.registerPool(PoolDevice(udid: createdUDID, name: newName, createdAt: Date(), createdBy: owner))
            activeUDIDs.append(createdUDID)
        }

        for udid in activeUDIDs.prefix(targetCount) {
            if LeaseStore.shared.isProtected(udid) { continue }
            try DevicePool.boot(udid: udid)
            if freezeIdle, store.lease(for: udid) == nil {
                _ = try? SimulatorFreezeManager.shared.freeze(udid: udid)
            }
        }
        return status(hub: hub, store: store)
    }

    /// Takes a warm pool simulator, instantly thawing it (<150ms) and returning an active `DeviceLease`.
    public static func take(query: DeviceQuery = DeviceQuery(),
                            owner: String,
                            ttl: TimeInterval = 900,
                            wait: TimeInterval = 30,
                            hub: SimulatorHub,
                            store: LeaseStore = .shared) throws -> DeviceLease {
        let req = LeaseStore.Request(udid: "", owner: owner, purpose: "warm-pool", kind: .agent,
                                     ttl: ttl, pid: 0, wait: wait,
                                     identity: AgentIdentity.detectedFromEnvironment())
        // Prefer pre-warmed pool devices first!
        let poolUDIDs = Set(store.poolDevices().map { $0.udid.uppercased() })
        for dev in hub.devices() where poolUDIDs.contains(dev.udid.uppercased()) && query.matches(dev) {
            if store.lease(for: dev.udid) == nil && !store.isProtected(dev.udid) {
                var direct = req
                direct.udid = dev.udid
                direct.wait = 0
                if let lease = try? store.acquire(direct) {
                    if !dev.isBooted { try DevicePool.boot(udid: dev.udid) }
                    SimulatorFreezeManager.shared.thawIfNeeded(udid: dev.udid)
                    return lease
                }
            }
        }
        let lease = try DevicePool.acquire(hub: hub, store: store, query: query, template: req,
                                           options: .init(boot: true, create: true))
        SimulatorFreezeManager.shared.thawIfNeeded(udid: lease.udid)
        return lease
    }

    public static func release(token: String?,
                               udid: String?,
                               freezeAfter: Bool = true,
                               store: LeaseStore = .shared) throws -> String? {
        var releasedUDID: String?
        if let token {
            releasedUDID = try store.release(token: token)?.udid
        } else if let udid {
            releasedUDID = try store.forceRelease(udid: udid)?.udid ?? udid
        }
        if let target = releasedUDID, freezeAfter, !store.isProtected(target) {
            let isPool = store.poolDevices().contains { $0.udid.caseInsensitiveCompare(target) == .orderedSame }
            if isPool {
                _ = try? SimulatorFreezeManager.shared.freeze(udid: target)
            }
        }
        return releasedUDID
    }

    public static func down(deleteDevices: Bool = false,
                            hub: SimulatorHub,
                            store: LeaseStore = .shared) throws -> Int {
        var count = 0
        for rec in store.poolDevices() {
            if store.isProtected(rec.udid) { continue }
            _ = try? store.forceRelease(udid: rec.udid)
            SimulatorFreezeManager.shared.thawIfNeeded(udid: rec.udid)
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", rec.udid])
            if deleteDevices {
                _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "delete", rec.udid])
                try? store.unregisterPool(udid: rec.udid)
            }
            count += 1
        }
        SimulatorTelemetry.shared.invalidate()
        return count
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
    private static var cacheFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("GestureHub/app_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("fingerprints.json")
    }

    public static func inspect(appURL: URL) throws -> AppBundleFingerprint {
        let resolved = appURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: resolved.path) else {
            throw GestureHubError("앱 번들을 찾지 못했습니다: \(resolved.path)")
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
            options: [.skipsHiddenFiles]
        ) {
            let prefix = resolved.path.hasSuffix("/") ? resolved.path : resolved.path + "/"
            for case let fileURL as URL in enumerator {
                guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let uuids = extractMachOUUIDs(from: fileURL)
                guard !uuids.isEmpty else { continue }
                let rel = fileURL.path.hasPrefix(prefix) ? String(fileURL.path.dropFirst(prefix.count)) : fileURL.lastPathComponent
                for u in uuids.sorted() {
                    slices.append(MachOSliceFingerprint(relativePath: rel, uuid: u))
                }
            }
        }
        slices.sort { ($0.relativePath, $0.uuid) < ($1.relativePath, $1.uuid) }
        guard !slices.isEmpty else {
            throw GestureHubError("앱 번들 안에서 Mach-O 실행 파일/라이브러리(LC_UUID)를 찾지 못했습니다: \(resolved.lastPathComponent)")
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
                                    ifChanged: Bool = true) throws -> (skipped: Bool, fingerprint: AppBundleFingerprint, elapsedMs: Double) {
        if LeaseStore.shared.isProtected(udid) {
            throw GestureHubError("보호 기기에는 앱을 설치할 수 없습니다: \(udid)")
        }
        let start = CFAbsoluteTimeGetCurrent()
        let fp = try inspect(appURL: appURL)
        let key = "\(udid.uppercased())::\(fp.bundleID)"
        if ifChanged {
            let store = loadStore()
            if let cached = store[key], cached.slices == fp.slices {
                // Verify app is still actually installed on the simulator container before skipping.
                if (try? Shell.run("/usr/bin/xcrun", ["simctl", "get_app_container", udid, fp.bundleID])) != nil {
                    let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                    return (true, fp, ms)
                }
            }
        }
        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        _ = try Shell.run("/usr/bin/xcrun", ["simctl", "install", udid, appURL.path])
        var store = loadStore()
        store[key] = fp
        saveStore(store)
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return (false, fp, ms)
    }

    @discardableResult
    public static func clear(udid: String? = nil) -> Int {
        var store = loadStore()
        let before = store.count
        if let udid {
            let prefix = udid.uppercased() + "::"
            store = store.filter { !$0.key.hasPrefix(prefix) }
        } else {
            store.removeAll()
        }
        saveStore(store)
        return before - store.count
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

    private static func loadStore() -> [String: AppBundleFingerprint] {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let decoded = try? JSONDecoder().decode([String: AppBundleFingerprint].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveStore(_ store: [String: AppBundleFingerprint]) {
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: cacheFileURL, options: .atomic)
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
                               settleSeconds: TimeInterval = 1.2) throws -> DualScreenshotReport {
        guard controller.isFoldable else {
            throw GestureHubError("듀얼 스크린샷(--dual)은 접는 기기(iPhone Duo)에서만 사용할 수 있습니다")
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
        try controller.setHinge(position: 0.0, duration: 0.35, waitForSensor: true)
        Thread.sleep(forTimeInterval: max(0.2, settleSeconds))
        _ = controller.followLitDisplay()
        try controller.screenshotPNG().write(to: foldedURL, options: .atomic)

        // 2) Unfolded (180 deg -> main inner display)
        try controller.setHinge(position: 1.0, duration: 0.35, waitForSensor: true)
        Thread.sleep(forTimeInterval: max(0.2, settleSeconds))
        _ = controller.followLitDisplay()
        try controller.screenshotPNG().write(to: unfoldedURL, options: .atomic)

        // Restore original posture if it wasn't unfolded
        if let originalHinge, abs(originalHinge - 1.0) > 0.05 {
            try? controller.setHinge(position: originalHinge, duration: 0.25, waitForSensor: false)
            _ = controller.followLitDisplay()
        }

        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return DualScreenshotReport(
            udid: controller.udid,
            foldedPath: foldedURL.path,
            unfoldedPath: unfoldedURL.path,
            elapsedMs: ms
        )
    }
}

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
            throw GestureHubError("기준(baseline) 스크린샷 파일이 없습니다: \(baselineURL.path)")
        }
        guard let baseline = ScreenComparator.load(baselineURL) else {
            throw GestureHubError("기준 스크린샷을 읽지 못했습니다: \(baselineURL.path)")
        }
        let cmp = ScreenComparator.compare(baseline, current, ignoreTopFraction: 0.06, channelThreshold: channelThreshold)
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
                                        restart: Bool = false) throws -> [String] {
        if LeaseStore.shared.isProtected(udid) {
            throw GestureHubError("보호 기기에는 테스트 환경을 덮어쓸 수 없습니다: \(udid)")
        }
        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        var applied: [String] = []
        if let appearance, ["light", "dark"].contains(appearance.lowercased()) {
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "ui", udid, "appearance", appearance.lowercased()])
            applied.append("appearance=\(appearance.lowercased())")
        }
        if let language, !language.isEmpty {
            let langs = language.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !langs.isEmpty {
                let arrayArg = "(" + langs.map { "\"\($0)\"" }.joined(separator: ",") + ")"
                _ = try Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "-g", "AppleLanguages", arrayArg])
                applied.append("language=\(langs.joined(separator: ","))")
            }
        }
        if let locale, !locale.isEmpty {
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "-g", "AppleLocale", locale])
            applied.append("locale=\(locale)")
        }
        if let timezone, !timezone.isEmpty {
            let tz = timezone == "host" ? TimeZone.current.identifier : timezone
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "com.apple.preferences.datetime", "timezone", tz])
            applied.append("timezone=\(tz)")
        }
        if let (lat, lon) = location {
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "location", udid, "set", "\(lat),\(lon)"])
            applied.append(String(format: "location=%.4f,%.4f", lat, lon))
        }
        for g in grants {
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "privacy", udid, "grant", g.service, g.bundleID])
            applied.append("grant=\(g.service):\(g.bundleID)")
        }
        if resetKeychain {
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "keychain", udid, "reset"])
            applied.append("keychain=reset")
        }
        if restart {
            try SimulatorLifecycle.restart(udid: udid)
            applied.append("restarted=true")
        }
        return applied
    }

    public static func fidelity(udid: String, mode: String? = nil) throws -> String {
        if let mode {
            let low = mode.lowercased()
            guard low == "fast" || low == "high" else {
                throw GestureHubError("fidelity 모드는 fast 또는 high여야 합니다: \(mode)")
            }
            if low == "fast" {
                _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "com.apple.Accessibility", "ReduceMotionEnabled", "-int", "1"])
                _ = try? Shell.run("/usr/bin/defaults", ["write", "com.apple.iphonesimulator", "GraphicsQualityOverride", "-int", "10"])
            } else {
                _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "com.apple.Accessibility", "ReduceMotionEnabled", "-int", "0"])
                _ = try? Shell.run("/usr/bin/defaults", ["delete", "com.apple.iphonesimulator", "GraphicsQualityOverride"])
            }
            return low
        }
        let val = (try? Shell.run("/usr/bin/defaults", ["read", "com.apple.iphonesimulator", "GraphicsQualityOverride"]))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (val == "10") ? "fast" : "high"
    }

    /// Drives pointer / cursor interactions (`at`, `move`, `click`, `down`, `up`, `scroll`, `remove`) on iPadOS / iOS / visionOS.
    public static func pointer(controller: DeviceController,
                               action: String,
                               dx: Double? = nil,
                               dy: Double? = nil,
                               nx: Double? = nil,
                               ny: Double? = nil) throws -> NPoint {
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
            try runner.run(.gesture(tap))
        case "down":
            if let nx, let ny { pos = NPoint(nx, ny).clamped }
            try controller.send(TouchSample(t: 0, phase: .began, points: [pos]))
        case "up":
            try controller.send(TouchSample(t: 0, phase: .ended, points: [pos]))
        case "scroll":
            let px = max(1, controller.pixelSize.width)
            let py = max(1, controller.pixelSize.height)
            let end = NPoint(pos.x + (dx ?? 0) / Double(px), pos.y + (dy ?? -180) / Double(py)).clamped
            var drag = GestureSpec(kind: .drag)
            drag.center = pos
            drag.end = end
            drag.duration = 0.22
            try runner.run(.gesture(drag))
        case "remove":
            try? FileManager.default.removeItem(at: stateURL)
            return pos
        default:
            throw GestureHubError("지원하지 않는 pointer 동작입니다: \(action) (at|move|click|down|up|scroll|remove)")
        }
        if let encoded = try? JSONEncoder().encode(pos) {
            try? encoded.write(to: stateURL, options: .atomic)
        }
        return pos
    }

    public static func setTrackpad(udid: String, enabled: Bool) {
        _ = try? Shell.run("/usr/bin/defaults", ["write", "com.apple.iphonesimulator", "CapturePointer", "-bool", enabled ? "true" : "false"])
        _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "defaults", "write", "com.apple.Accessibility", "AssistiveTouchMouseEnabled", "-int", enabled ? "1" : "0"])
    }
}
