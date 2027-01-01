# GestureHub 기술 노트

앱 사용법과 소개는 [README](README.ko.md)에 있습니다. 이 문서는 동작 원리, 기기별 입력 경로, 관찰로 알아낸 사실과 한계를 모읍니다.
OS·Xcode·런타임별로 무엇이 확인됐고 무엇이 아직인지는 [기능 기록표](docs/CAPABILITY_LEDGER.md)에 있습니다.

## 구성 (멀티 저장소 GPL-3.0 아키텍처)

GestureHub는 호스트 앱과 엔진·UI 모듈을 분리해 외부 프로젝트에서도 SwiftPM으로 개별 모듈만 가져다 쓸 수 있는 **4개 오픈소스 저장소(모두 GPL-3.0)** 로 구성됩니다. 로컬 개발 시에는 상위 폴더의 `GestureHub.xcworkspace`(또는 `GESTUREKIT_PATH` / `GESTURESTAGEKIT_PATH`)로 로컬 패키지를 즉시 연결합니다.

| 저장소 / 구성 | 위치 | 하는 일 |
| --- | --- | --- |
| **GestureHub** (`GestureHub.app`) | `Froloth/GestureHub` (`Sources/GestureHub`) | macOS 26 네이티브 3단 시뮬레이터 허브(`NavigationSplitView`: 허브 사이드바 + 플로팅 조작 독 + 5탭 인스펙터), 메뉴바 상주(`--menubar`), 멀티 시뮬레이터 창·정렬(`WorkspaceCoordinator`), 테마(`ThemeStore`), 시나리오·테스트·접근성 감사 호스트 앱 |
| **GestureStageKit** (`SimulatorStageUI`, `ViewInspector`) | `Froloth/GestureStageKit` (`../GestureStageKit`) | 외부 macOS 앱에서도 그대로 임베딩 가능한 2D 멀티터치 `IOSurface` 미러(`ScreenView`), `.devicechrome` 베젤 렌더러, iPhone Duo 31-본 3D 힌지 스테이지(`Foldable3DStageView`), 제스처 프리뷰 및 무-TCC Metal 3D 뷰 계층 검사기(`ViewInspector`, `⇧⌥⌘I`) |
| **GestureKit** (9개 도메인 모듈 + `gesturectl`) | `Froloth/GestureKit` (`../GestureKit`) | `GestureCore` · `SimBridge` · `SimulatorEngine`(온디맨드 `SimHelperBuilder` 내장) · `SimulatorCoordination` · `SimulatorTurbo` · `PhysicalDeviceKit` · `WebInspectorKit` · `GestureAutomationServer` · `GestureKit`(엄브렐러) 및 `gesturectl` CLI / MCP v2 서버, `GestureLab`, `PhysicalRunner` |
| **SensorReplay** | `Froloth/SensorReplay` (`../SensorReplay`) | 시험 대상 iOS · watchOS · macOS 앱에 넣는 독립 GPL-3.0 5채널 센서 리플레이 SDK |
| **gesturectl-remote** | `GestureKit/scripts/gesturectl-remote`, `.cmd` | 외부 의존성 없는 Python 3.9+ 크로스플랫폼 원격 CLI 및 HTTP `/api/mcp` stdio 브리지(Linux·Windows·WSL·Docker 지원) |

GestureKit 안의 주요 모듈:

