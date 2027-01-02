import ABCore
import Darwin
import Foundation
import SQLite3
import Testing

@testable import ABChromium

@Suite struct V4StageTests {
    @Test func gateDetectorClassifiesOTPAndPaymentWhileKeepingCartAutonomous() {
        // Autonomous shopping steps must stay nil.
        let search = GateEvidence(
            title: "Wireless Mouse Search", url: "https://shop.example/search?q=mouse",
            labels: ["Search", "Size", "Add to Cart"], submitLabels: ["Search", "장바구니 담기"])
        #expect(GateDetector.classify(search, tab: .first) == nil)

        let cart = GateEvidence(
            title: "Shopping Cart", url: "https://shop.example/cart",
            labels: ["Quantity", "Proceed to Checkout"], submitLabels: ["Add to Cart", "주문서 작성"])
        #expect(GateDetector.classify(cart, tab: .first) == nil)

        // OTP walls pause with .otp.
        let otpAuto = GateEvidence(url: "https://shop.example/verify", autocompletes: ["one-time-code"])
        #expect(GateDetector.classify(otpAuto, tab: .first)?.kind == .otp)

        let otpSignal = GateEvidence(url: "https://shop.example/verify", inputSignals: ["otp-input"])
        #expect(GateDetector.classify(otpSignal, tab: .first)?.kind == .otp)

        let otpText = GateEvidence(
            title: "2-Step Verification", url: "https://shop.example/auth",
            texts: ["Enter the 6-digit verification code sent to your phone."])
        #expect(GateDetector.classify(otpText, tab: .first)?.kind == .otp)

        // Payment boundaries pause with .payment.
        let cardAuto = GateEvidence(url: "https://shop.example/checkout", autocompletes: ["cc-number"])
        #expect(GateDetector.classify(cardAuto, tab: .first)?.kind == .payment)

        let tossFrame = GateEvidence(
            url: "https://shop.example/checkout", frameURLs: ["https://js.tosspayments.com/v1/payment"])
        #expect(GateDetector.classify(tossFrame, tab: .first)?.kind == .payment)

        let stripeFrame = GateEvidence(
            url: "https://shop.example/checkout", frameURLs: ["https://js.stripe.com/v3/elements-inner-card"])
        #expect(GateDetector.classify(stripeFrame, tab: .first)?.kind == .payment)

        let finalSubmit = GateEvidence(
            url: "https://shop.example/checkout/confirm", submitLabels: ["결제하기"])
        #expect(GateDetector.classify(finalSubmit, tab: .first)?.kind == .payment)

        let cartWithPayButton = GateEvidence(
            title: "장바구니", url: "https://shop.example/cart",
            labels: ["장바구니", "결제하기"], submitLabels: ["결제하기"],
            headings: ["장바구니"], headingsCollected: true)
        #expect(GateDetector.classify(cartWithPayButton, tab: .first) == nil)

        let tossDocs = GateEvidence(title: "Toss Payments Docs", url: "https://docs.tosspayments.com/guides")
        #expect(GateDetector.classify(tossDocs, tab: .first) == nil)
    }

    @Test func protectedInputAttributesCoverPasswordOTPAndCardFields() {
        #expect(BrowserPage.isProtectedInputAttributes(["type", "password"]))
        #expect(BrowserPage.isProtectedInputAttributes(["type", "text", "autocomplete", "one-time-code"]))
        #expect(BrowserPage.isProtectedInputAttributes(["type", "text", "autocomplete", "billing cc-number"]))
        #expect(BrowserPage.isProtectedInputAttributes(["type", "number", "name", "otp_code"]))
        #expect(BrowserPage.isProtectedInputAttributes(["type", "tel", "id", "card_cvv"]))
        #expect(BrowserPage.isProtectedInputAttributes(["type", "text", "name", "verificationCode"]))
        #expect(BrowserPage.isProtectedInputAttributes(["type", "text", "name", "securityCode"]))
        #expect(!BrowserPage.isProtectedInputAttributes(["type", "text", "name", "search", "placeholder", "Search"]))
    }

