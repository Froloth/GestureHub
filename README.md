# GestureHub

iOS 시뮬레이터에 **여러 손가락 제스처**를 편하게 보내고 검증하는 macOS 앱입니다.
Xcode에 들어 있는 DeviceHub를 분석해 같은 입력 경로를 쓰되, DeviceHub가 지원하지 않는
3손가락 이상 탭·드래그·핀치·회전, 제스처 설계·반복 실행, 녹화·재생, 자동 검증을 더했습니다.

| 구성 | 위치 | 하는 일 |
| --- | --- | --- |
| **GestureHub.app** | `Sources/GestureHub` | 화면 미러(기기 프레임 포함), 여러 손가락 직접 조작, 제스처, 시나리오, 테스트, 기기 조작 |
| **gesturectl** | `Sources/gesturectl` | 같은 엔진을 쓰는 명령줄 도구(스크립트·CI·에이전트용) |
| **GestureKit** | `Sources/GestureKit` | 제스처 계획, 실행기, 시나리오, 화면 비교, JUnit, XCUITest 내보내기, 몽키 테스트 |
| **SimBridge** | `Sources/SimBridge` | CoreSimulator·SimulatorKit 비공개 API를 실행 중에 불러오는 ObjC 계층 |
| **GestureLab** | `GestureLab/` | 시뮬레이터에 설치하는 검증용 iOS 앱(터치·인식된 제스처를 기록) |

## 빌드와 실행

```bash
./scripts/build-app.sh          # build/GestureHub.app, build/gesturectl 생성
./scripts/build-app.sh --open   # 만든 뒤 바로 실행
swift test                      # GestureKit 단위 테스트
.build/debug/GestureHub --ui-selftest   # 직접 조작 규칙 자체 시험(가짜 마우스 이벤트, GestureLab 필요)
```

- 필요 환경: macOS 26 이상, Xcode(검증: Xcode 27.2, iOS 27.0 런타임)
- Xcode 경로는 `DEVELOPER_DIR` → `xcode-select -p` 순서로 찾습니다.
- 앱 아이콘은 Icon Composer 형식(`Resources/AppIcon.icon`, 레이어별 SVG)입니다. 빌드할 때 `actool`이
  macOS 26 레이어 아이콘(`Assets.car`)과 이전 방식 대체본(`AppIcon.icns`)으로 컴파일합니다.
  Xcode의 Icon Composer로 열어 바로 고칠 수 있습니다.
- 앱은 ad-hoc 서명입니다. 다른 Mac에 배포하려면 Developer ID로 다시 서명하세요.

## 앱 사용법

1. 툴바 왼쪽 기기 메뉴에서 실행 중인 시뮬레이터를 고릅니다(꺼진 기기는 같은 메뉴에서 바로 부팅).
2. 가운데 화면을 마우스로 바로 조작하거나, 오른쪽 인스펙터에서 제스처·시나리오·테스트를 다룹니다.

### 직접 조작 (여러 손가락)

| 입력 | 결과 |
| --- | --- |
| **⇧ 클릭** | 그 자리에 손가락 고정(최대 10개). 고정 손가락을 ⇧클릭하면 빼고, ⇧드래그하면 옮김 |
| 드래그 (고정 손가락 있음) | 고정 손가락이 모두 함께 닿아 이동. 클릭만 하면 N손가락 탭, 두 번 클릭은 더블 탭 |
| ⌥ 드래그 (고정 손가락 있음) | 고정 손가락들의 중심을 기준으로 핀치·회전 |
| ⌘ 드래그 (고정 손가락 있음) | 고정 손가락은 누른 채 커서 손가락 하나만 더해 움직임(누르고 다른 손가락으로 스와이프) |
| Esc | 고정 손가락 모두 지우기 |
| 드래그 (고정 없음) | 왼쪽 팔레트의 손가락 수(⌘1~⌘5)만큼 나란히 터치 |
| ⌥ 누르고 있기 / ⌥ 드래그 | 닿을 위치를 미리 보여 주고, 화면 중심 기준 핀치·회전(옛 Simulator 방식) |
| ⌥⇧ 드래그 | 여러 손가락 평행 이동 |
| 가장자리에서 드래그 | 홈 인디케이터·알림 센터 같은 시스템 엣지 제스처(⌃로 끄기) |
| 트랙패드 | 핀치·회전은 2손가락, 스크롤은 한 손가락 드래그로 전달 |
| 우클릭 | 여기에 손가락 고정, 탭·길게 누르기, 제스처 시작점 지정, 좌표 복사 |
| 기기 프레임의 측면 버튼 | 볼륨·전원·동작 버튼, 누르고 있으면 길게 누르기 |
| 키보드 | 화면을 클릭한 뒤 입력하면 기기로 전달 |