| 모듈 | 파일 | 하는 일 |
| --- | --- | --- |
| SimulatorTurbo | `SimulatorTurbo.swift` | `SimulatorFreezeManager`(`SIGSTOP`/`SIGCONT` 기반 CPU 0.0% 즉시 프리즈 및 `<10ms` 깨우기), 실시간 메모리·CPU·프로세스 텔레메트리, 생체인증(`biometric`), Apple Watch 페어링(`pair`)·손 제스처, 환경 일괄 설정(`env`), 그래픽 품질(`fidelity`), iPad/visionOS 포인터·트랙패드, HIG 접근성 감사(`ax audit`) |
| SimulatorTurboPro | `SimulatorTurboPro.swift`, `SimBridgeVision.m` | Apple Silicon CPU/GPU 고정 0.26초 Vision OCR(`ocr`, `ocr tap`), 프록시 없는 인프로세스 `URLSession` 네트워크 캡처·응답/장애 모킹(`SimNetInterceptor.dylib`, `net`), 내부 프로세스 트리(`ps`) 및 Speedscope/Gecko CPU 샘플링 프로파일러(`profile`), APFS Copy-on-Write 즉시 상태 스냅샷(`saved`), Mach-O `LC_UUID` `<5ms` 바이너리 지문 설치 캐시(`app-cache`) |
| GestureWebHub | `GestureWebHub.swift` | 내장 라이브 웹 허브(`gesturectl serve`), 제로카피 JPEG 브라우저 스트리밍과 멀티터치·힌지·키보드 원격 조작, 30분 만료형 읽기·조작 공유 링크, 원격 REST `/api/v1/exec` 및 HTTP `/api/mcp` JSON-RPC 엔드포인트 |
| SimBridgeAX | `Sources/SimBridge/SimBridgeAX.*`, `SimulatorAccessibility.swift` | AccessibilityPlatformTranslation을 `dlopen`해 앞 앱의 AX 트리 읽기, 클라이언트별 변경분, `axWait`·`axTap`·`axPerform`, 번호 안내선. 보호 값·보안 입력란은 숨김(fail-closed). main 스레드에서 부르지 않음 |
| SimulatorBudget | `SimulatorBudget.swift` | RAM·디스크로 정한 부팅 천장(Previews 한 칸 예약), `budget.json`, 다른 도구 점유 단서(임대·`ps`·claim 파일), 유휴 종료 |
| AgentCollaboration | `AgentCollaboration.swift` | `AgentIdentity`(Claude Code·Codex·Antigravity·Paseo·Orca), `handoffs.json`의 요청·거절·넘김·알림. 강제로 빼앗지 않음 |
| SessionPresence | `SessionPresence.swift` | lock-free 하트비트(`sessions/<id>-<pid>.json`), 프로세스 활동 상태(`idle`/`busy`/`waitingDevice`/`waitingBudget`), 죽은 PID·만료 정리 |
| WindowArranger / Launcher | `WindowArranger.swift`, `GestureHubLauncher.swift` | 멀티 창 격자·계단식 배치(`tileFrames`/`cascadeFrames`), MCP/CLI 시작 시 `--menubar` 자동 실행(시험·CI 환경 제외) |
| SimulatorXPC | `SimulatorXPC.swift` | sim2host XPC로 실제 힌지 각도 읽기(`liveHingeAngle`), vendor HID 장치 제어(접는 기기 회전) |
| SimulatorDiagnostics | `SimulatorDiagnostics.swift` | 앱 통합 로그, `--console-pty` 콘솔, devicectl 기능 표, 사진 넣기 |
| WebInspector | `WebInspector.swift` | Safari 없이 `webinspectord_sim` 소켓·USB lockdown으로 WKWebView 대상 목록·JS·이동·화면·콘솔·네트워크·쿠키. 비밀 값 가림 |
| SensorReplayStaging | `SensorReplayStaging.swift` | 센서 리플레이 타임라인 검증, 임대·보호 확인 뒤 앱 Documents에 올리고 되읽어 대조한 다음 `.ready` 생성 |
| PhysicalDevice | `PhysicalDevice.swift` | 실기기 목록·잠금·화면, UUID 허용(이름 거부), CoreDevice 원격 HID 입력(탭·쓸기·버튼·US 키). 잠금·가로 화면 입력 거부 |
| PhysicalXCTest | `PhysicalXCTest.swift` | AES-256-GCM 프레임으로 러너와 통신(USB 루프백, devicectl 파일 교환), describe·wait·tap·type |
| GestureMCPServer | `GestureMCPServer.swift` | MCP 서버 엔진(v2 도메인 도구 8개, `--legacy-tools` 41개). `gesturectl mcp`는 이 엔진을 부르기만 함 |

## 기기군별 조작

| 기기 | 화면 조작 | 기기 조작 | 보내는 방법 |
|---|---|---|---|
| iPhone·iPad | 손가락 N개 터치, 시스템 엣지 제스처 | 홈·잠금·측면·Siri·볼륨·Apple Pay, 동작 버튼(0x0B/0x2D), 카메라 제어(0xFF00/0x66), 방향, 흔들기 | Indigo 터치(대상 0x32), 버튼·HID(0x33) |
| iPhone Duo(접는 기기) | 안쪽·바깥쪽 화면 멀티터치 및 31-본 3D 스테이지 직접 레이캐스트 터치·트랙패드 핀치 줌 | 힌지 0~180°(닫힘·반쯤 펼침·펼침), 켜진 화면 자동 전환, 양면 듀얼 캡처, 현재 접힘 각도를 유지하는 기본 상태 복귀(`⌘0`) | 시뮬레이터 안 도우미 `GestureHubSimHelper`가 SpringBoard `SBSDisplayToolService` 호출 + `hinge-slider-control` XPC 센서 동기화; 3D 모델(`V68.usdz`)은 `SCNSkinner` 보존 평면 UV와 `IOSurface`→`MTLTexture` 공유 메모리 제로카피 바인딩 및 유휴 시 자동 정지하는 이벤트 기반 루프로 렌더링 |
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

