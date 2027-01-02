public import ABCore
internal import Darwin
internal import Foundation

/// Adaptive media downloader backed by local `yt-dlp` (+ `ffmpeg`) using an ephemeral `0600` Netscape
/// cookie file scoped strictly to the target origin and always unlinked on exit or cancellation.
public enum StreamDownloader {
    public struct Request: Sendable, Equatable {
        public var url: String
        public var format: String
        public var maxHeight: Int?
        public var subtitles: Bool
        public var outputDirectory: String
        public var saveAs: String?
        public var timeout: Duration

        public init(
            url: String,
            format: String = "best",
            maxHeight: Int? = nil,
            subtitles: Bool = false,
            outputDirectory: String,
            saveAs: String? = nil,
            timeout: Duration = .seconds(120)
        ) {
            self.url = url
            self.format = format
            self.maxHeight = maxHeight
            self.subtitles = subtitles
            self.outputDirectory = outputDirectory
            self.saveAs = saveAs
            self.timeout = timeout
        }
    }

    public struct Outcome: Sendable, Equatable {
        public var path: String
        public var bytes: Int64
        public var sha256: String
        public var mimeType: String?
        public var files: [String]
    }

    private static let streamHosts = ["youtube.com", "youtu.be", "vimeo.com", "twitch.tv"]

