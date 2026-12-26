import Foundation
import GestureCore

extension DeviceController {
    private func ui(_ args: [String]) throws -> String {
        try command(["simctl", "ui", udid] + args).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 지금 기기의 화면 모드·글자 크기·대비 설정을 읽는다.
    public func uiSettings() -> DeviceUISettings {
        var settings = DeviceUISettings()
        switch (try? ui(["appearance"])) {
        case "dark": settings.dark = true
        case "light": settings.dark = false
        default: break
        }
        settings.contentSize = (try? ui(["content_size"])).flatMap(ContentSize.init(rawValue:))
        switch (try? ui(["increase_contrast"])) {
        case "enabled": settings.increaseContrast = true
        case "disabled": settings.increaseContrast = false
        default: break
        }
        return settings
    }

    public func setContentSize(_ size: ContentSize) throws {
        _ = try ui(["content_size", size.rawValue])
    }

    public func setIncreaseContrast(_ on: Bool) throws {
        _ = try ui(["increase_contrast", on ? "enabled" : "disabled"])
    }
}
