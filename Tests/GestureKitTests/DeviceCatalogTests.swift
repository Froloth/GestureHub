import Testing
import Foundation
@testable import GestureCore
@testable import SimulatorEngine
@testable import GestureKit

private func tempStore() -> DeviceCatalogStore {
    DeviceCatalogStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-catalog-\(UUID().uuidString)"))
}

private func descriptor(_ family: String, type: String = "", name: String = "", model: String = "", runtime: String = "") -> DeviceDescriptor {
    DeviceDescriptor(productFamily: family, deviceTypeIdentifier: type, deviceTypeName: name, modelIdentifier: model, runtimeIdentifier: runtime)
}

@Test func builtinCatalogDecodesAndValidates() throws {
    let catalog = try DeviceCatalog.decode(Data(DeviceCatalog.builtinJSON.utf8))
    #expect(catalog.schemaVersion == DeviceCatalog.supportedSchemaVersion)
    #expect(catalog.revision >= 1)
    #expect(Set(catalog.families.map(\.family)) == ["phone", "pad", "watch", "tv", "vision"])
    #expect(catalog == DeviceCatalog.builtin)
    // 다시 인코딩해도 같은 카탈로그다(저장소 catalog.json을 만드는 경로).
    #expect(try DeviceCatalog.decode(DeviceCatalog.builtin.encoded()) == DeviceCatalog.builtin)
}

/// 카탈로그로 바꾸기 전 하드코딩과 같은 결과인지(크라운, 동작·카메라·사이드 버튼, 리모컨).
@Test func knownFamiliesKeepPreviousBehavior() {
    let c = DeviceCatalog.builtin
    let phone = c.resolve(descriptor("iPhone", type: "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro", name: "iPhone 17 Pro", model: "iPhone18,1"))
    #expect(phone.family == .phone)
    #expect(phone.button("action") == HIDUsage(page: 0x0B, usage: 0x2D))
    #expect(phone.button("camera") == HIDUsage(page: 0xFF00, usage: 0x66))
    #expect(phone.button("side") == nil)
    #expect(phone.crown == nil)
    #expect(!phone.remote)

    let pad = c.resolve(descriptor("iPad", name: "iPad Pro 13-inch (M5)"))
    #expect(pad.family == .pad)
    #expect(pad.buttons.isEmpty && pad.crown == nil && !pad.remote)

    let watch = c.resolve(descriptor("Apple Watch", name: "Apple Watch Series 11 (46mm)"))
    #expect(watch.family == .watch)
    #expect(watch.crown == CrownSpec(kind: .crown, press: HIDUsage(page: 0x0C, usage: 0x40)))
    #expect(watch.button("side") == HIDUsage(page: 0x0C, usage: 0x95))
    #expect(watch.button("action") == HIDUsage(page: 0xFF01, usage: 0x200))
    #expect(watch.button("camera") == nil)

    let tv = c.resolve(descriptor("Apple TV", name: "Apple TV 4K (3rd generation)"))
    #expect(tv.family == .tv)
    #expect(tv.remote)
    #expect(tv.buttons.isEmpty && tv.crown == nil)

    let vision = c.resolve(descriptor("Apple Vision", name: "Apple Vision Pro"))
    #expect(vision.family == .vision)
    #expect(vision.crown?.kind == .dial)
    #expect(vision.crown?.press == nil)
    #expect(vision.buttons.isEmpty)
}

@Test func familyMatchesPreviousHeuristicForKnownProductFamilies() {
    for (productFamily, typeName) in [("iPhone", "iPhone Duo"), ("iPad", "iPad mini (A20 Pro)"), ("Apple Watch", "Apple Watch Ultra 4 (49mm)"),
                                      ("Apple TV", "Apple TV 4K (4th generation)"), ("Apple Vision", "Apple Vision Pro"),
                                      ("iPhone", "iPod touch (7th generation)")] {
        let resolved = DeviceCatalog.builtin.resolve(descriptor(productFamily, name: typeName))
        #expect(resolved.family == DeviceFamily(productFamily: productFamily, typeName: typeName))
        #expect(resolved.matchedFamilyRule)
    }
}

@Test func duoProfileAddsHingeAndTwoDisplays() {
    let duo = DeviceCatalog.builtin.resolve(descriptor("iPhone", type: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo",
                                                       name: "iPhone Duo", model: "iPhone19,4"))
    #expect(duo.family == .phone)
    #expect(duo.profileIDs == ["iphone-duo"])
    #expect(duo.hinge == true)
    #expect(duo.displayCount == 2)
    #expect(duo.followLitDisplay)
    // 기기군 기본 버튼은 그대로 물려받는다.
    #expect(duo.button("action") != nil)
    #expect(duo.featureLabels.contains("힌지"))
}

