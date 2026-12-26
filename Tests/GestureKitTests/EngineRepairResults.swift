import Foundation
import GestureCore
import Testing
@testable import SimulatorTurbo

@Suite(.watchdog) struct EngineRepairResults {
    @Test func independentSettings() throws {
        for broken in 1...4 {
            var tools = DeviceTools(), index = 0
            tools.run = { _, args in
                index += 1
                if index == broken { throw GestureHubError("unreadable") }
                return args.first == "export" ? try Self.export(nil) : "0"
            }
            #expect(throws: GestureHubError.self) {
                try SimulatorDeterministicTools.fidelity(udid: "A", mode: "high", tools: tools)
            }
            index = 0
            #expect(throws: GestureHubError.self) {
                try SimulatorDeterministicTools.setTrackpad(udid: "A", enabled: false, tools: tools)
            }
        }
        var tools = DeviceTools()
        for value in ["unknown", "5", "unreadable"] {
            tools.run = { _, _ in
                if value == "unreadable" { throw GestureHubError(value) }
                return value
            }
            #expect(throws: GestureHubError.self) { try SimulatorDeterministicTools.fidelity(udid: "A", mode: nil, tools: tools) }
        }
    }

    @Test func failedExportIsUnreadable() {
        var tools = DeviceTools()
        tools.run = { _, _ in throw GestureHubError("Domain com.apple.iphonesimulator not found") }
        #expect {
            try SimulatorDeterministicTools.fidelity(udid: "A", mode: nil, tools: tools)
        } throws: { $0.localizedDescription.contains("Unreadable") }
    }

    private static func export(_ value: Int?) throws -> String {
        let domain = value.map { ["GraphicsQualityOverride": $0] } ?? [:]
        return String(decoding: try PropertyListSerialization.data(fromPropertyList: domain, format: .xml, options: 0), as: UTF8.self)
    }

    @Test(arguments: ["query", "high", "fast then high"])
    func exportedPreferences(_ operation: String) throws {
        var tools = DeviceTools(), override: Int?, motion = "", deletes = 0
        tools.run = { path, args in
            if path == "/usr/bin/xcrun" {
                if args.contains("write") { motion = args.last ?? "" }
                return motion
            }
            switch args.first {
            case "export":
                #expect(args == ["export", "com.apple.iphonesimulator", "-"])
                return try Self.export(override)
            case "write": override = 10
            case "delete":
                deletes += 1
                guard override != nil else { throw GestureHubError("Domain com.apple.iphonesimulator not found") }
                override = nil
            default: throw GestureHubError("Could not find key GraphicsQualityOverride in domain")
            }
            return ""
        }
        if operation == "fast then high" {
            #expect(try SimulatorDeterministicTools.fidelity(udid: "A", mode: "fast", tools: tools) == "fast")
        }
        let result = try SimulatorDeterministicTools.fidelity(udid: "A", mode: operation == "query" ? nil : "high", tools: tools)
        #expect(result == "high" && override == nil)
        #expect(deletes == (operation == "fast then high" ? 1 : 0))
        #expect(motion == (operation == "query" ? "" : "0"))
    }

    @Test func noSettingsApplied() throws {
        for list in ["new", "simulator"] {
            let zone = try AuditCall(list, "app", #"{"action":"env","timezone":"UTC"}"#, isBroken: true)
            #expect(zone.isError && zone.text.contains("No settings applied"))
            let empty = try AuditCall(list, "app", #"{"action":"env","language":", ,"}"#)
            #expect(empty.isError && empty.effects.isEmpty)
        }
        #expect(try AuditCall(command: "env --timezone UTC", isBroken: true).isError)
    }

    @Test func settingsProgress() throws {
        var tools = DeviceTools()
        tools.wake = { _ in }
        tools.run = { _, args in
            if args.contains("AppleLanguages") { return "" }
            if args.contains("read") { return "UTC" }
            throw GestureHubError("write failed")
        }
        func apply(_ language: String?, _ locale: String?) throws -> [String] {
            try SimulatorDeterministicTools.applyEnvironment(
                udid: UUID().uuidString, appearance: nil, language: language, locale: locale, timezone: "UTC",
                location: nil, grants: [], resetKeychain: false, restart: false, tools: tools)
        }
        #expect { try apply("ko", "ko_KR") } throws: {
            $0.localizedDescription.contains("language=ko") && $0.localizedDescription.contains("write failed")
        }
        #expect(try apply("ko", nil) == ["language=ko"])
        #expect(throws: GestureHubError.self) { try apply(nil, nil) }
    }
}

extension EngineRepairResults {
    @Test func captureProgress() throws {
        let manager = SimulatorNetworkManager.shared, udid = UUID().uuidString
        defer { try? FileManager.default.removeItem(at: manager.directory(for: udid)) }
        var tools = DeviceTools()
        tools.wake = { _ in }
        tools.run = { _, args in
            if args.contains("terminate") { return "" }
            throw GestureHubError("launch failed")
        }
        #expect {
            try manager.setCapture(udid: udid, bundleID: "x", enabled: false, relaunch: true, tools: tools)
        } throws: {
            ($0 as? PartialChange)?.applied == ["capture setting x=false", "terminated x"] && $0.localizedDescription.contains("launch failed")
        }
    }

    @Test func captureNeedsIOS() throws {
        for family in ["Apple Watch", "Apple TV", "Apple Vision"] {
            let json = #"{"action":"net","op":"capture","bundle_id":"com.example.demo","enabled":true,"relaunch":true}"#
            for call in [try AuditCall("new", "app", json, family: family),
                         try AuditCall(command: "net capture com.example.demo on --relaunch", family: family)] {
                #expect(call.isError && call.text.contains("iOS"), "\(call)")
                #expect(call.effects.isEmpty)
            }
        }
    }

    @Test func proofOfChanges() throws {
        let mock = try AuditCall("new", "app", #"{"action":"net","op":"mock_clear"}"#)
        #expect(!mock.isError && mock.text.contains("effect: sent"))
        #expect(mock.effects.contains { $0.hasPrefix("file mocks.json") })
        let both = #"{"action":"screenshot","dual":true,"path":"$TMP/out/a.png","settle_seconds":0.2}"#
        let install = #"{"action":"app_cache","op":"install","path":"$TMP/Demo.app"}"#
        let script = #"{"action":"scenario","path":"$TMP/demo.json"}"#
        for call in [try AuditCall("new", "inspect", both, screens: 2),
                     try AuditCall("new", "app", install), try AuditCall("new", "app", script)] {
            #expect(!call.isError && call.text.contains(#""effect":"sent""#), "\(call)")
            #expect(!call.effects.isEmpty)
        }
    }
}