    @Test func webVTTAndYouTubeJSON3ParsersExtractNormalizedCues() {
        let vtt = """
            WEBVTT

            1
            00:00:01.250 --> 00:00:03.500 align:start
            <b>Hello</b>
            world

            00:05.000 --> 00:07.000
            Second cue
            """
        let cues = WebVTTParser.parseVTT(vtt)
        #expect(cues == [
            WebVTTParser.Cue(start: 1.25, end: 3.5, text: "Hello world"),
            WebVTTParser.Cue(start: 5.0, end: 7.0, text: "Second cue")
        ])

        let json3 = """
            {"events":[{"tStartMs":1500,"dDurationMs":2000,"segs":[{"utf8":"Hi "},{"utf8":"there\\n"}]}]}
            """
        let ytCues = WebVTTParser.parseYouTubeJSON3(json3)
        #expect(ytCues == [WebVTTParser.Cue(start: 1.5, end: 3.5, text: "Hi there")])
    }

    @Test func browserHistoryCopiesSQLiteReadOnlyAndRedactsTokens() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("abhist-\(UUID().uuidString)")
        let defaultDir = dir.appendingPathComponent("Default")
        try FileManager.default.createDirectory(at: defaultDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbPath = defaultDir.appendingPathComponent("History").path
        var db: OpaquePointer?
        #expect(sqlite3_open(dbPath, &db) == SQLITE_OK)
        defer { if db != nil { sqlite3_close(db) } }
        let ddl = "CREATE TABLE urls (url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER);"
        #expect(sqlite3_exec(db, ddl, nil, nil, nil) == SQLITE_OK)
        let insert = "INSERT INTO urls VALUES "
            + "('https://shop.example/item?token=secret123#access_token=frag999', 'Widget', 3, 13350000000000000);"
        #expect(sqlite3_exec(db, insert, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        db = nil

        let entries = try BrowserHistory.readProfileHistory(
            userDataDirectory: dir.path, scratchDirectory: dir.path, query: "widget", limit: 10)
        #expect(entries.count == 1)
        #expect(entries[0].title == "Widget")
        #expect(entries[0].visitCount == 3)
        #expect(!entries[0].url.contains("secret123"))
        #expect(!entries[0].url.contains("frag999"))
    }

    @Test func browserBookmarksMergesChromiumAndPersistsAgentStoreAt0600() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("abbm-\(UUID().uuidString)")
        let defaultDir = dir.appendingPathComponent("Default")
        try FileManager.default.createDirectory(at: defaultDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let chromiumJSON = """
            {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
              {"type":"url","id":"10","name":"Docs","url":"https://docs.example/"}
            ]}}}
            """
        try Data(chromiumJSON.utf8).write(to: defaultDir.appendingPathComponent("Bookmarks"))

        let added = try BrowserBookmarks.add(
            userDataDirectory: dir.path, url: "https://shop.example/deal", title: "Deal", folder: "Shop")
        let bmPath = dir.appendingPathComponent("ab-bookmarks.json").path
        let attrs = try FileManager.default.attributesOfItem(atPath: bmPath)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let listed = BrowserBookmarks.list(userDataDirectory: dir.path)
        #expect(listed.count == 2)
        #expect(listed.contains { $0.source == "chromium" && $0.title == "Docs" })
        #expect(listed.contains { $0.source == "agent" && $0.id == added.id })

        let removed = try BrowserBookmarks.remove(userDataDirectory: dir.path, id: added.id, url: nil)
        #expect(removed == 1)
        #expect(BrowserBookmarks.list(userDataDirectory: dir.path).count == 1)
    }

    private static func writeMockYTDLP(to scriptURL: URL, reportPath: String) throws {
        let script = """
            #!/bin/sh
            COOKIES=""
            OUT=""
            FAIL=0
            while [ $# -gt 0 ]; do
              case "$1" in
                --cookies) COOKIES="$2"; shift 2 ;;
                -o) OUT="$2"; shift 2 ;;
                *fail*) FAIL=1; shift ;;
                *) shift ;;
              esac
            done
            PERMS=$(stat -f '%Lp' "$COOKIES")
            echo "perms=$PERMS" > "\(reportPath)"
            cat "$COOKIES" >> "\(reportPath)"
            if [ "$FAIL" -eq 1 ]; then
              echo "error reading $COOKIES" >&2
              exit 1
            fi
            TARGET="$(dirname "$OUT")/sample-abc.mp4"
            printf 'video-bytes' > "$TARGET"
            echo "$TARGET"
            """
        try Data(script.utf8).write(to: scriptURL)
        #expect(chmod(scriptURL.path, 0o700) == 0)
    }

    @Test func streamDownloaderWrites0600OriginScopedCookiesAndAlwaysUnlinks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("abdl-\(UUID().uuidString)")
        let sessionDir = root.appendingPathComponent("session")
        let outDir = root.appendingPathComponent("out")
        let mockScript = root.appendingPathComponent("mock-yt-dlp")
        let reportFile = root.appendingPathComponent("report.txt")
        try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.writeMockYTDLP(to: mockScript, reportPath: reportFile.path)

        let cookies = [
            CookieRecord(name: "yt_sid", value: "keep-me", domain: ".youtube.com", path: "/", secure: true),
            CookieRecord(name: "g_sid", value: "drop-google", domain: ".google.com", path: "/", secure: true),
            CookieRecord(name: "other", value: "drop-me", domain: ".bank.example", path: "/", secure: true)
        ]
        let env = ["BROWSERHUB_YTDLP_PATH": mockScript.path]

        let okOutcome = try await StreamDownloader.download(
            StreamDownloader.Request(
                url: "https://www.youtube.com/watch?v=abc", format: "best", outputDirectory: outDir.path),
            cookies: cookies, sessionDirectory: sessionDir.path, environment: env)
        #expect(okOutcome.bytes == 11)
        #expect(okOutcome.sha256 == SHA256.digestHex(Data("video-bytes".utf8)))
        let report = try String(contentsOf: reportFile, encoding: .utf8)
        #expect(report.contains("perms=600"))
        #expect(report.contains("keep-me"))
        #expect(!report.contains("drop-google"))
        #expect(!report.contains("drop-me"))
        let leftoverOK = try FileManager.default.contentsOfDirectory(atPath: sessionDir.path)
            .filter { $0.hasPrefix(".ytdlp-cookies-") }
        #expect(leftoverOK.isEmpty)

        do {
            _ = try await StreamDownloader.download(
                StreamDownloader.Request(
                    url: "https://www.youtube.com/watch?v=fail", format: "best", outputDirectory: outDir.path),
                cookies: cookies, sessionDirectory: sessionDir.path, environment: env)
            Issue.record("expected failure for mock fail URL")
        } catch {
            #expect(error.message.contains("[cookies]"))
            #expect(!error.message.contains(".ytdlp-cookies-"))
        }
        let leftoverFail = try FileManager.default.contentsOfDirectory(atPath: sessionDir.path)
            .filter { $0.hasPrefix(".ytdlp-cookies-") }
        #expect(leftoverFail.isEmpty)
    }
}