@Test func watchUltraProfileMatchesByName() {
    let ultra = DeviceCatalog.builtin.resolve(descriptor("Apple Watch", name: "Apple Watch Ultra 3 (49mm)"))
    #expect(ultra.profileIDs == ["apple-watch-ultra"])
    let series = DeviceCatalog.builtin.resolve(descriptor("Apple Watch", name: "Apple Watch Series 11 (46mm)"))
    #expect(series.profileIDs.isEmpty)
}

/// 카탈로그에 없는 새 iPhone도 productFamily만으로 기본 조작을 바로 쓴다.
@Test func brandNewDeviceTypeGetsFamilyDefaults() {
    let newPhone = DeviceCatalog.builtin.resolve(descriptor("iPhone", type: "com.apple.CoreSimulator.SimDeviceType.iPhone-30-Ultra",
                                                            name: "iPhone 30 Ultra", model: "iPhone40,1"))
    #expect(newPhone.family == .phone)
    #expect(newPhone.matchedFamilyRule)
    #expect(newPhone.button("action") != nil && newPhone.button("camera") != nil)
    #expect(newPhone.hinge == nil) // 화면 수로 정한다.

    // productFamily 문자열이 바뀌어도 이름으로 기기군을 짐작해 기본값을 쓴다.
    let renamed = DeviceCatalog.builtin.resolve(descriptor("Apple Watch Ultra Family", name: "Apple Watch Ultra 9"))
    #expect(renamed.family == .watch)
    #expect(!renamed.matchedFamilyRule)
    #expect(renamed.crown?.kind == .crown)

    // 전혀 모르는 기기군은 터치만 쓰는 일반 기기로 둔다.
    let unknown = DeviceCatalog.builtin.resolve(descriptor("Apple Glasses", name: "Apple Glasses"))
    #expect(unknown.family == .unknown)
    #expect(unknown.touch)
    #expect(unknown.buttons.isEmpty && unknown.crown == nil && !unknown.remote)
}

@Test func matchRulesSupportGlobModelPrefixAndRuntimeRange() {
    var match = DeviceMatch(deviceType: ["com.apple.CoreSimulator.SimDeviceType.iPhone-*-Pro"])
    #expect(match.matches(descriptor("iPhone", type: "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro")))
    #expect(!match.matches(descriptor("iPhone", type: "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max")))
    match = DeviceMatch(model: ["iPhone19,"])
    #expect(match.matches(descriptor("iPhone", model: "iPhone19,4")))
    #expect(!match.matches(descriptor("iPhone", model: "iPhone18,1")))
    #expect(!match.matches(descriptor("iPhone")))
    match = DeviceMatch(productFamily: ["iPhone"], minRuntime: "27.0", maxRuntime: "27.9")
    #expect(match.matches(descriptor("iPhone", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-27-1")))
    #expect(!match.matches(descriptor("iPhone", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-26-5")))
    #expect(!match.matches(descriptor("iPhone", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-28-0")))
    #expect(!match.matches(descriptor("iPhone")))
    #expect(!DeviceMatch().matches(descriptor("iPhone")))
    #expect(DeviceMatch.glob("*Duo*", "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"))
    #expect(DeviceMatch.glob("iOS-2?-0", "ios-27-0"))
    #expect(!DeviceMatch.glob("iOS-2?-0", "iOS-27-1"))
    #expect(DeviceDescriptor.version(fromRuntimeIdentifier: "com.apple.CoreSimulator.SimRuntime.xrOS-27-2") == "27.2")
}

@Test func profilesMergeAndRemoveButtons() throws {
    let json = """
    {"schemaVersion":1,"revision":5,
     "families":[{"family":"phone","match":{"productFamily":["iPhone"]},
                  "capabilities":{"buttons":{"action":{"page":11,"usage":45},"camera":{"page":65280,"usage":102}}}}],
     "profiles":[
       {"id":"se","match":{"name":["SE"]},"capabilities":{"removeButtons":["action","camera"]}},
       {"id":"glasses","family":"vision","match":{"productFamily":["Apple Glasses"]},"capabilities":{"crown":{"kind":"dial"}}}
     ]}
    """
    let catalog = try DeviceCatalog.decode(Data(json.utf8))
    let se = catalog.resolve(descriptor("iPhone", name: "iPhone SE (3rd generation)"))
    #expect(se.buttons.isEmpty)
    #expect(se.profileIDs == ["se"])
    let glasses = catalog.resolve(descriptor("Apple Glasses", name: "Apple Glasses"))
    #expect(glasses.family == .vision)
    #expect(glasses.crown?.kind == .dial)
}

