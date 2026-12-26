# Third-Party Notices / 서드파티 고지

`GestureStageKit` (`SimulatorStageUI`, `ViewInspector`, and the `GestureStageKit` umbrella module) is distributed under the **GNU General Public License, version 3 (GPL-3.0)** ([LICENSE](LICENSE)) as part of the open-source GestureHub ecosystem.

The `ViewInspector` target (3D Metal view hierarchy inspector and `Resources/view-capture` LLDB/resident capture helper) was adapted from MIT-licensed work in the `mac-pilot` project and its `mac-computer-use` skill (`oozoofrog` and `BrickleRex`). The MIT License is compatible with GPL-3.0: MIT-licensed code may be combined into and distributed as part of a GPL-3.0 work provided the original copyright and permission notices are preserved. In accordance with the MIT License and Section 7 of the GNU General Public License v3.0, the original copyright and permission notices are retained verbatim below (and in [NOTICE.md](NOTICE.md)).

---

`GestureStageKit`(`SimulatorStageUI`, `ViewInspector`, 통합 `GestureStageKit` 모듈)은 오픈소스 GestureHub 생태계의 일부로서 **GNU 일반 공중 사용 허가서 버전 3(GPL-3.0)**([LICENSE](LICENSE))에 따라 배포됩니다.

`ViewInspector` 타깃(3D Metal 뷰 계층 검사기 및 `Resources/view-capture` 캡처 도우미)은 MIT 라이선스로 배포된 `mac-pilot` 프로젝트 및 `mac-computer-use` 스킬(`oozoofrog`, `BrickleRex`)에서 파생·개작되었습니다. MIT 라이선스는 GPL-3.0과 호환되며, MIT 라이선스 조건 및 GPL-3.0 제7조에 따라 원저작권 고지와 MIT 허가 문구를 아래(및 [NOTICE.md](NOTICE.md))에 원문 그대로 보존합니다.

## Upstream Attribution / 원저작물 출처

| Component / 구성 | Copyright / 저작권 | Original License / 원 라이선스 |
| --- | --- | --- |
| `ViewInspector` (`mac-pilot` port & GestureHub integration) | `Copyright (c) 2026 oozoofrog` | MIT |
| `ViewInspector` / `view-capture` (`mac-pilot` / `mac-computer-use` skill) | `Copyright (c) 2026 BrickleRex` | MIT |

## Preserved MIT License Notice (`ViewInspector`)

```text
MIT License

Copyright (c) 2026 oozoofrog

Copyright (c) 2026 BrickleRex

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Dependencies / 의존성

- `ViewInspector`: Zero third-party dependencies — links only Apple system frameworks (`Foundation`, `CoreFoundation`, `AppKit`, `SwiftUI`, `Metal`, `MetalKit`, `QuartzCore`, `ImageIO`, `UniformTypeIdentifiers`, `Security`, `simd`) and invokes developer tools bundled with macOS and Xcode (`xcrun`, `python3`, `lldb`, `debugserver`, `simctl`, `codesign`, `clang`, `swiftc`) at run time without redistributing them.
- `SimulatorStageUI` / `GestureStageKit`: Depends on [`GestureKit`](https://github.com/Froloth/GestureKit) (GPL-3.0) and links Apple frameworks (`AppKit`, `SwiftUI`, `SceneKit`, `Metal`, `QuartzCore`, `CoreImage`, `IOSurface`, `CryptoKit`).