- **입력 명령은 임대가 있어야 실행됩니다.** `--lease`(또는 `GESTUREHUB_LEASE`)가 없으면 명령이 끝날 때까지만 짧은 임대를 자동으로 잡고, 다른 쪽이 쓰는 중이면 `--wait`초(기본 30초) 동안 줄을 서서 기다립니다. 읽기만 하는 명령(`screenshot`, `list`, `displays`, `ax describe|wait`, `logs`, `caps`)과 시뮬레이터 입력이 아닌 명령(`budget`, `handoff`, `webinspector`, `physical`)은 임대를 잡지 않습니다. `ax tap|action`, `console`(앱을 다시 띄움), `photos`, 시뮬레이터 `sensor-replay`는 잡습니다.
- **명시 임대**: `gesturectl lease acquire --name "iPhone 17 Pro" --runtime "iOS 27.0" --purpose "로그인 시험" --json` → 받은 token을 이후 명령에 줍니다. 조건만 주면 빈 기기를 고르고, `--boot`는 꺼진 기기를 켜고, `--create`는 같은 종류의 새 기기(풀 기기)를 만듭니다. 다 쓰면 `lease release --lease <token>`.
- **자동 회수**: 임대는 만료 시각이 있고(기본 15분, 쓸 때마다 연장), 프로세스에 묶은 임대는 그 프로세스가 끝나면 바로 풀립니다(시작 시각까지 비교해 PID 재사용을 가림).
- **보호 기기**: `gesturectl protect --udid <UDID> --note "개인 작업용"`. 에이전트는 빌릴 수 없고, 사람은 앱에서 그대로 씁니다.
- **GestureHub 앱과 메뉴바**: `--menubar`로 시작하면 창 없이 메뉴바 아이콘으로 상주(`applicationShouldTerminateAfterLastWindowClosed = false`)하며, 활성 에이전트 세션·점유·FIFO 대기열·넘김 요청을 보여 주고 `새 시뮬레이터 창`/`부팅된 기기 모두 열기`/`나란히·계단식 정렬`로 멀티 창을 관리합니다. 사람이 조작하는 동안 사람 임대를 잡아 에이전트를 막고(조작이 20초 멈추면 풀림), 에이전트가 쓰는 기기는 화면 위에 "사용 중" 배너와 대기열 배지를 띄웁니다. `gesturectl sessions`, `gesturectl queue`, MCP `device sessions`로 세션·대기열을 조회할 수 있으며, 점유자에게는 `Queue:` 줄로 대기 에이전트를 알립니다.
- **자동 실행**: `gesturectl mcp`와 시뮬레이터 CLI 명령은 필요 시 `GestureHub.app --args --menubar`를 백그라운드로 실행합니다(`--no-app`, `GESTUREHUB_NO_AUTO_LAUNCH=1`, `XCTestConfigurationFilePath`, `GESTUREHUB_STATE_DIR`, `CI` 환경에서는 비활성).
- **자원 예산**: 기기를 켜기 전에 `SimulatorBudgetInspector`가 RAM·디스크 천장과 다른 도구(Xcode Previews, xcodebuild, 다른 에이전트 claim)의 점유를 확인하고, 꽉 찼으면 `LeaseError.budgetExceeded`로 거절합니다. `gesturectl budget`으로 봅니다.
- **협력 넘김**: 다른 에이전트가 쓰는 기기가 필요하면 `handoff request`(MCP `device handoff_request`)로 요청합니다. 주인은 알림을 받고 `handoff release`로 풀어 주거나 이유를 적어 `decline`합니다. 임대 기록에는 `AgentIdentity`(도구·제공자·프로젝트·세션)가 함께 남습니다.
- **MCP 서버**: `gesturectl mcp`(stdio). 아래 "MCP v2"를 보세요. 다른 세션이 빌린 token은 받지 않고, 세션이 끝나면 임대가 자동으로 풀립니다. Claude Code에 등록하는 예:

