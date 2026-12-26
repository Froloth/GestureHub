# 서드파티 고지

GestureHub에는 아래 오픈 소스 아이콘의 SVG 파일 일부와 mac-pilot·mac-computer-use에서 옮긴 설계와 코드가 들어 있습니다.
아이콘 파일은 `Sources/SimulatorPanel/Resources/Icons/<세트>/`에 있고, 원본을 고치지 않고 그대로 복사했습니다.

## Phosphor Icons

- 버전: @phosphor-icons/core 2.1.1
- 출처: https://github.com/phosphor-icons/core (npm: https://registry.npmjs.org/@phosphor-icons/core/-/core-2.1.1.tgz)
- 라이선스: MIT
- 쓰는 아이콘: arrow-clockwise-duotone arrow-clockwise arrow-line-up-duotone arrow-line-up arrow-square-in-duotone arrow-square-in arrows-clockwise-duotone arrows-clockwise arrows-out-simple-duotone arrows-out-simple crosshair-simple hand-grabbing-duotone hand-grabbing hand-pointing-duotone hand-pointing hand-swipe-right-duotone hand-swipe-right hand-tap-duotone hand-tap list-plus play-fill 

```
MIT License

Copyright (c) 2023 Phosphor Icons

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

## Lucide

- 버전: lucide-static 1.86.0
- 출처: https://github.com/lucide-icons/lucide (npm: https://registry.npmjs.org/lucide-static/-/lucide-static-1.86.0.tgz)
- 라이선스: ISC (Feather에서 온 일부 아이콘은 MIT)
- 쓰는 아이콘: aperture audio-waveform bell chevron-down chevron-left chevron-right chevron-up circle-dot circle-minus circle-plus disc-3 gallery-horizontal-end house lock play power search sliders-horizontal smartphone tv undo-2 volume-1 volume-2 wallet zap 

```
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

---

The following Lucide icons are derived from the Feather project:

airplay, alert-circle, alert-octagon, alert-triangle, aperture, arrow-down-circle, arrow-down-left, arrow-down-right, arrow-down, arrow-left-circle, arrow-left, arrow-right-circle, arrow-right, arrow-up-circle, arrow-up-left, arrow-up-right, arrow-up, at-sign, calendar, cast, check, chevron-down, chevron-left, chevron-right, chevron-up, chevrons-down, chevrons-left, chevrons-right, chevrons-up, circle, clipboard, clock, code, columns, command, compass, corner-down-left, corner-down-right, corner-left-down, corner-left-up, corner-right-down, corner-right-up, corner-up-left, corner-up-right, crosshair, database, divide-circle, divide-square, dollar-sign, download, external-link, feather, frown, hash, headphones, help-circle, info, italic, key, layout, life-buoy, link-2, link, loader, lock, log-in, log-out, maximize, meh, minimize, minimize-2, minus-circle, minus-square, minus, monitor, moon, more-horizontal, more-vertical, move, music, navigation-2, navigation, octagon, pause-circle, percent, plus-circle, plus-square, plus, power, radio, rss, search, server, share, shopping-bag, sidebar, smartphone, smile, square, table-2, tablet, target, terminal, trash-2, trash, triangle, tv, type, upload, x-circle, x-octagon, x-square, x, zoom-in, zoom-out

The MIT License (MIT) (for the icons listed above)

Copyright (c) 2013-present Cole Bemis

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

## mac-pilot (earlier MIT adoption)

- 출처: mac-pilot 플러그인 저장소(`mac-computer-use`·`simulator-pilot` 패키지를 담은 상위 저장소)
- 라이선스: MIT
- GestureHub에 옮긴 부분: 시뮬레이터 자원 예산·점유 감지·협력 넘김(`SimulatorBudget.swift`, `AgentCollaboration.swift`)의 설계,
  기능 기록표 형식(`docs/CAPABILITY_LEDGER.md`), 에이전트 스킬 구성(`skills/gesturehub/`). 코드는 Swift로 새로 썼습니다.

```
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

## mac-computer-use

- 출처: mac-pilot 저장소의 `mac-computer-use` 스킬과 MCP 서버
- 라이선스: MIT
- GestureHub에 옮긴 부분: Safari 없는 웹 인스펙터 프로토콜(`WebInspector.swift`), 센서 리플레이 타임라인 규칙과 스테이징
  (`SensorReplayStaging.swift`, `MacPilotReplay-` 접두사 호환), 실기기 iPhone·iPad·Apple Watch 입력과 암호화 XCTest 러너
  (`PhysicalDevice.swift`, `PhysicalXCTest.swift`, `PhysicalRunner/`), 시뮬레이터 AX 읽기·변경분·안내선
  (`SimulatorAccessibility.swift`, `SimBridgeAX`). 현장에서 확인된 동작을 바탕으로 Swift로 다시 구현했습니다.

```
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

## Packages/SensorReplay (GestureHub 안의 별도 MIT 패키지)

