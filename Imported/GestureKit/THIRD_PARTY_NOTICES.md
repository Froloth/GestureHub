# Third-Party Notices / 서드파티 고지

`GestureKit` and `gesturectl` are distributed under the **GNU General Public License, version 3 (GPL-3.0)** ([LICENSE](LICENSE)).

Portions of the architecture, protocol contracts, and operational behaviors in `GestureKit` were adapted and re-implemented in Swift and Objective-C from the MIT-licensed projects `mac-pilot` and `mac-computer-use` below. In compliance with the MIT License and Section 7 of the GNU General Public License v3.0, the original copyright and permission notices are preserved verbatim in this file.

---

`GestureKit`과 `gesturectl`은 **GNU 일반 공중 사용 허가서 버전 3(GPL-3.0)**([LICENSE](LICENSE))에 따라 배포됩니다.

아래 MIT 라이선스 프로젝트인 `mac-pilot` 및 `mac-computer-use`에서 설계와 프로토콜·동작 규칙을 옮겨 Swift와 Objective-C로 다시 구현했습니다. MIT 라이선스 조건 및 GPL-3.0 제7조에 따라 원저작권 고지와 MIT 허가 문구를 이 문서에 그대로 남깁니다.

---

## 1. mac-pilot

- **Source / 출처**: `mac-pilot` plugin repository (parent repository of `mac-computer-use` and `simulator-pilot`)
- **License / 라이선스**: MIT
- **Adapted in GestureKit / 옮긴 부분**:
  - Simulator resource budget, external-tool occupancy detection, and cooperative agent handoff (`Sources/SimulatorCoordination/SimulatorBudget.swift`, `Sources/SimulatorCoordination/AgentCollaboration.swift`)
  - Capability ledger format (`docs/CAPABILITY_LEDGER.md`)
  - Agent skill structure (`skills/gesturehub/`)
  - Rewritten cleanly in Swift (`코드는 Swift로 새로 썼습니다`).

```text
MIT License

Copyright (c) 2026 oozoofrog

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

---

## 2. mac-computer-use

- **Source / 출처**: `mac-computer-use` skill and MCP server from the `mac-pilot` repository
- **License / 라이선스**: MIT
- **Adapted in GestureKit / 옮긴 부분**:
  - Safari-free Web Inspector protocol (`Sources/WebInspectorKit/WebInspector.swift`)
  - Sensor replay timeline validation rules and atomic staging (`Sources/SimulatorCoordination/SensorReplayStaging.swift`, `MacPilotReplay-` prefix compatibility)
  - Physical iPhone, iPad, and Apple Watch CoreDevice HID input and encrypted XCTest runner (`Sources/PhysicalDeviceKit/PhysicalDevice.swift`, `Sources/PhysicalDeviceKit/PhysicalXCTest.swift`, `PhysicalRunner/`)
  - Simulator Accessibility tree reading, per-client deltas, and numbered screenshot guides (`Sources/SimulatorEngine/SimulatorAccessibility.swift`, `Sources/SimBridge/SimBridgeAX.*`)
  - Re-implemented in Swift and Objective-C based on field-verified runtime behavior (`현장에서 확인된 동작을 바탕으로 Swift와 Objective-C로 다시 구현했습니다`).

```text
MIT License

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

---

## License Boundary & Dependencies / 라이선스 경계 및 의존성

- All targets in `GestureKit` (`GestureCore`, `SimBridge`, `SimulatorEngine`, `PhysicalDeviceKit`, `WebInspectorKit`, `SimulatorCoordination`, `SimulatorTurbo`, `GestureAutomationServer`, `GestureKit`, and `gesturectl`) are licensed under **GPL-3.0** ([LICENSE](LICENSE)).
- `GestureKit` has zero third-party package dependencies. At runtime it uses standard Apple frameworks, Xcode's locally installed Simulator/CoreDevice frameworks, and developer tools shipped with macOS and Xcode (`xcrun`, `simctl`, `devicectl`, `clang`, `codesign`), none of which are redistributed here.
