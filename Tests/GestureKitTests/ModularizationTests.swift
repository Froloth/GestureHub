import Foundation
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import PhysicalDeviceKit
@testable import WebInspectorKit
@testable import SimulatorCoordination
@testable import SimulatorTurbo
@testable import GestureAutomationServer
@testable import GestureKit

@Suite("SimHelperBuilder On-Demand Compilation")
struct SimHelperBuilderTests {
    @Test func buildsSimHelperAndNetInterceptorFromBundleModuleIntoTempCache() throws {
        let sourceDir = try #require(SimHelperBuilder.bundledSourceDirectory)
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: sourceDir.appendingPathComponent("main.m").path))
        #expect(fm.fileExists(atPath: sourceDir.appendingPathComponent("entitlements.plist").path))
        #expect(fm.fileExists(atPath: sourceDir.appendingPathComponent("net_interceptor.m").path))

        let hash = try SimHelperBuilder.fingerprint(sourceDirectory: sourceDir)
        #expect(hash.count == 8)
        #expect(hash.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) })

        let tempCacheRoot = fm.temporaryDirectory.appendingPathComponent("gesturekit-simhelper-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempCacheRoot) }

        let built = try SimHelperBuilder.ensureBuilt(cacheRoot: tempCacheRoot, sourceDirectory: sourceDir)
        #expect(built.directory.lastPathComponent == "simhelper-\(hash)")
        #expect(built.isComplete)
        #expect(fm.isExecutableFile(atPath: built.simHelper.path))
        #expect(fm.fileExists(atPath: built.netInterceptorDylib.path))

        // Verify codesign on both compiled simulator artifacts.
        _ = try Shell.run("/usr/bin/codesign", ["--verify", built.simHelper.path])
        _ = try Shell.run("/usr/bin/codesign", ["--verify", built.netInterceptorDylib.path])

        // Resolver with allowPrebuilt: false reuses the cached artifacts immediately.
        let resolvedHelper = try SimHelperBuilder.resolveSimHelper(allowPrebuilt: false, cacheRoot: tempCacheRoot)
        let resolvedDylib = try SimHelperBuilder.resolveNetInterceptorDylib(allowPrebuilt: false, cacheRoot: tempCacheRoot)
        #expect(resolvedHelper.standardizedFileURL == built.simHelper.standardizedFileURL)
        #expect(resolvedDylib.standardizedFileURL == built.netInterceptorDylib.standardizedFileURL)
    }
}

@Suite("EngineEnvironment Configuration & Hooks", .serialized)
struct EngineEnvironmentTests {
    /// A hidden app (`open -j`) shows no question, no guide and no tutor. Without `-g` it would take the front.
    @Test func startsTheAppInTheBackgroundAndNotHidden() {
        let words = EngineEnvironment.launchArguments("/Applications/GestureHub.app")
        #expect(words == ["-g", "-a", "/Applications/GestureHub.app", "--args", "--menubar"])
    }

    @Test func stateDirectoryOverrideAppliesAcrossModules() throws {
        let env = EngineEnvironment.shared
        let previousOverride = env.stateDirectoryOverride
        defer { env.stateDirectoryOverride = previousOverride }

        let customState = FileManager.default.temporaryDirectory
            .appendingPathComponent("gesturekit-env-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: customState, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: customState) }

        env.stateDirectoryOverride = customState
        #expect(env.stateDirectory == customState)
        #expect(env.coordinationDirectory == customState.appendingPathComponent("coordination", isDirectory: true))
        #expect(LeaseStore.defaultDirectory == customState.appendingPathComponent("coordination", isDirectory: true))
        #expect(DeviceCatalogStore.defaultDirectory == customState.appendingPathComponent("Devices", isDirectory: true))
        #expect(VisionCameraStore.directory == customState.appendingPathComponent("Vision", isDirectory: true))
        #expect(PhysicalRunnerRegistration.defaultURL(watch: false) == customState.appendingPathComponent("physical-runner-ios.json"))
        #expect(!GestureHubLauncher.shouldAutoLaunch(environment: [:]))

        let reg = PhysicalRunnerRegistration(configuration: "/tmp/test.xctestrun", platform: "iOS", runner: "Runner")
        try JSONEncoder().encode(reg).write(to: PhysicalRunnerRegistration.defaultURL(watch: false))
        let phone = PhysicalDeviceInfo(identifier: UUID(), name: "Test iPhone", platform: .iPhone)
        let loaded = try PhysicalRunnerRegistration.load(for: phone)
        #expect(loaded == reg)
    }

    @Test func poolPrefixLocaleAndLifecycleHooksAreConfigurable() {
        let env = EngineEnvironment.shared
        let prevPrefix = env.poolDevicePrefix
        let prevLocale = env.localeProvider
        let prevBefore = env.beforeSimulatorCommand
        let prevLauncher = env.companionAppAutoLauncher
        let prevBundleID = GestureHubLauncher.bundleIdentifier
        let prevAppName = GestureHubLauncher.appName
        defer {
            env.poolDevicePrefix = prevPrefix
            env.localeProvider = prevLocale
            env.beforeSimulatorCommand = prevBefore
            env.companionAppAutoLauncher = prevLauncher
            GestureHubLauncher.bundleIdentifier = prevBundleID
            GestureHubLauncher.appName = prevAppName
        }

        env.poolDevicePrefix = "CustomSDK Pool"
        let generatedName = DevicePool.poolDeviceName(deviceTypeName: "iPhone 17 Pro", index: 1)
        #expect(generatedName == "CustomSDK Pool iPhone 17 Pro #1")
        #expect(DevicePool.isPoolDeviceName(generatedName))
        #expect(DevicePool.isPoolDeviceName("GestureHub Pool iPhone 17 Pro #1"))
        #expect(!DevicePool.isPoolDeviceName("My Personal iPhone"))

        env.localeProvider = { Locale(identifier: "ja_JP") }
        #expect(AppLocale.current.identifier == "ja_JP")

        final class Box: @unchecked Sendable {
            var observedUDID: String?
            var launched = false
        }
        let box = Box()
        env.beforeSimulatorCommand = { udid in box.observedUDID = udid }
        env.beforeSimulatorCommand?("SIM-123")
        #expect(box.observedUDID == "SIM-123")

        SimulatorFreezeManager.installEngineHooks()
        #expect(env.beforeSimulatorCommand != nil)

        env.companionAppAutoLauncher = nil
        #expect(env.companionAppAutoLauncher == nil)
        env.companionAppAutoLauncher = { box.launched = true }
        env.companionAppAutoLauncher?()
        #expect(box.launched)

        GestureHubLauncher.bundleIdentifier = "com.example.Companion"
        GestureHubLauncher.appName = "ExampleCompanion"
        #expect(env.companionAppBundleIdentifier == "com.example.Companion")
        #expect(env.companionAppName == "ExampleCompanion")
    }
}
