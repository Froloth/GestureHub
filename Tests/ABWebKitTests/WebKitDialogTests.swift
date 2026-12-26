@testable import ABWebKit
import Testing

struct WebKitDialogTests {
    /// The pages of `WebKitSessionTests` show the dialogs. This says what the result of the call tells.
    @Test("browser-silent-webkit-dialog result: text") func aNoticeHasKindTextAndAnswer() {
        var log = WebKitDialogLog()
        log.record("alert", "notice", "OK")
        log.record("confirm", "continue?", "false")
        #expect(log.drain() == [
            "WebKit alert: notice (answered OK)", "WebKit confirm: continue? (answered false)"
        ])
        #expect(log.drain().isEmpty)
        for number in 1...18 { log.record("alert", "\(number)", "OK") }
        #expect(log.drain().first == "2 earlier dialogs omitted.")
    }
}