    public static func isAdaptiveStreamURL(_ url: String) -> Bool {
        guard let components = URLComponents(string: url) else { return false }
        let host = components.host?.lowercased() ?? ""
        let path = components.path.lowercased()
        if path.hasSuffix(".m3u8") || path.hasSuffix(".mpd") { return true }
        return streamHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public static func download(
        _ request: Request,
        cookies: [CookieRecord],
        sessionDirectory: String,
        environment: [String: String]
    ) async throws(ABError) -> Outcome {
        let ytdlp = try locateBinary(
            named: "yt-dlp", overrideKey: "BROWSERHUB_YTDLP_PATH", environment: environment)
        let ffmpeg = try? locateBinary(
            named: "ffmpeg", overrideKey: "BROWSERHUB_FFMPEG_PATH", environment: environment)
        if request.format == "audio" || request.maxHeight != nil, ffmpeg == nil {
            throw missingDependency("ffmpeg")
        }
        let targetDir = try PathSandbox().validate(request.outputDirectory, purpose: "output_dir")
        let saveAs = try request.saveAs.map { path throws(ABError) in
            try PathSandbox().validate(path, purpose: "save_as")
        }
        try? FileManager.default.createDirectory(
            atPath: targetDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(
            atPath: sessionDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        Self.sweepStaleCookieFiles(in: sessionDirectory)

        let cookiePath = sessionDirectory + "/.ytdlp-cookies-\(UUID().uuidString).txt"
        let scopedCookies = filterCookies(cookies, forURL: request.url)
        try writeCookieFile(scopedCookies, to: cookiePath)
        defer { unlink(cookiePath) }

        let arguments = buildArguments(
            request: request, cookiePath: cookiePath, ffmpegPath: ffmpeg, targetDir: targetDir, saveAs: saveAs)
        let result = try await runSubprocess(
            executable: ytdlp, arguments: arguments, environment: environment, timeout: request.timeout)
        let cleanErr = result.stderr.replacing(cookiePath, with: "[cookies]")
        if result.exitCode != 0 {
            throw classifyFailure(exitCode: result.exitCode, stderr: cleanErr)
        }
        return try buildOutcome(stdout: result.stdout, saveAs: saveAs, targetDir: targetDir)
    }

    static func filterCookies(_ cookies: [CookieRecord], forURL rawURL: String) -> [CookieRecord] {
        guard let host = URLComponents(string: rawURL)?.host?.lowercased() else { return [] }
        let isShortYouTube = host == "youtu.be"
        return cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            if host == bare || host.hasSuffix("." + bare) { return true }
            if isShortYouTube, bare == "youtube.com" { return true }
            return false
        }
    }

    static func netscapeFormat(_ cookies: [CookieRecord]) -> String {
        func clean(_ field: String) -> String {
            field.replacing("\t", with: "").replacing("\r", with: "").replacing("\n", with: "")
        }
        var lines = ["# Netscape HTTP Cookie File"]
        for cookie in cookies {
            let domain = clean(cookie.domain)
            let includeSubdomains = domain.hasPrefix(".") ? "TRUE" : "FALSE"
            let secure = cookie.secure ? "TRUE" : "FALSE"
            let expiry = cookie.expires.map { String(Int64($0)) } ?? "0"
            let parts = [domain, includeSubdomains, clean(cookie.path), secure, expiry,
                         clean(cookie.name), clean(cookie.value)]
            lines.append(parts.joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func writeCookieFile(_ cookies: [CookieRecord], to path: String) throws(ABError) {
        let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else {
            throw ABError(.internalError, "cannot create ephemeral cookie file")
        }
        defer { close(fd) }
        _ = fchmod(fd, 0o600)
        let bytes = Array(netscapeFormat(cookies).utf8)
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return -1 }
                return write(fd, base.advanced(by: written), bytes.count - written)
            }
            guard count > 0 else {
                unlink(path)
                throw ABError(.internalError, "cannot write ephemeral cookie file")
            }
            written += count
        }
    }

    private static func buildArguments(
        request: Request, cookiePath: String, ffmpegPath: String?, targetDir: String, saveAs: String?
    ) -> [String] {
        var args = [
            "--no-config", "--no-exec", "--no-playlist", "--newline", "--no-warnings",
            "--cookies", cookiePath
        ]
        if let ffmpegPath { args += ["--ffmpeg-location", ffmpegPath] }
        switch request.format {
        case "audio":
            args += ["-x", "--audio-format", "m4a"]
        case "video", "best":
            if let maxHeight = request.maxHeight, maxHeight > 0 {
                args += [
                    "-f", "bestvideo[height<=\(maxHeight)]+bestaudio/best[height<=\(maxHeight)]/best",
                    "--merge-output-format", "mp4"
                ]
            } else {
                args += ["--merge-output-format", "mp4"]
            }
        default:
            break
        }
        if request.subtitles {
            args += ["--write-subs", "--write-auto-subs", "--sub-langs", "ko,en,*"]
        }
        let template = saveAs.map { $0.replacing("%", with: "%%") }
            ?? (targetDir + "/%(title).120B-%(id)s.%(ext)s")
        args += ["-o", template, "--print", "after_move:filepath", "--", request.url]
        return args
    }

    private static func buildOutcome(stdout: String, saveAs: String?, targetDir: String) throws(ABError) -> Outcome {
        let rawLines = stdout.split(separator: "\n")
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let finalPath = lines.last ?? saveAs else {
            throw ABError(.actionFailed, "yt-dlp exited without reporting an output file path")
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: finalPath), let data = try? Data(contentsOf: URL(fileURLWithPath: finalPath)) else {
            throw ABError(.actionFailed, "downloaded file not found at \(finalPath)")
        }
        let base = URL(fileURLWithPath: finalPath).deletingPathExtension().lastPathComponent
        let entries = try? fm.contentsOfDirectory(atPath: targetDir)
        var siblings = entries?.filter { $0.hasPrefix(base) }.map { targetDir + "/" + $0 }.sorted() ?? []
        if !siblings.contains(finalPath) { siblings.insert(finalPath, at: 0) }
        let ext = URL(fileURLWithPath: finalPath).pathExtension.lowercased()
        let mime: String? = switch ext {
        case "mp4": "video/mp4"
        case "m4a": "audio/mp4"
        case "webm": "video/webm"
        case "mkv": "video/x-matroska"
        default: nil
        }
        return Outcome(
            path: finalPath, bytes: Int64(data.count), sha256: SHA256.digestHex(data),
            mimeType: mime, files: siblings)
    }

    private static func sweepStaleCookieFiles(in directory: String) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory) else { return }
        for name in names where name.hasPrefix(".ytdlp-cookies-") {
            unlink(directory + "/" + name)
        }
    }
}
