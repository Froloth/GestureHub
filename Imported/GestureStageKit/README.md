# GestureStageKit

**GestureStageKit** is a standalone, open-source macOS Swift Package (**macOS 15+**, **Swift 6.2**, **GPL-3.0**) that lets any macOS application embed GestureHub's 60fps zero-copy `IOSurface` Simulator screen mirror, Xcode `.devicechrome` bezel & hardware button renderer, 31-bone 3D foldable iPhone Duo stage, animated gesture preview canvas, and 3D Metal `ViewInspector` — completely decoupled from `GestureHub.app`'s `AppModel`.

**GestureStageKit**은 `GestureHub.app`의 `AppModel`에 의존하지 않고 어떤 macOS 앱에서든 60fps 제로카피 `IOSurface` 시뮬레이터 화면 미러, Xcode `.devicechrome` 베젤·측면 버튼 렌더러, 31-본 3D 폴더블 iPhone Duo 스테이지, 제스처 미리보기 캔버스, 그리고 3D Metal 뷰 계층 검사기(`ViewInspector`)를 즉시 임베딩할 수 있는 독립 오픈소스 Swift 패키지(**macOS 15+**, **Swift 6.2**, **GPL-3.0**)입니다.

---

## Products / 라이브러리 구성

| Product | Dependencies | Description / 설명 |
| --- | --- | --- |
| **`GestureStageKit`** | `SimulatorStageUI`, `ViewInspector` | Umbrella module (`@_exported import SimulatorStageUI` + `@_exported import ViewInspector`). / 두 모듈을 한 번에 가져오는 통합 엄브렐러 라이브러리. |
| **`SimulatorStageUI`** | `GestureKit`, `ViewInspector` | `ScreenView` (2D multi-touch IOSurface mirror), `Foldable3DStageView` (31-bone 3D foldable stage), `FoldControls`, `DeviceChrome`, `GesturePreviewThumbnail`, `AXInspectorModel`, Vision Pro driver, `StandaloneStageHost`, `SimulatorViewInspectorHost`. |
| **`ViewInspector`** | Apple frameworks only (`AppKit`, `Metal`, `MetalKit`, `Security`) | Zero-`GestureKit`-dependency 3D Metal view hierarchy inspector for debug-signed Simulator apps (`ViewInspectorIntegration`, `ViewCaptureSession`, `ViewCaptureResources`). |

---

## Installation / 설치 방법

Add `GestureStageKit` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Froloth/GestureStageKit.git", from: "1.0.0"),
],
targets: [
    .target(
        name: "MyMacApp",
        dependencies: [
            .product(name: "GestureStageKit", package: "GestureStageKit"),
        ]
    ),
]
```

> **Local Monorepo / 로컬 개발 오버라이드:**
> Set `GESTUREKIT_PATH=/path/to/GestureKit` in the environment to resolve `GestureKit` from a local checkout instead of GitHub.

---

## Quickstart (English)

### 1. Embed a 2D Multi-Touch Simulator in 5 Lines of SwiftUI

```swift
import SwiftUI
import GestureStageKit

struct SimulatorMirrorView: View {
    @StateObject private var stage = StandaloneStageHost(autoConnectFirstBooted: true)

    var body: some View {
        ScreenView(model: stage)
            .frame(minWidth: 460, minHeight: 880)
    }
}
```

### 2. Embed the 3D Foldable Stage & Hinge Bar (`iPhone Duo`)

```swift
import SwiftUI
import GestureStageKit

struct FoldableSimulatorView: View {
    @StateObject private var stage = StandaloneStageHost(autoConnectFirstBooted: true)

    var body: some View {
        VStack(spacing: 12) {
            if stage.isFoldable {
                Foldable3DStageView(model: stage)
                HStack { FoldControls(model: stage) }
            } else {
                ScreenView(model: stage)
            }
        }
    }
}
```

### 3. Open the 3D Metal `ViewInspector`

```swift
Button("Inspect 3D View Hierarchy") {
    stage.openViewInspector()
}
.disabled(!stage.canOpenViewInspector)
```

If your app does not link `GestureKit`, depend on `.product(name: "ViewInspector", package: "GestureStageKit")` alone and conform your own host object to `ViewInspectorHost`.

### 4. Custom Theming (`StageAppearance`)

`SimulatorStageUI` works out-of-the-box using `NSColor.controlAccentColor` and Xcode Simulator's translucent white touch indicators. Apps with custom theme engines can theme all stage overlays in one line:

```swift
StageAppearance.currentProvider = {
    StageAppearance(
        accentNSColor: .systemIndigo,
        touchMarkColor: .systemCyan
    )
}
```

---

## 빠른 시작 (한국어)

### 1. SwiftUI 5줄로 2D 멀티터치 시뮬레이터 임베딩하기

`StandaloneStageHost`를 사용하면 별도의 앱 모델 구현 없이 즉시 부팅된 시뮬레이터의 화면 미러링, 멀티터치(고정 손가락, `⌥` 핀치·회전, `⌘` 손가락 추가), 측면 하드웨어 버튼, Mac 키보드 포워딩, Apple Vision Pro 시선·핀치 조작을 사용할 수 있습니다.

```swift
import SwiftUI
import GestureStageKit

struct EmbeddedSimulatorView: View {
    @StateObject private var stage = StandaloneStageHost(autoConnectFirstBooted: true)

    var body: some View {
        ScreenView(model: stage)
    }
}
```

### 2. 커스텀 호스트 연동 (`SimulatorStageHost`)

자체 기기 임대(Lease)·시나리오 실행기·상태 모델을 가진 앱(예: `GestureHub.app`)은 모델에 `SimulatorStageHost` 프로토콜만 채택하면 `ScreenView`, `Foldable3DStageView`, `FoldControls`를 그대로 연결할 수 있습니다.

호스트에서 `trackpadModeRawValue`를 설정하면 두 스테이지가 트랙패드 접점을 받습니다. `seamless`는 화면 위 포인터를 기준으로 두 손가락 이상을 전달합니다. `focus`는 트랙패드 위치를 표시 화면에 매핑하며, 종횡비를 유지하며 화면 밖으로 매핑된 좌표는 가장자리로 제한합니다. `Esc`를 누르거나 창이 활성 상태를 잃으면 포인터가 복원되고 `exitTrackpadFocus()`가 호출됩니다. macOS가 먼저 처리하는 시스템 제스처는 앱의 포커스 캡처 중에도 동작할 수 있습니다. 호스트는 `submitTrackpadTouch(_:)`에서 연결과 임대 상태를 확인해 프레임을 승인할 수 있습니다.

```swift
@MainActor
final class MyWorkspaceModel: ObservableObject, SimulatorStageHost {
    // SimulatorStageHost 프로토콜 요구사항 구현 (대부분 기본 구현 제공)
}
```

---

## License & Third-Party Notices / 라이선스 및 고지

- **GestureStageKit** is distributed under the **GNU General Public License v3.0 (GPL-3.0)** — see [LICENSE](LICENSE).
- The `ViewInspector` target preserves the original MIT copyright and permission notices from `oozoofrog` and `BrickleRex` (`mac-pilot` / `mac-computer-use`) in accordance with GPL-3.0 Section 7 — see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [NOTICE.md](NOTICE.md).