`Packages/SensorReplay`는 시험 앱이 넣어 쓰는 독립 Swift 패키지이며, 자체 라이선스 파일(`Packages/SensorReplay/LICENSE`, MIT,
Copyright (c) 2026 oozoofrog and GestureHub contributors, Copyright (c) 2026 BrickleRex)을 따릅니다. 타임라인·채널 설계는
위 mac-computer-use(BrickleRex, MIT)의 센서 리플레이 규칙에서 왔으므로 원저작권을 `LICENSE`에도 함께 남깁니다. 루트
`Package.swift`와 GestureKit은 이 패키지를 링크하거나 import하지 않습니다. GestureKit은 같은 타임라인 규칙을 따로 구현해 검증합니다.

## Packages/ViewInspector (GestureHub 안의 별도 MIT 패키지)

`Packages/ViewInspector`는 디버그 서명된 iOS 시뮬레이터 앱의 3D 뷰 계층 검사기이며, 자체 고지 파일
(`Packages/ViewInspector/NOTICE.md`, MIT, Copyright (c) 2026 oozoofrog, Copyright (c) 2026 BrickleRex)을 따릅니다.
mac-pilot 저장소의 `mac-computer-use` 스킬에 있던 시뮬레이터 뷰 계층 검사기를 옮겨 이름을 바꾸고, 호스트 연결
(`ViewInspectorHost`), 대상 허용 검사(`ViewTargetEligibility`), 프로세스 그룹 감시(`ProcessWatchdog`), 편집 기록
(`ViewEditLedger`)을 더했습니다. 위 두 MIT 저작권 고지와 허가 문구는 `NOTICE.md`에 그대로 있습니다.

- 루트 `Package.swift`는 이 패키지를 `GestureHub` 앱 타깃에만 링크합니다(메뉴 **기기 ▸ 3D 뷰 검사…**). GestureKit과
  `gesturectl`은 링크하거나 import하지 않습니다.
- `scripts/build-app.sh`는 리소스 번들(`ViewInspector_ViewInspector.bundle`, `view-capture` 도우미)과 `NOTICE.md`
  (`Contents/Resources/ViewInspector-NOTICE.md`)를 앱에 함께 넣습니다.
- 서드파티 의존성은 없습니다. 실행할 때 Xcode와 macOS에 들어 있는 도구(`xcrun`, `python3`, `lldb`, `debugserver`,
  `simctl`, `codesign`, `clang`, `swiftc`)를 쓰고, 이 도구들은 다시 배포하지 않습니다.

## 라이선스 경계

- GestureHub 전체(앱, gesturectl, GestureKit, SimBridge)는 GPL-3.0([LICENSE](LICENSE))입니다. 위 MIT 프로젝트에서 옮긴 부분은
  GPL-3.0과 함께 쓸 수 있으며, 원래 저작권 고지와 MIT 허가 문구를 이 문서에 그대로 남깁니다.
- `Packages/SensorReplay`는 GPL 코드에 의존하지 않는 MIT 패키지로 따로 배포합니다. 시험 앱이 이 SDK를 넣어도 GPL 의무가 생기지 않습니다.
- `Packages/ViewInspector`도 GPL 코드(GestureKit, 앱)에 의존하지 않는 MIT 패키지입니다. GPL-3.0인 `GestureHub.app`에
  링크하면 합친 앱은 GPL-3.0으로 배포되고, `NOTICE.md`를 함께 넣어야 합니다. 패키지 자체는 MIT 조건으로 따로 쓸 수 있습니다.

## mac-pilot 3.3.0

The complete [mac-pilot](https://github.com/Froloth/mac-pilot) tree at `a7c4c40` is now in `MacPilot/`. Its own code is distributed under GPL-3.0 as of 2026-12-12. Releases through 2.3.0 used the MIT license. The upstream mac-computer-use portions retain their MIT license and copyright shown above. See [MacPilot/NOTICE.md](MacPilot/NOTICE.md).

## FrolothBrowser

The automated Chrome engine, CLI and terminal browser came from [FrolothBrowser](https://github.com/Froloth/FrolothBrowser) through BrowserHub `59fc516`. Copyright (c) 2026 oozoofrog. FrolothBrowser had no license file. The imported code is distributed under GPL-3.0 (owner decision, 2026-12-12).

## TerminalUI

- Source: [Froloth/TerminalUI](https://github.com/Froloth/TerminalUI) (`TerminalUI` and `TerminalDriver`), imported with its Git history at `a9a501c`.
- Copyright (c) 2026 oozoofrog.
- TerminalUI had no license file. The imported code is distributed under GPL-3.0 (owner decision, 2026-12-23).

## Swiftail

- Source: [Swiftail](https://github.com/oozoofrog/Swiftail) at `76f1509`. See the [BSD-3-Clause license](Imported/Swiftail/LICENSE) and [third-party notices](Imported/Swiftail/THIRD-PARTY-NOTICES.md).

See also [ViewInspector attribution](Imported/GestureStageKit/NOTICE.md), [mac-pilot notices](MacPilot/NOTICE.md) and [BrowserHub notices](Imported/BrowserHub/THIRD_PARTY_NOTICES.md).
