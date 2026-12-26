import Foundation

enum PhysicalRunnerExit {
    static let reconnect = "call xctest_start to reconnect; signed runner remains cached"

    static func hasTunnelDiagnosis(_ log: String) -> Bool {
        log.localizedCaseInsensitiveContains("CoreDeviceCLISupport.DiagnoseError")
            || log.localizedCaseInsensitiveContains("tunnel disconnected")
    }

    static func description(status: Int32, log: String) -> String {
        var detail = "XCTest session ended (xcodebuild exit \(status))."
        if status == 0 {
            if log.contains("GestureHub runner idle timeout") {
                detail += " Runner idle timeout."
            } else if log.contains("GestureHub runner connection closed") {
                detail += " Runner connection closed."
            } else {
                // A cached runner returns normally for both idle expiry and EOF.
                detail += " Runner exited normally (possible idle expiry or closed connection)."
            }
        } else {
            let lines = log.split(whereSeparator: \.isNewline).filter {
                !$0.localizedCaseInsensitiveContains("GESTUREHUB_KEY") && !$0.trimmingCharacters(in: .whitespaces).isEmpty
            }
            let diagnosis = lines.last { $0.localizedCaseInsensitiveContains("CoreDeviceCLISupport.DiagnoseError") }
            if hasTunnelDiagnosis(log) {
                detail += " Likely CoreDevice tunnel disconnect."
            }
            let line = diagnosis ?? lines.last { $0.contains(": error: -[") }
                ?? lines.last { $0.localizedCaseInsensitiveContains("error:") } ?? lines.last
            if let line { detail += " " + line.suffix(400) }
            if log.localizedCaseInsensitiveContains("enabling automation mode") {
                detail += " Approve the 'Enable UI Automation' prompt on the device"
                    + " (or enable Settings > Developer > Enable UI Automation), then start again."
            }
        }
        return detail + " To resume, " + reconnect + "."
    }

    static func tail(in work: URL?) -> String {
        guard let work, let log = try? FileHandle(forReadingFrom: work.appendingPathComponent("xcodebuild.log")) else {
            return ""
        }
        defer { try? log.close() }
        // A multi-hour run can have a large log. Keep only the last diagnostics.
        guard let end = try? log.seekToEnd() else { return "" }
        let offset = end - min(end, 65_536)
        try? log.seek(toOffset: offset)
        let bytes = (try? log.read(upToCount: 65_536)) ?? Data()
        // A truncated first line may have lost its GESTUREHUB_KEY prefix.
        let complete = offset == 0 ? bytes[...] : bytes.drop(while: { $0 != 10 })
        return String(decoding: complete, as: UTF8.self)
    }
}