위쪽 안내 문구가 지금 누른 조합키에 맞춰 무엇이 일어날지 알려 주고, 닿은 손가락은 번호와 궤적으로 표시됩니다.
왼쪽 도구 팔레트에서 **직접 터치 / 손가락 배치 / 제스처 위치 지정** 도구와 손가락 수를 고릅니다.

### 기기 프레임

- Xcode의 실제 기기 프레임(`/Library/Developer/DeviceKit/Chrome/*.devicechrome`)과 화면 모서리 마스크를 씁니다.
- 툴바의 프레임 버튼이나 ⇧⌘F로 켜고 끕니다. 앱이 가로로 돌면 미러와 프레임도 따라 돕니다.

### 인스펙터

- **제스처**: 9종 제스처를 고르고 값을 조절합니다. 화면에 손가락 경로가 미리 그려집니다.
- **시나리오**: 녹화한 직접 조작, 제스처, 버튼, 텍스트, 화면 확인, 스크린샷, 상태바 고정, 앱 다시 실행, 위치 등을 단계로 묶습니다.
- **테스트**: 시나리오 테스트 결과(기준·실제·차이 이미지), JUnit 저장, XCUITest 내보내기, 몽키 테스트, GestureLab 검증.
- **기기**: 하드웨어 버튼, 시스템 제스처, 방향·화면 모드, 키보드, URL·딥링크, 기록.

### 테마와 투명도

