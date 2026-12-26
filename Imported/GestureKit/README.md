<div align="center">

# GestureKit

### Modular Swift SDK, CLI & MCP v2 Automation Engine for Apple Simulators & Physical Devices
### Apple 시뮬레이터 및 실기기 멀티터치 · 고속 런타임 · 에이전트 자동화를 위한 모듈형 Swift SDK & CLI/MCP 엔진

**English** · [한국어](#-한국어-안내)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureKit?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureKit/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-6e6e73?style=flat-square&logo=apple)](Package.swift)
[![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#gesturectl-cli--mcp-v2-server)

Companion Repositories: **[GestureHub](https://github.com/Froloth/GestureHub)** (macOS app) · **[GestureStageKit](https://github.com/Froloth/GestureStageKit)** (2D/3D stage UI & Metal ViewInspector) · **[SensorReplay](https://github.com/Froloth/SensorReplay)** (iOS/watchOS sensor SDK)

</div>

---

## Overview

`GestureKit` is the standalone automation engine powering **[GestureHub](https://github.com/Froloth/GestureHub)** and `gesturectl`. Lowered to **macOS 15+** with **zero `unsafeFlags`** and **zero UI app coupling**, any macOS tool, test harness, CI runner, or AI agent host can consume either individual domain modules or the full `GestureKit` umbrella directly via versioned Swift Package Manager URLs.

### Highlights

- **10-finger direct Indigo HID & spatial input**: True N-finger touch synthesis, system edge swipes, iPhone Duo dual-screen routing & live hinge XPC (`0°–180°`), Apple Watch Digital Crown, Apple TV remote, and Apple Vision Pro gaze/pinch (`Paloma`).
- **Turbo Simulator runtime**: `0.0%` CPU `SIGSTOP`/`SIGCONT` instant freeze (`<10 ms` thaw), `0.26 s` CPU/GPU-pinned Vision OCR (`ocr tap`), proxy-free in-process `URLSession` capture & failure mocking (`SimNetInterceptor.dylib`), APFS Copy-on-Write snapshots, `<5 ms` Mach-O `LC_UUID` install cache, and Speedscope/Gecko CPU sampling profiler.
- **Zero-script automatic `SimHelper` compilation**: `SimulatorEngine` bundles `SimHelper` sources in `Bundle.module` and compiles/signs `GestureHubSimHelper` and `SimNetInterceptor.dylib` on demand into `~/Library/Caches/GestureKit/simhelper-<sha256>/` whenever prebuilt app binaries are absent.
- **Multi-agent coordination & host budgets**: `flock`-backed device leases, dynamic device pools, host RAM/disk boot budgets (reserving capacity for Xcode Previews), external `xcodebuild` occupancy detection, and polite agent handoff.
- **Safari-free `WKWebView` & physical devices**: Inspect simulator/USB `WKWebView` targets directly with automatic secret redaction (`WebInspectorKit`), and drive physical iPhone, iPad, and Apple Watch devices over CoreDevice HID and AES-256-GCM encrypted `PhysicalRunner` (`PhysicalDeviceKit`).

---

## Products (9 Libraries + 1 Executable)

`GestureKit` is structured as a strict acyclic DAG so downstream packages link only what they need:

| Product | Kind | Dependencies | Responsibilities |
| --- | --- | --- | --- |
| **`GestureCore`** | Library | *(Apple frameworks only)* | Pure Swift N-finger gesture math, `TouchSequence`, curves, keyboard maps, scenario DSL, `WindowArranger`, and thread-safe `EngineEnvironment` registry |
| **`SimBridge`** | Library | `Foundation`, `AppKit`, `IOSurface` | Runtime `dlopen` Objective-C bridge for `CoreSimulator`, `SimulatorKit`, `AccessibilityPlatformTranslation`, and Vision Pro `Paloma` HID (zero `unsafeFlags`) |
| **`SimulatorEngine`** | Library | `GestureCore`, `SimBridge` | Simulator lifecycle, N-finger HID injection, foldable hinge & XPC, Vision Pro input, zero-copy `IOSurface` capture, AX tree/deltas, device catalog, and on-demand `SimHelperBuilder` |
| **`PhysicalDeviceKit`** | Library | `GestureCore` | Physical iPhone/iPad/Apple Watch discovery, per-session UUID guard, CoreDevice remote HID, and AES-256-GCM encrypted `PhysicalRunner` XCTest client |
| **`WebInspectorKit`** | Library | `GestureCore` | Safari-free `WKWebView` protocol over `webinspectord_sim` sockets & USB lockdown (JS eval, DOM, navigation, screenshots, console, network, cookies, secret redaction) |
| **`SimulatorCoordination`** | Library | `GestureCore`, `SimBridge`, `SimulatorEngine` | Multi-agent `LeaseStore`, `DevicePool`, `SimulatorBudgetInspector`, cooperative handoff (`AgentIdentity`), lock-free `SessionPresence`, and `SensorReplayStager` |
| **`SimulatorTurbo`** | Library | `GestureCore`, `SimBridge`, `SimulatorEngine`, `SimulatorCoordination` | `SimulatorFreezeManager` (0% CPU freeze), 0.26 s Vision OCR, proxy-free `URLSession` mocking, CPU profiler, APFS CoW snapshots, `LC_UUID` install cache, visual regression, JUnit, XCUITest export, monkey testing |
| **`GestureAutomationServer`** | Library | All 7 domain modules above | Token-efficient **MCP v2** server (`GestureMCPServer`, 8 domain tools + `--legacy-tools` 41 tools) and live Web Hub (`GestureWebHub` streaming, share links, `/api/v1/exec`, `/api/mcp`) |
| **`GestureKit`** | Library | All 8 libraries above | Umbrella target that `@_exported import`s every `GestureKit` module in one import |
| **`gesturectl`** | Executable | `GestureKit`, `SimBridge` | Full-featured CLI, JUnit test runner, live Web Hub server (`serve`), and stdio MCP v2 server (`mcp`) |

---

## SwiftPM Integration

Add `GestureKit` to your `Package.swift` (requires **macOS 15+** and **Swift 6.2 / Xcode 26+**):

```swift
dependencies: [
    .package(url: "https://github.com/Froloth/GestureKit.git", from: "2.3.1"),
]
```

### Option A: Selective Product Import (Minimal Footprint)

Link only the domain layers your tool needs — for example, pure Simulator gesture & AX control without Web Hub, MCP server, or physical device runners:

```swift
targets: [
    .executableTarget(
        name: "MySimTool",
        dependencies: [
            .product(name: "GestureCore", package: "GestureKit"),
            .product(name: "SimulatorEngine", package: "GestureKit"),
        ]
    ),
]
```

```swift
import GestureCore
import SimulatorEngine

let controller = DeviceController()
let booted = try controller.bootedDevices()
if let sim = booted.first {
    // 3-finger swipe up — SimHelper binaries compile & cache automatically if needed!
    let spec = GestureSpec.swipe(direction: .up, fingers: 3)
    try await Runner.perform(spec, on: sim.udid)
}
```

### Option B: Full `GestureKit` Umbrella Import

```swift
targets: [
    .target(
        name: "MyAgentHost",
        dependencies: [
            .product(name: "GestureKit", package: "GestureKit"),
        ]
    ),
]
```

```swift
import GestureKit

// Install SimulatorTurbo auto-thaw hooks when using freeze + foldable hinge commands together
SimulatorFreezeManager.installEngineHooks()
```

### Customizing `EngineEnvironment`

External apps and daemons can isolate state directories, device pool naming, localization, and companion-app launching without touching `~/Library/Application Support/GestureHub`:

```swift
import GestureCore

let env = EngineEnvironment.shared
env.stateDirectoryOverride = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/MyAutomationApp", isDirectory: true)
env.poolDevicePrefix = "MyApp Pool"
env.localeProvider = { Locale(identifier: "en") }
env.companionAppAutoLauncher = nil // Disable automatic GestureHub.app --menubar launch
```

### Zero-Script On-Demand `SimHelper` Compilation

When invoking foldable hinge control (`GestureHubSimHelper`) or proxy-free in-process network mocking (`SimNetInterceptor.dylib`), `SimHelperBuilder` automatically:
1. Checks prebuilt bundle locations first (`0 ms` when packaged inside an app bundle).
2. Otherwise compiles and ad-hoc signs the helper from `SimulatorEngine`'s embedded `Resources/SimHelper` sources using `xcrun --sdk iphonesimulator clang`, caching the result atomically under `~/Library/Caches/GestureKit/simhelper-<sha256>/`.

No manual post-install build scripts are required for SwiftPM consumers.

---

## `gesturectl` CLI & MCP v2 Server

Build and run `gesturectl` directly from this repository:

```bash
swift build -c release --product gesturectl
.build/release/gesturectl list
.build/release/gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5
.build/release/gesturectl ax describe
.build/release/gesturectl ocr tap "Continue"
.build/release/gesturectl freeze && .build/release/gesturectl thaw
.build/release/gesturectl serve --port 8080 --lan
```

Register `gesturectl` as an **MCP v2** server (8 action-multiplexed tools: `device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`):

```bash
claude mcp add gesturekit -- /path/to/gesturectl --owner my-agent mcp
```

For Linux, Windows (`.cmd`), WSL, or Docker hosts without local Xcode, start the hub with `gesturectl serve --lan --token T` and use `scripts/gesturectl-remote --url http://<mac-host>:8080 --token T ...`. A hub without a token accepts only localhost and 127.0.0.1 as its host name. Agent workflow references live in [`skills/gesturehub/SKILL.md`](skills/gesturehub/SKILL.md) and runtime verification notes in [`docs/CAPABILITY_LEDGER.md`](docs/CAPABILITY_LEDGER.md).

---

## 🇰🇷 한국어 안내

`GestureKit`은 **[GestureHub](https://github.com/Froloth/GestureHub)** 와 `gesturectl`의 핵심 엔진을 외부 macOS 15+ 앱·테스트 도구·에이전트 플랫폼에서 그대로 가져다 쓸 수 있도록 분리한 **모듈형 Swift 패키지(GPL-3.0)** 입니다.

### 왜 독립 패키지로 분리했나요?

- **`unsafeFlags` 완전 제거**: `SimBridge`의 불필요한 `unsafeFlags`를 제거하여 버전 태그 기반 원격 SwiftPM 의존성(`.package(url: "https://github.com/Froloth/GestureKit.git", from: "2.3.1")`)을 즉시 선언할 수 있습니다.
- **macOS 15+ 지원**: macOS 26 전용 API를 사용하는 `GestureHub.app` UI 계층과 분리되어 macOS 15 이상 모든 호스트에서 빌드·실행됩니다(2D/3D 시뮬레이터 화면 뷰와 Metal `ViewInspector` UI가 필요하면 **[GestureStageKit](https://github.com/Froloth/GestureStageKit)** 을 함께 사용하세요).
- **9개 도메인 라이브러리 분할**: 순수 제스처 수학·설정(`GestureCore`), 런타임 프레임워크 브리지(`SimBridge`), 시뮬레이터 엔진(`SimulatorEngine`), 실기기 제어(`PhysicalDeviceKit`), Safari 없는 웹 인스펙터(`WebInspectorKit`), 다중 에이전트 임대·예산·핸드오프(`SimulatorCoordination`), 0% CPU 프리즈·0.26초 OCR·무프록시 네트워크 모킹(`SimulatorTurbo`), MCP v2 및 라이브 웹 허브(`GestureAutomationServer`), 통합 우산 모듈(`GestureKit`) 중 필요한 타깃만 골라 링크할 수 있습니다.
- **스크립트 없는 `SimHelper` 자동 빌드**: 앱 번들 밖에서 SwiftPM 라이브러리로만 링크해도 `SimHelperBuilder`가 `Bundle.module`에 내장된 소스로부터 `GestureHubSimHelper`와 `SimNetInterceptor.dylib`를 최초 실행 시 자동 컴파일·서명하여 `~/Library/Caches/GestureKit/`에 캐시합니다.
- **`EngineEnvironment` 격리 설정**: 상태 저장 경로(`stateDirectoryOverride`), 풀 기기 이름 접두사(`poolDevicePrefix`), 로캘(`localeProvider`), 동반 앱 자동 실행(`companionAppAutoLauncher = nil`)을 호스트 앱에 맞게 자유롭게 재정의할 수 있습니다.

### 빌드 및 테스트

```bash
swift build
swift test
```

---

## License / 라이선스

`GestureKit` and `gesturectl` are distributed under the **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)**.
Upstream MIT attributions (`mac-pilot` by `oozoofrog`, `mac-computer-use` by `BrickleRex`) are preserved in **[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)**.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV, and Vision Pro are trademarks of Apple Inc. GestureKit is not affiliated with Apple.