```bash
claude mcp add gesturehub -- /path/to/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## MCP v2

`gesturectl mcp`는 기본으로 도메인 도구 8개를 냅니다. 도구마다 `action`으로 하위 동작을 고릅니다.

| 도구 | action | 임대 |
| --- | --- | --- |
| `device` | list, acquire, release, lease_status, sessions, budget, handoff_request, handoff_decline, handoff_release, notices, displays, caps | acquire가 token을 줌 |
| `gesture` | tap, long_press, drag, swipe, pinch, rotate, edge_swipe, touch, vision_tap, vision_drag, vision_zoom, vision_hover, vision_camera | 필요 |
| `input` | button, control(hinge는 실제 각도를 돌려줌), type, keyboard_status, hardware_keyboard, toggle_keyboard, input_language, add_keyboard, orientation, shake | 필요 |
| `inspect` | screenshot(1배 JPEG, `guides`), describe(AX 변경분), wait, ax_action, logs(최대 15초) | 필요 |
| `app` | launch, terminate, install, open_url, location, push, privacy, status_bar, ui_get, ui_appearance, ui_content_size, ui_contrast, photos, scenario, sensor_replay | 필요 |
| `library` | runtimes, device_types, create_device, install_runtime, job_status, cancel_job, catalog, update_catalog | 없음 |
| `webinspector` | list, eval, navigate, reload, screenshot, console, network, cookies | 없음 |
| `physical` | list, allow, release, screenshot, tap, swipe, button, type, sensor_replay, xctest_start…xctest_stop | 연결마다 UUID 한 대 선택. 앱은 기기별 승인을 `revoke:true`까지 기억하고(재시작 뒤에도), 취소한 기기는 사람이 메뉴에서 다시 허용하거나 `undo_revoke:true`로 승인할 때까지 거부한다. 메뉴 막대와 기기 메뉴는 쓰이는 실기기의 에이전트·목적·남은 시간을 보이고 사용 중지와 다시 허용을 둔다. 작업 시간(`ttl_seconds`)과 목적(`purpose`)은 에이전트가 연결마다 정한다. 끝나면 `work_time_ended`이고, 다시 `allow`하면 사람에게 묻지 않고 이어 간다. XCTest 러너는 연결들이 정한 가장 늦은 끝까지 남는다. XCTest 자체는 러너를 시작 86400초 뒤에 끝낸다 |

프로토콜 규칙:
- 객체 결과는 `structuredContent`와 140자 이하 한 줄 요약(예: `booted=0, can_boot=true, …`, 배열은 개수)으로 돌려줍니다. 요약에 JSON을 다시 넣지 않습니다. AX 트리·로그처럼 글이 본체인 결과는 글만 보냅니다. `--legacy-tools`는 예전처럼 텍스트에 compact JSON(`sortedKeys`, 슬래시 이스케이프 없음)만 넣고, `gesturectl … --json`도 한 줄 compact JSON을 냅니다.
- `gesture`·`input`·`app launch|open_url`·`inspect ax_action`에 `describe: true`를 주면 0.25초 뒤 AX 변경분을 결과에 붙입니다. 화면을 보려면 스크린샷보다 이것을 먼저 씁니다.
- 다른 에이전트가 내 기기를 요청하면 시뮬레이터 도구 결과 끝에 `Handoff:` 줄이 붙습니다.
- `notifications/*`에는 답하지 않습니다. `tools/list` 크기는 compact JSON 기준 legacy 41개 14431바이트, v2 7771바이트(46.2% 작음)입니다.
- 실기기 호출은 전용 직렬 큐에서 돌립니다. 서버의 읽기 루프는 main 스레드 밖에서 돌고 main 런루프는 계속 돌아가므로, main 큐에서 초기화를 마치는 CoreDevice가 멈추지 않습니다.
- `--legacy-tools`는 예전 도구 41개(`list_devices` … `update_device_catalog`)를 이름 그대로 냅니다. 텍스트 JSON만 들여쓰기 없이 바뀌었습니다.

에이전트용 사용 안내는 [`skills/gesturehub/SKILL.md`](skills/gesturehub/SKILL.md)에 있습니다.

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

## 테스트 자동화 설계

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

## 고속 런타임 · 실기기급 3D 폴더블 스테이지 · 원격 웹 허브 (v2.1~v2.2)

1. **CPU 0.0% 즉시 프리즈(`SimulatorFreezeManager`)**: 부팅된 시뮬레이터의 `launchd_sim` 하위 프로세스 트리에 `SIGSTOP`/`SIGCONT`를 원자적으로 보내 메모리에 상주한 채 백그라운드 CPU 소모를 0.0%로 동결하고 10ms 안에 즉시 재개합니다. 종료 시나 조작 명령·기본 상태 복귀(`⌘0`) 실행 전에 자동으로 깨워 교착을 방지합니다.
2. **0.26초 Vision OCR(`SimBridgeVision.m`)**: 단발 CLI 프로세스에서 `VNRecognizeTextRequest` 기본 설정을 쓰면 Apple Neural Engine 그래프 컴파일로 약 27.4초가 소요됩니다. 연산 경로를 CPU/GPU로 고정하고 제로카피 프레임버퍼 이미지를 직접 전달해 Retina 전체 화면 한글·영문 텍스트 추출과 탭 좌표 계산을 **0.26초**(105배 단축)에 수행합니다.
3. **프록시 없는 인프로세스 네트워크 모킹(`SimNetInterceptor.dylib`)**: 외부 MITM 프록시나 루트 인증서 설치 없이 앱 실행 시 경량 인터셉터 dylib를 주입해 `URLSessionConfiguration`의 `protocolClasses` 앞에서 HTTP/HTTPS 요청·응답을 기록(`net log`)하고 상태 코드(503 등), 지연 시간(`--latency`), 네트워크 단절(`offline`·`timeout`·`dns`·`reset`·`tls`·`refused`)을 결정론적으로 시뮬레이션합니다.
4. **APFS CoW 스냅샷과 Mach-O `LC_UUID` 설치 캐시**: `saved`는 APFS Copy-on-Write(`cp -cR`)로 수 GB짜리 시뮬레이터 데이터 볼륨을 추가 블록 복사 없이 즉시 복제·복원합니다. `app-cache`는 `.app` 실행 파일과 프레임워크의 Mach-O `LC_UUID` 명령을 5ms 안에 읽어 변경되지 않은 재설치를 건너뜁니다.
5. **iPhone Duo 실기기급 3D 폴더블 스테이지(`Foldable3DView.swift`)**:
   - **렌더링·스키닝·제로카피 프레임버퍼**: RealityKit용 `V68.usdz`의 단일 R 채널 마스크를 `.rgbZero` 투명도로 복원하고 다중 사파이어 렌즈 굴절과 포스트 스키닝 법선 오프셋으로 1.1 µm 카메라 섬 Z-파이팅을 제거했습니다. `SCNSkinner`의 31개 뼈대 가중치를 보존한 채 평면 `[0..1]×[0..1]` UV를 재구성하고 노드를 `.clone()` 없이 직접 이동했으며, `0.047ms` 제로카피 `CGDataProvider` `CGImage` 래퍼와 `IOSurfaceGetSeed` 변경 감지로 내·외부 화면을 실시간 투사하고 꺼진 반대편 화면은 실제 다크 OLED 유리로 표시합니다.
   - **실시간 골격 본 스키닝 3D 해석적 레이캐스터(`raycast3DDevice`)와 3D 물리 측면 버튼**: SceneKit 내장 `SCNView.hitTest`는 `SCNSkinner`의 뼈대 변형을 반영하지 않고 바인드 포즈 메시만 검사해 접힌 각도(`0°~180°`)에서 화면 히트가 빗나가거나 뒷면을 관통하는 문제가 있었습니다. GestureHub v2.2는 매 프레임 `baseGeometryBindTransform × boneInverseBindTransforms[i] × bones[i].presentation.worldTransform` 스키닝 행렬을 직접 계산해 좌·우 메인 화면 날개(본 21·22)와 바깥 커버 화면(본 0)의 앞면 법선 쿼드 교차, 티타늄 백플레이트 OBB 차폐(뒷면 관통 터치 원천 차단), 4개의 3D 물리 측면·상단 티타늄 버튼(전원·잠금 `12/48`, 볼륨+ `12/233`, 볼륨- `12/234`, 카메라 제어 `0xFF00/0x66`) 클릭·길게 누르기를 정밀 판정합니다.
   - **3D 화면 투영 멀티터치 오버레이(`Fold3DTouchOverlayView`)와 1:1 위치 이동·정면 복귀**: 포커스 전에도 로컬 `.flagsChanged` 모니터로 `⌥` 키를 즉시 감지하고, 3D 스키닝 화면 표면을 `projectPoint`로 역투영해 `⌥` 대칭 점선 미리보기 원·핀치 중심점·`⌥⇧` 평행 이동 및 핀치 중심 이동·번호 터치 원(`1`, `2`, …)·궤적·고정 손가락(`model.pins`)·시스템 가장자리 하이라이트를 실시간으로 그립니다. 또한 켜진 화면 위 두 손가락 스크롤은 60Hz 앱 내부 스크롤로, 우클릭·휠·`⇧` 드래그/스크롤(및 하단 `위치 이동` 모드)은 카메라 FOV 기반 `worldUnitsPerPoint()` 1:1 기기 위치 이동으로 동작하며, **정면 복귀**(`⌥⌘0`·배경 더블클릭)와 **기본 상태**(`⌘0`)로 언제든 부드럽게 복귀합니다.
6. **가상머신 없는 크로스플랫폼 웹 허브(`GestureWebHub` + `gesturectl-remote`)**: `gesturectl serve`가 내장 HTTP 서버에서 실시간 스트리밍 UI, 30분 만료형 읽기·조작 공유 토큰, REST `/api/v1/exec`, 원격 JSON-RPC `/api/mcp`를 함께 제공합니다. Linux·Windows·WSL·Docker 환경에서는 Python 표준 라이브러리만 쓰는 `scripts/gesturectl-remote`(Windows `.cmd` 포함)로 원격 시뮬레이터 조작과 stdio MCP 브리지를 그대로 실행합니다.

## 한계와 주의

- Xcode의 **비공개 API**에 기대므로 Xcode가 업데이트되면 깨질 수 있습니다. 심볼은 실행 중에 찾고, 없으면 오류로 알립니다.
- N손가락(3개 이상) 메시지 형식은 Apple이 공개한 것이 아니라 관찰로 만든 것입니다. iOS 27.0 런타임에서 검증했고, 다른 런타임은 검증하지 않았습니다.
- UIKit의 `UIPinchGestureRecognizer`·`UIRotationGestureRecognizer`는 손가락 2개 기준이라, 3손가락 이상 핀치는 GestureLab에서 손가락 사이 거리 비율로 판정합니다.
- 시스템 엣지 제스처는 손을 뗄 때 속도가 있어야 완료됩니다(가장자리 스와이프 기본 곡선이 linear인 이유).
- iPhone Duo처럼 터치 화면이 둘인 기기는 터치를 지금 켜진 화면의 대상(`0x40000000 | screenID`)으로 보냅니다(`SimBridge.m` `touchTarget`). 시뮬레이터 안 SimulatorHID는 화면마다 `ScreenTouchService.<화면 UID>`를 만들고 이 대상으로 찾습니다. 기본 대상 0x32는 마지막에 만들어진 내장 터치 장치(Duo의 안쪽 화면)로만 가므로 바깥 화면에는 쓰지 않습니다. capabilities의 `hasDigitizer`가 없는 화면의 대상으로 보내면 backboardd가 죽으므로 확인 뒤에만 씁니다.
- 힌지 조작은 SpringBoard의 시험용 서비스를 쓰므로, 조작 뒤 10초 동안은 실제 힌지 값이 무시됩니다(testing lock).
- Vision Pro: 핀치 전에 시선이 약 0.3초 머물러야 탭으로 인식됩니다. 시점을 크게 바꾼 직후에는 창이 다시 그려지는 동안 첫 탭이 먹지 않을 수 있습니다. 끌기 방식 '창 따라가기'는 목록 스크롤이 느리고, '스크롤'은 창을 옮기면 커서보다 많이 움직입니다. 양손 회전은 확인하지 못했습니다.
- 실기기(iPhone·iPad·Apple Watch)는 `PhysicalDevice`·`PhysicalXCTest`로 다룹니다. CoreDevice 원격 HID 서비스와 페어링이 필요하고, 잠긴 기기·가로 화면 입력, iPad 원시 HID, Watch 키보드·버튼은 거부합니다. GestureHub에서 실제 하드웨어로 확인한 범위는 [기능 기록표](docs/CAPABILITY_LEDGER.md)를 보세요.