- 설정(⌘,) > **테마**에서 고릅니다. 기본 테마(시스템·라이트·다크)와 함께 Dracula, Nord, Solarized, One Dark, Gruvbox, Tokyo Night, Catppuccin, GitHub 같은 개발 도구 색 조합을 쓸 수 있습니다. 보기 메뉴 > 테마로 빠르게 바꿉니다.
- **테마 둘러보기**는 공개 테마 저장소 [bbdyno/gesturehub-themes](https://github.com/bbdyno/gesturehub-themes)의 `index.json`을 읽어 받기·업데이트·적용을 합니다. 파일(`.ghtheme`, `.json`)은 가져오기 단추, 끌어다 놓기, Finder에서 열기로도 넣습니다.
- **투명도**: 테마의 `translucency` 값(0~1)으로 기기 뒤 캔버스가 창 뒤로 비칩니다. 설정에서 테마 따르기·끔·약하게·강하게로 바꿀 수 있고, macOS의 "투명도 줄이기"가 켜져 있으면 끕니다.
- 테마 파일 형식과 만드는 법은 테마 저장소 README에 있습니다.

### 새 기기와 새 OS

- **바로 반영**: CoreSimulator의 기기 모음 알림을 받아, 기기를 만들거나 지우거나 이름을 바꾸거나 켜고 끄면 목록이 곧바로 바뀝니다. 새 런타임이 설치되면 기기 종류·런타임 목록도 다시 읽습니다(새로 고침 단추가 필요 없습니다).
- **기기 추가 창**(기기 > 기기 추가…, ⇧⌘N): 기기 종류와 런타임을 골라 새 기기를 만들고, 없는 런타임은 Apple에서 내려받습니다(`xcodebuild -downloadPlatform`, 진행률 표시, 중간에 취소). 미리 받아 둔 런타임 `.dmg`도 넣을 수 있습니다.
- **기기 카탈로그**: 기기마다 다른 조작(크라운, 동작 버튼, 카메라 제어, 힌지, 시선 입력 등)은 JSON 카탈로그로 정합니다. 앱에 기본 카탈로그가 들어 있고, [bbdyno/gesturehub-devices](https://github.com/bbdyno/gesturehub-devices)의 `catalog.json`이 더 새것이면 받아서 씁니다(하루 한 번, 또는 기기 추가 창 > 기기 카탈로그 > 지금 확인). 카탈로그에 없는 새 기기도 `productFamily`로 기기군을 정해 그 기기군의 기본 조작을 씁니다.
- CLI: `gesturectl runtimes [--available]`, `runtime install <ios|watchos|tvos|visionos> [--dry-run]`, `runtime add <파일.dmg>`, `devicetypes`, `create <이름> <기기 종류> <런타임> [--boot]`, `catalog show|update|resolve|validate`.
- MCP: `list_runtimes`, `list_device_types`, `create_device`, `install_runtime`, `runtime_job_status`, `cancel_runtime_job`, `device_catalog`, `update_device_catalog`.

## 테스트 자동화

### 조사 정리

| 도구 | 잘하는 것 | 빈틈 |
| --- | --- | --- |
| XCUITest | Xcode·CI 통합, 요소 기반 조작 | 좌표 제스처는 탭·드래그·2손가락 `pinch`/`rotate`/`twoFingerTap`까지. 3손가락 이상·시스템 엣지 불가 |
| Simulator.app / DeviceHub | 손으로 바로 조작 | 2손가락까지, 반복·기록·판정 없음 |
| idb·Maestro 같은 외부 도구 | 흐름 기술, CLI | 멀티터치 약함, 화면 비교는 별도 도구 |

GestureHub는 이 빈틈을 채우는 쪽으로 테스트 기능을 넣었습니다.

1. **화면 확인 단계(시각 회귀 테스트)**: 처음 실행할 때 기준 이미지를 저장하고, 다음부터 비교합니다.
   상태바 영역은 빼고 비교하며, 실패하면 기준·실제·차이 이미지와 실패 순간 화면을 `<시나리오>.results/`에 남깁니다.
   애니메이션이 끝나 화면이 멈출 때까지 기다린 뒤 찍습니다. 로그·시계처럼 매번 바뀌는 곳이 있으면
   `region`(화면 대비 비율 사각형)으로 비교할 영역만 지정합니다. 앱 실행 단계는 열리는 애니메이션이 끝날 때까지 기다려
   바로 뒤의 터치가 빠지지 않게 합니다.
2. **XCUITest 내보내기**: 시나리오를 XCTest Swift 코드로 바꿉니다. 옮길 수 없는 단계는 주석으로 표시합니다.
3. **CI 실행**: `gesturectl run`이 JUnit XML과 종료 코드를 내므로 Jenkins·GitHub Actions에 바로 붙습니다.
   `--all-devices`로 부팅된 모든 시뮬레이터에서 차례로 돌리고 기준 이미지는 기기별로 나눕니다.
4. **몽키 테스트**: 시드를 고정한 무작위 제스처(여러 손가락 포함)를 보내며 앱이 죽는지 봅니다.
   죽으면 그때까지의 제스처를 재현 시나리오로 저장하고 크래시 로그를 찾아 줍니다.
5. **테스트 환경 단계**: 상태바 고정(9:41), 앱 종료·실행, 위치, 푸시 알림, 권한 허용·취소.

```bash
G=build/gesturectl
$G example lab.json                                  # GestureLab 예제 테스트 시나리오
$G run lab.json --junit report.xml                   # 처음: 기준 이미지 저장, 이후: 비교
$G run lab.json --update-baselines                   # 기준 이미지 다시 저장
$G run lab.json --all-devices --junit report.xml     # 부팅된 모든 기기에서
$G export-xctest lab.json --bundle com.example.App --out LabUITests.swift
$G monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

앞으로 더 넣을 만한 것: 화면 요소(접근성 라벨) 기준으로 탭하기, 실행 중 화면 녹화(`simctl io recordVideo`)를 결과에 붙이기,
네트워크 상태 바꾸기, 실패 시 앱 로그 함께 저장.

## 기기군별 조작

| 기기 | 화면 조작 | 기기 조작 | 보내는 방법 |
|---|---|---|---|
| iPhone·iPad | 손가락 N개 터치, 시스템 엣지 제스처 | 홈·잠금·측면·Siri·볼륨·Apple Pay, 동작 버튼(0x0B/0x2D), 카메라 제어(0xFF00/0x66), 방향, 흔들기 | Indigo 터치(대상 0x32), 버튼·HID(0x33) |
| iPhone Duo(접는 기기) | 펼친 상태(안쪽 화면) 터치 | 힌지 0~180°(닫힘·반쯤 펼침·펼침), 켜진 화면 자동 전환 | 시뮬레이터 안 도우미 `GestureHubSimHelper`가 SpringBoard `SBSDisplayToolService` 호출 |
| Apple Watch | 터치 | 디지털 크라운 회전·누르기, 사이드 버튼(0x0C/0x95), Ultra 동작 버튼(0xFF01/0x200) | `IndigoHIDMessageForDigitalCrownEvent`, HID(0x33) |
| Apple TV | (터치 없음) | Siri Remote 방향·선택·뒤로·재생/일시정지·TV(홈) | 키보드 usage(Return 0x28, 화살표, Esc 0x29, Space 0x2C), 버튼 대상 0x15 |
| Apple Vision Pro | 클릭 = 보고 집기, 드래그 = 집어서 끌기, ⌥ 드래그 = 양손 핀치(확대·회전), ⌘ 드래그 = 시점 궤도 회전, ⌘⌥ 드래그 = 시점 이동 | 디지털 크라운 회전(몰입)·누르기(홈), 시점 이동·회전·처음으로, 끌기 방식(창 따라가기/스크롤) | 시선·손은 `PalomaCollection`(대상 302), 시점은 `PalomaPose`(대상 300). Xcode의 VisionDeviceKitExtension과 같은 0xC0바이트 메시지를 직접 만든다. 크라운은 `IndigoHIDMessageForDigitalDialEvent`(대상 0xC8). CLI `vision tap/drag/zoom/hover/camera` |

모든 기기에서 화면 모드(라이트·다크), 글자 크기(Dynamic Type), 대비 높이기를 지원하는 런타임이면 인스펙터·`gesturectl ui`·시나리오 단계로 바꿀 수 있습니다.
Watch·Vision Pro는 화면 위 스크롤이 크라운 회전으로 바뀝니다. HomePod은 Xcode에 시뮬레이터가 없어 지원 대상이 아닙니다.

**주의**: 기기가 모르는 Indigo 대상 값을 보내면 시뮬레이터의 backboardd가 assertion으로 죽습니다. 대상 값은 SimulatorKit이 실제로 쓰는 값만 씁니다.

## 키보드

| 기능 | 앱 | gesturectl / MCP | 동작 원리 |
|---|---|---|---|
| 입력 방식: Mac 키보드 / 화면 키보드 | 기기 탭 > 키보드, ⇧⌘K | `keyboard hardware on|off`, `set_hardware_keyboard` | CoreSimulator `setHardwareKeyboardEnabled:keyboardType:`(Mac 키보드 종류 함께 전달). 끄면 Shift를 한 번 보내 화면 키보드를 바로 띄움 |
| 화면 키보드 보이기·숨기기 | ⌘K, 아래 막대 키보드 버튼 | `keyboard toggle`, `toggle_software_keyboard` | Eject 키(0x0C/0xB8) |
| 입력 언어 보기·바꾸기 | 입력 언어 메뉴 | `keyboard`, `keyboard next`, `keyboard language ko|en|ja`, `set_input_language` | CoreSimulator `setKeyboardLanguage:`(Simulator 앱의 "Mac과 같은 키보드 언어 사용"과 같은 방법). 입력창 포커스와 상관없이 바뀜. 0.3초 뒤 `AppleKeyboardsSettingsChangedNotification`을 한 번 더 보내 확정하고, 전환 한 번에 약 1초 |
| 기기 키보드 추가·삭제 | 입력 언어 메뉴 > 키보드 추가·삭제 | `keyboard add|remove`, `add_keyboard` | 전역 설정 `AppleKeyboards` |
| Mac 한/영 전환 맞추기 | "Mac 입력 소스(한/영)에 맞추기" | | Mac 입력 소스 변경 알림을 받아 기기 입력 언어를 같은 언어로 맞춤. 이때 Caps Lock은 기기로 보내지 않음 |
| 글자 보내기 | 보낼 텍스트 | `type [--keys]`, `type_text`(mode) | 기본(auto): 영문·숫자·기호는 키(비밀번호 입력창도 됨), 한글·일본어·이모지 등은 UTF-8 붙여넣기. 처음에 한 번만 영문으로 맞추고 끝나면 되돌림. `--keys`/`mode=keys`는 한글도 두벌식 키로 치고 중간 전환은 Caps Lock(IME 조합 시험용) |

실험으로 확인한 주의점(iOS 27.0, Mac 부하 평균 20~50):
- `setKeyboardLanguage:`는 기기 안 CoreSimulatorBridge가 `KeyboardLastUsed`를 바꾸고 `AppleKeyboardsSettingsChangedNotification`을 보내는 방식입니다. 앱이 알림을 받았을 때 바뀐 값이 앱 쪽 설정 캐시에 아직 닿지 않았으면 앞 언어로 남습니다(3번에 1번꼴). 그래서 0.3초 뒤 같은 알림을 기기에 한 번 더 보내(`postDarwinNotification:`) 다시 읽게 합니다. 고친 뒤 연속 전환 24/24, 앱 UI 자체 시험 5회 연속 29/29.
- 설정 파일(`.plist`)의 `KeyboardLastUsed`는 몇 초 늦게 기록되거나 빠집니다. 화면 표시처럼 자주 읽는 곳은 파일과 GestureHub가 마지막으로 정한 언어(`~/Library/Application Support/GestureHub/coordination/keyboard-state.json`)를 쓰고, 글자 보내기 뒤 되돌릴 원래 언어는 기기 안 cfprefsd 값(`defaults read`, 0.2초)으로 정확히 읽습니다.
- `setKeyboardLanguage:`는 키 입력과 다른 경로라, 앱이 바쁘면 앞뒤 키와 순서가 바뀌거나 가끔 빠집니다. 그래서 문장 중간에는 쓰지 않습니다(auto는 처음 한 번만, keys는 중간 전환을 Caps Lock으로).
- Caps Lock을 길게 누른 것으로 받으면 iOS가 대문자 고정으로 처리합니다. 아주 짧게(8ms) 누르지만, 앱이 몹시 바쁘면 keys 방식은 가끔 틀릴 수 있습니다. 정확해야 하면 기본(auto)을 쓰세요.
- 붙여넣기가 반영되기 전에 키를 보내면 순서가 바뀝니다. 그래서 붙여넣은 뒤 잠깐 기다리고, 붙여넣을 글자 사이의 공백·기호는 붙여넣기에 합쳐 왕복을 줄입니다.
- `setKeyboardLanguage:`에 기기 목록에 없는 언어를 주면 그 키보드를 목록에 추가합니다. GestureHub는 목록에 있는 언어만 고릅니다.
- `simctl pbcopy`는 로캘이 없으면 Mac Roman으로 읽어 한글·이모지가 깨집니다. 모든 외부 명령을 UTF-8 로캘로 실행합니다.

## 여러 에이전트가 함께 쓰기 (기기 임대)

여러 에이전트(그리고 GestureHub를 쓰는 사람)가 같은 시뮬레이터를 동시에 조작하지 않도록 **기기 임대(lease)** 를 둡니다.
기록은 `~/Library/Application Support/GestureHub/coordination/registry.json` 한 파일이고, 바꿀 때마다 `flock`으로 잠가 프로세스 사이에서도 원자적입니다.

- **입력 명령은 임대가 있어야 실행됩니다.** `--lease`(또는 `GESTUREHUB_LEASE`)가 없으면 명령이 끝날 때까지만 짧은 임대를 자동으로 잡고, 다른 쪽이 쓰는 중이면 `--wait`초(기본 30초) 동안 줄을 서서 기다립니다. 화면 읽기(`screenshot`, `list`, `displays`)는 막지 않습니다.
- **명시 임대**: `gesturectl lease acquire --name "iPhone 17 Pro" --runtime "iOS 27.0" --purpose "로그인 시험" --json` → 받은 token을 이후 명령에 줍니다. 조건만 주면 빈 기기를 고르고, `--boot`는 꺼진 기기를 켜고, `--create`는 같은 종류의 새 기기(풀 기기)를 만듭니다. 다 쓰면 `lease release --lease <token>`.
- **자동 회수**: 임대는 만료 시각이 있고(기본 15분, 쓸 때마다 연장), 프로세스에 묶은 임대는 그 프로세스가 끝나면 바로 풀립니다(시작 시각까지 비교해 PID 재사용을 가림).
- **보호 기기**: `gesturectl protect --udid <UDID> --note "개인 작업용"`. 에이전트는 빌릴 수 없고, 사람은 앱에서 그대로 씁니다.
- **GestureHub 앱**: 사람이 조작하는 동안 사람 임대를 잡아 에이전트를 막고(조작이 20초 멈추면 풀림), 에이전트가 쓰는 기기는 화면 위에 "사용 중" 배너를 띄우고 조작을 막습니다. 배너의 "가져오기"로 확인을 거쳐 가져올 수 있습니다. 기기 메뉴에서 사용 현황·강제 해제·보호 지정을 합니다.
- **MCP 서버**: `gesturectl mcp`(stdio). 에이전트가 `acquire_device`로 빌리고 받은 token으로 `tap`, `swipe`, `screenshot`, `device_control`(힌지·크라운·리모컨 등), `set_appearance`, `run_scenario` 등 28개 도구를 씁니다. 다른 세션이 빌린 token은 받지 않고, 세션이 끝나면 임대가 자동으로 풀립니다. Claude Code에 등록하는 예:

```bash
claude mcp add gesturehub -- /path/to/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## DeviceHub 분석 결과 (REA)

`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`(Xcode 27.2, `com.apple.dt.Devices` 27.2)을 REA(Hopper 엔진 CLI)와
Mach-O 심볼·문자열·plist 분석으로 살펴봤습니다. 관찰한 사실과 추론을 나눠 적습니다.

**관찰**
- DeviceHub.app은 얇은 껍데기(`DevicesTrampoline`, `DeviceHub` 실행 파일)이고, 화면·입력은 `Xcode.app/Contents/SharedFrameworks/DeviceKit.framework`가
  담당합니다. 시뮬레이터는 `SimulatorDeviceKitPlugin`, 실기기는 `CoreDevicePopDeviceKitExtension` 플러그인으로 붙습니다.
- 입력은 CoreDevice의 HID 기능 프로토콜로 나갑니다. 터치는
  `HIDDigitizer.send(pointOne:pointTwo:eventType:edge:target:)` 하나뿐이라 **손가락이 최대 2개**입니다.
  그 밖에 `HIDButton`, `HIDKeyboard`, `HIDScroll`, `HIDPointer`, `UniversalHIDService`(원시 HID 리포트)가 있습니다.
- 맥 입력 처리(`DeviceKit.CaptureViewController`)는 mouseDown/Dragged/Up, `magnifyWithEvent:`, `rotateWithEvent:`, `scrollWheel:`,
  키보드를 다룹니다. 가장자리 판정은 `DigitizerState.detectEdge`, `FramebufferEdgeSwipeRegion`이 합니다.
- 시뮬레이터 안에서는 `com.apple.coredevice.dtuhidd` 데몬이 `com.apple.coredevice.feature.remote.hid.digitizer` 등 Mach 서비스를 받고,
  `IndigoDigitizerEvent`를 `VendoredUniversalHID.DigitizerEvent`로 바꿔 터치스크린 가상 서비스에 넣습니다.
- SimulatorKit에는 같은 일을 하는 레거시 경로가 있습니다. 문자열에 남은 시그니처
  `IndigoHIDMessageForMouseNSEvent(CGPoint *, CGPoint *, IndigoHIDTarget, NSEventType, NSSize, IndigoHIDEdge)`와
  `-[SimDeviceLegacyHIDClient sendWithMessage:freeWhenDone:completionQueue:completion:]`을 확인했고, REA 디컴파일로
  1손가락 0x160바이트, 2손가락 0x200바이트 메시지를 만든다는 것을 봤습니다.

**메시지 구조(바이트 덤프로 확인)**
- 헤더 0x20 + 페이로드 0xA0 × (손가락 수 + 1). `+0x1C`가 페이로드 개수, 0번은 손 전체 레코드(`0x00400002`), k번이 k번째 손가락.
- 이벤트 마스크 누름·뗌 3, 이동 4. 엣지 플래그는 상위 비트: 위 `0x02`, 왼쪽 `0x08`, 아래 `0x01`, 오른쪽 `0x04`
  (실험으로 확인. 아래 플래그는 위치와 상관없이 홈 인디케이터 제스처로 처리됨).

**추론과 검증**
- 구조가 손가락 수와 무관하게 일반화돼 있어, 같은 규칙으로 N손가락 메시지를 직접 조립했습니다.
  iOS 27.0 시뮬레이터에서 GestureLab으로 1~5손가락 탭·드래그·핀치를 실제로 확인했습니다(38/38 통과).
- 측면 버튼 HID: 볼륨 12/233·234, 전원 12/48, 동작 11/45, 홈 12/64(DeviceKit 프레임 정의에서 읽음, 볼륨·전원·동작은 실기 확인).

## 한계와 주의

- Xcode의 **비공개 API**에 기대므로 Xcode가 업데이트되면 깨질 수 있습니다. 심볼은 실행 중에 찾고, 없으면 오류로 알립니다.
- N손가락(3개 이상) 메시지 형식은 Apple이 공개한 것이 아니라 관찰로 만든 것입니다. iOS 27.0 런타임에서 검증했고, 다른 런타임은 검증하지 않았습니다.
- UIKit의 `UIPinchGestureRecognizer`·`UIRotationGestureRecognizer`는 손가락 2개 기준이라, 3손가락 이상 핀치는 GestureLab에서 손가락 사이 거리 비율로 판정합니다.
- 시스템 엣지 제스처는 손을 뗄 때 속도가 있어야 완료됩니다(가장자리 스와이프 기본 곡선이 linear인 이유).
- iPhone Duo의 바깥 화면(닫힘 상태)에는 아직 터치를 보낼 수 없습니다. SimulatorHID가 dtuhidd 활성 상태에서 바깥 화면 터치 서비스를 열지 않습니다(대상 0x40000001로 보내면 backboardd가 죽음). DeviceHub는 CoreDevice HID로 우회합니다.
- 힌지 조작은 SpringBoard의 시험용 서비스를 쓰므로, 조작 뒤 10초 동안은 실제 힌지 값이 무시됩니다(testing lock).
- Vision Pro: 핀치 전에 시선이 약 0.3초 머물러야 탭으로 인식됩니다. 시점을 크게 바꾼 직후에는 창이 다시 그려지는 동안 첫 탭이 먹지 않을 수 있습니다. 끌기 방식 '창 따라가기'는 목록 스크롤이 느리고, '스크롤'은 창을 옮기면 커서보다 많이 움직입니다. 양손 회전은 확인하지 못했습니다.
- 실기기(USB/무선 iPhone)는 지원하지 않습니다. 실기기 입력은 CoreDevice 원격 HID 서비스와 페어링 권한이 필요합니다.
