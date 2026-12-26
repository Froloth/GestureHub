import BrowserKit
import Foundation
import Testing

/// Tests/Fixtures/migrate-browser.json is what scripts/migrate-local.py writes, with /HOME for the home.
/// scripts/checks/9-migrate.py compares the two byte for byte.
struct MigratedBrowserSettingsTests {
    @Test func appReadsTheFileOfTheMigrationScript() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixture = tests.appendingPathComponent("Fixtures/migrate-browser.json")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("browser.json")
        try Data(contentsOf: fixture).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)

        let settings = try BrowserSettings(state: folder, isolated: false)
        #expect(settings.home.folder.path == "/HOME/.local/share/browserhub/state")
        #expect(settings.environment["BROWSERHUB_AUTOMATED_CHROME"]
            == "/HOME/.local/share/browserhub/runtimes/1-arm64/Chromium.app/Contents/MacOS/Chromium")
    }
}
