import Foundation
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// The old schemas are a union. For each action, keep the keys that the handler reads, including unpublished aliases.
/// A bare udid for operating a device is intentionally absent (device-H6).
struct DeviceSpellingTests {
    private static let simulator: [String: String] = [
        "device list": "family runtime name",
        "device acquire": "name family runtime udid boot create wait_seconds ttl_seconds purpose note",
        "device release": "token", "device lease_status": "udid", "device sessions": "", "device budget": "",
        "device handoff_request": "udid note reason", "device handoff_decline": "request_id note",
        "device handoff_release": "token to", "device notices": "", "device caps": "token", "device displays": "token",
        "device freeze": "token", "device thaw": "token", "device frozen": "", "device telemetry": "",
        "device saved": "op name token create udid to boot overwrite",
        "device saved_list": "", "device saved_save": "name token create",
        "device saved_restore": "name udid to boot overwrite", "device saved_delete": "name",
        "device pool": "op count family name runtime create", "device pool_status": "",
        "device pool_up": "count family name runtime", "device pool_down": "create",
        "library runtimes": "available include_beta", "library device_types": "family runtime",
        "library create_device": "name device_type runtime boot", "library install_runtime": "platform build dry_run",
        "library job_status": "job_id", "library cancel_job": "job_id", "library catalog": "device_type",
        "library update_catalog": "", "library pair": "op udid name",
        "webinspector list": "device", "webinspector eval": "device app page token code await",
        "webinspector navigate": "device app page token url", "webinspector reload": "device app page token",
        "webinspector screenshot": "device app page token", "webinspector console": "device app page token seconds reload url",
        "webinspector network": "device app page token seconds reload url headers bodies",
        "webinspector cookies": "device app page token name values",
        "physical list": "", "physical allow": "device", "physical release": "device revoke", "physical screenshot": "device max_size",
        "physical tap": "device x y seconds", "physical swipe": "device x y x1 y1 x2 y2 seconds",
        "physical button": "device button seconds", "physical type": "device text",
        "physical sensor_replay": "device bundle_id timeline path", "physical xctest_start": "device bundle_id",
        "physical xctest_status": "device", "physical xctest_ping": "device", "physical xctest_activate": "device",
        "physical xctest_describe": "device", "physical xctest_wait": "device label identifier seconds",
        "physical xctest_tap": "device label identifier x y", "physical xctest_swipe": "device x y x2 y2 seconds hold",
        "physical xctest_type": "device label identifier text",
        "physical xctest_stop": "device"
    ]

    private static let legacy: [String: String] = [
        "list_devices": "device list", "acquire_device": "device acquire", "release_device": "device release",
        "lease_status": "device lease_status", "list_displays": "device displays", "list_runtimes": "library runtimes",
        "list_device_types": "library device_types", "create_device": "library create_device",
        "install_runtime": "library install_runtime", "runtime_job_status": "library job_status",
        "cancel_runtime_job": "library cancel_job", "device_catalog": "library catalog", "update_device_catalog": "library update_catalog"
    ]

    private func declared(_ list: ToolList) -> [String: Set<String>] {
        var result = [String: Set<String>]()
        for entry in DeviceEntries.entries {
            for name in entry.names(on: list) {
                let fields = entry.shape.limited(to: name).everything.filter { $0.isTaken(on: list) }
                result[name.name] = Set(fields.flatMap { $0.spellings(on: list).map(\.name) })
            }
        }
        return result
    }

    @Test func spellings() {
        let simulator = Self.simulator.mapValues { Set($0.split(separator: " ").map(String.init)) }
        let legacy = Self.legacy.mapValues { simulator[$0] ?? [] }
        for (list, expected) in [(ToolList.simulator, simulator), (.legacy, legacy)] {
            var actual = declared(list)
            #expect(Set(actual.keys) == Set(expected.keys))
            for (name, keys) in expected {
                #expect(actual[name] == keys, "\(name)")
                actual[name]?.insert("forgotten")
                #expect(actual[name] != keys)
            }
        }
    }
}