@Test func invalidCatalogsAreRejected() {
    #expect(throws: GestureHubError.self) { try DeviceCatalog.decode(Data("not json".utf8)) }
    #expect(throws: GestureHubError.self) {
        try DeviceCatalog.decode(Data(#"{"schemaVersion":99,"revision":9,"families":[],"profiles":[]}"#.utf8))
    }
    #expect(throws: GestureHubError.self) {
        try DeviceCatalog.decode(Data(#"{"schemaVersion":1,"revision":9,"families":[],"profiles":[{"id":"a","match":{},"capabilities":{}}]}"#.utf8))
    }
    #expect(throws: GestureHubError.self) {
        let dup = #"{"id":"a","match":{"name":["x"]},"capabilities":{}}"#
        _ = try DeviceCatalog.decode(Data(#"{"schemaVersion":1,"revision":9,"families":[],"profiles":[\#(dup),\#(dup)]}"#.utf8))
    }
    // 모르는 항목은 무시한다(새 카탈로그를 옛 앱이 읽을 수 있게).
    #expect((try? DeviceCatalog.decode(Data(#"{"schemaVersion":1,"revision":2,"families":[],"profiles":[],"future":true}"#.utf8))) != nil)
}

@Test func storeUsesNewerDownloadedCatalogAndFallsBackToBuiltin() throws {
    let store = tempStore()
    #expect(store.status.source == .builtin)
    var newer = DeviceCatalog.builtin
    newer.revision = DeviceCatalog.builtin.revision + 1
    newer.families.append(DeviceFamilyRule(family: "vision", label: "Apple Glasses",
                                           match: DeviceMatch(productFamily: ["Apple Glasses"]),
                                           capabilities: DeviceCapabilities(touch: true, crown: CrownSpec(kind: .dial))))
    let glasses = descriptor("Apple Glasses", name: "Apple Glasses")
    #expect(store.resolve(glasses).family == .unknown)

    let result = try store.install(data: newer.encoded())
    #expect(result == .updated(from: DeviceCatalog.builtin.revision, to: newer.revision))
    #expect(store.status.source == .downloaded)
    // 결과 캐시도 새 카탈로그로 바뀐다.
    #expect(store.resolve(glasses).family == .vision)
    #expect(store.resolve(glasses).familyLabel == "Apple Glasses")
    #expect(try store.install(data: newer.encoded()) == .unchanged(newer.revision))

    // 다시 열어도(앱 재시작) 캐시를 쓴다.
    let reopened = DeviceCatalogStore(directory: store.directory)
    #expect(reopened.status.revision == newer.revision)

    // 앱 기본값보다 오래된 카탈로그는 쓰지 않는다.
    var older = DeviceCatalog.builtin
    older.revision = 0
    #expect(try store.install(data: older.encoded()) == .olderThanBuiltin(remote: 0, builtin: DeviceCatalog.builtin.revision))
    #expect(store.status.source == .builtin)

    // 깨진 파일은 무시하고 기존 것을 유지한다.
    #expect(throws: GestureHubError.self) { try store.install(data: Data("{".utf8)) }
    #expect(store.status.source == .builtin)

    try store.install(data: newer.encoded())
    store.clearCache()
    #expect(store.status.source == .builtin)
    #expect(store.resolve(glasses).family == .unknown)
}

@Test func storeUpdatesFromFileURL() throws {
    let store = tempStore()
    var newer = DeviceCatalog.builtin
    newer.revision = 42
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("catalog-\(UUID().uuidString).json")
    try newer.encoded().write(to: file)
    #expect(try store.update(from: file) == .updated(from: DeviceCatalog.builtin.revision, to: 42))
    #expect(store.status.lastChecked != nil)
}

// MARK: 기기 라이브러리 파싱

@Test func parsesSimctlRuntimesAndDeviceTypes() throws {
    let runtimes = """
    {"runtimes":[
      {"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-27-0","name":"watchOS 27.0","version":"27.0","buildversion":"24R362",
       "platform":"watchOS","isAvailable":true,"supportedDeviceTypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Ultra-4-49mm"}]},
      {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-5","name":"iOS 26.5","version":"26.5","buildversion":"23F77",
       "platform":"iOS","isAvailable":true,"supportedDeviceTypes":[]},
      {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","name":"iOS 27.0","version":"27.0","buildversion":"24A434",
       "platform":"iOS","isAvailable":true,"supportedDeviceTypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"}]},
      {"identifier":"com.apple.CoreSimulator.SimRuntime.xrOS-27-2","name":"visionOS 27.2","version":"27.2","buildversion":"24N120",
       "platform":"xrOS","isAvailable":false}
    ]}
    """
    let list = try DeviceLibrary.parseRuntimes(Data(runtimes.utf8))
    #expect(list.map(\.name) == ["iOS 27.0", "iOS 26.5", "visionOS 27.2", "watchOS 27.0"])
    #expect(list[0].supportedDeviceTypes == ["com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"])
    #expect(list[2].platform == .visionOS && !list[2].isAvailable)
    #expect(DeviceLibrary.resolveRuntime("iOS 26.5", in: list)?.build == "23F77")
    #expect(DeviceLibrary.resolveRuntime("ios", in: list)?.identifier == "com.apple.CoreSimulator.SimRuntime.iOS-27-0")
    #expect(DeviceLibrary.resolveRuntime("iOS-26-5", in: list)?.version == "26.5")
    #expect(DeviceLibrary.resolveRuntime("vision", in: list) == nil) // 쓸 수 없는 런타임은 고르지 않는다.

    let types = """
    {"devicetypes":[
      {"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-Duo","name":"iPhone Duo","productFamily":"iPhone",
       "modelIdentifier":"iPhone19,4","minRuntimeVersionString":"27.1.0"},
      {"identifier":"com.apple.CoreSimulator.SimDeviceType.Apple-Glasses","name":"Apple Glasses","productFamily":"Apple Glasses",
       "modelIdentifier":"Glasses1,1","minRuntimeVersionString":"28.0.0"}
    ]}
    """
    let parsed = try DeviceLibrary.parseDeviceTypes(Data(types.utf8), store: tempStore())
    #expect(parsed[0].family == .phone && parsed[0].features.contains("힌지") && parsed[0].minRuntimeVersion == "27.1")
    #expect(parsed[1].family == .unknown && !parsed[1].knownFamily)
    #expect(DeviceLibrary.resolveDeviceType("iPhone Duo", in: parsed)?.identifier == "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo")
    #expect(DeviceLibrary.resolveDeviceType("iPhone-Duo", in: parsed) != nil)
    #expect(DeviceLibrary.resolveDeviceType("apple glasses", in: parsed) != nil)
}

@Test func parsesDownloadableIndexAndBuildsInstallCommands() throws {
    func entry(_ name: String, _ platform: String, _ version: String, _ build: String, archs: [String]?, method: String? = "mobileAsset",
               size: Int64 = 8_000_000_000) -> [String: Any] {
        var d: [String: Any] = ["name": name, "platform": platform, "category": "simulator", "contentType": "cryptexDiskImage",
                                "identifier": UUID().uuidString, "fileSize": size,
                                "simulatorVersion": ["version": version, "buildUpdate": build]]
        if let archs { d["architectures"] = archs }
        if let method { d["downloadMethod"] = method }
        return d
    }
    let index: [String: Any] = ["version": 2, "downloadables": [
        entry("iOS 27.2 Simulator Runtime", "com.apple.platform.iphoneos", "27.2", "24B114", archs: ["arm64", "x86_64"]),
        entry("iOS 27.2 Simulator Runtime", "com.apple.platform.iphoneos", "27.2", "24B114", archs: ["arm64"], size: 7_000_000_000),
        entry("iOS 27.3 beta Simulator Runtime", "com.apple.platform.iphoneos", "27.3", "24C5037i", archs: nil),
        entry("iOS 27.0 Simulator Runtime", "com.apple.platform.iphoneos", "27.0", "24A434", archs: nil),
        entry("iOS 17.0 Simulator Runtime", "com.apple.platform.iphoneos", "17.0", "21A328", archs: nil, method: nil),
        entry("visionOS 27.2 Simulator Runtime", "com.apple.platform.xros", "27.2", "24N120", archs: ["x86_64"]),
        entry("watchOS 27.2 Simulator Runtime", "com.apple.platform.watchos", "27.2", "24S118", archs: ["arm64"]),
    ]]
    let data = try PropertyListSerialization.data(fromPropertyList: index, format: .xml, options: 0)
    let list = try DeviceLibrary.parseDownloadableIndex(data, installedBuilds: ["24A434"], hostArchitecture: "arm64")
    #expect(list.map(\.build) == ["24C5037i", "24B114", "24A434", "24S118"])
    let ios272 = try #require(list.first { $0.build == "24B114" })
    #expect(ios272.architectures == ["arm64"] && ios272.fileSize == 7_000_000_000)
    #expect(ios272.name == "iOS 27.2")
    #expect(list.first { $0.build == "24C5037i" }?.isBeta == true)
    #expect(list.first { $0.build == "24A434" }?.isInstalled == true)
    #expect(DeviceLibrary.installCommand(for: ios272) ==
            ["/usr/bin/xcrun", "xcodebuild", "-downloadPlatform", "iOS", "-buildVersion", "24B114", "-architectureVariant", "arm64"])
    #expect(DeviceLibrary.installCommand(platform: .visionOS) == ["/usr/bin/xcrun", "xcodebuild", "-downloadPlatform", "visionOS"])
    #expect(DeviceLibrary.addImageCommand(path: "/tmp/a.dmg") == ["/usr/bin/xcrun", "simctl", "runtime", "add", "/tmp/a.dmg"])
    #expect(SimPlatform(name: "xros") == .visionOS && SimPlatform(identifier: "com.apple.platform.appletvsimulator") == .tvOS)
}

@Test(.watchdog) func parsesInstallProgressAndRunsJobs() async throws {
    #expect(LibraryJob.parseProgress("Downloading iOS 27.2 Simulator (24B114): 12.5% (1.0 GB of 8.3 GB)") == 0.125)
    #expect(LibraryJob.parseProgress("Progress: 100 %") == 1.0)
    #expect(LibraryJob.parseProgress("Downloading 24B114") == nil)
    #expect(LibraryJob.lines(in: "a 1%\rb 2%\r\nc\n") == ["a 1%", "b 2%", "c"])

    let dry = LibraryJob(command: DeviceLibrary.installCommand(platform: .iOS, build: "24B114"), dryRun: true)
    let dryResult = dry.runBlocking { _ in }
    #expect(dryResult.succeeded && dryResult.message.contains("xcodebuild -downloadPlatform iOS -buildVersion 24B114"))

    // 내려받기 출력과 같은 꼴을 내는 짧은 명령으로 진행률 읽기를 확인한다.
    // onUpdate는 출력 읽기 스레드와 종료 처리 스레드에서 불리므로 기록을 락으로 감싼다.
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var _fractions: [Double] = []
        private var _afterFinish = 0
        private var finished = false
        func record(_ u: LibraryJob.Update) {
            lock.withLock {
                if finished { _afterFinish += 1 }
                if u.finished { finished = true } else if let f = u.fraction { _fractions.append(f) }
            }
        }
        var fractions: [Double] { lock.withLock { _fractions } }
        var afterFinish: Int { lock.withLock { _afterFinish } }
    }
    let seen = Seen()
    let job = LibraryJob(command: ["/bin/sh", "-c", "printf 'Downloading: 10.0%% \\r'; sleep 0.2; printf 'Downloading: 55.5%% \\r'; sleep 0.2; echo done"])
    let result = job.runBlocking { seen.record($0) }
    #expect(result.succeeded)
    #expect(seen.fractions.contains(0.1) && seen.fractions.contains(0.555))
    // 끝난 뒤에는 진행 알림이 더 오지 않는다.
    try await Task.sleep(for: .milliseconds(100))
    #expect(seen.afterFinish == 0)

    let failing = LibraryJob(command: ["/bin/sh", "-c", "echo 'xcodebuild: error: nope' >&2; exit 3"])
    let failed = failing.runBlocking { _ in }
    #expect(!failed.succeeded && failed.message.contains("nope"))

    // The first update follows a successful launch. Cancel the child itself, without a shell or timer.
    let slow = LibraryJob(command: ["/bin/sleep", "120"])
    let began = ContinuousClock.now
    let cancelled = slow.runBlocking { update in
        if !update.finished { slow.cancel() }
    }
    let elapsed = began.duration(to: .now)
    var load = [Double](repeating: 0, count: 3)
    _ = getloadavg(&load, 3)
    print("Cancelled catalog job in \(elapsed), load \(load)")
    #expect(elapsed < .seconds(60))
    #expect(cancelled.cancelled && !cancelled.succeeded)
}
