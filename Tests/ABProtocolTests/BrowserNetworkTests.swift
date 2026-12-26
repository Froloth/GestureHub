import ABCore
import ABProtocol
import Testing

@Test("browser-R6 result") func onlyCommandMasksTheQuery() {
    let url = "https://example.test/path?token=one&Token=two&limit=8#anchor"
    var record = NetworkRecord(requestId: "1", url: url, method: "GET", timestampMs: 0)
    record.requestHeaders = [HTTPHeader(name: "Authorization", value: "not-shown")]
    record.responseHeaders = [HTTPHeader(name: "Set-Cookie", value: "not-shown")]
    let source = NetworkListResult(tab: .first, records: [record], dropped: 3, sensitiveShown: true)
    let command = source.forBrowserCommand()
    #expect(command.records.first?.url == "https://example.test/path?token=[REDACTED]&Token=[REDACTED]&limit=8#anchor")
    #expect(command.records.first?.requestHeaders.first?.value == "[REDACTED]")
    #expect(command.records.first?.responseHeaders.first?.value == "[REDACTED]")
    #expect(command.dropped == 3 && !command.sensitiveShown)
    #expect(source.records.first?.url == url)
}
