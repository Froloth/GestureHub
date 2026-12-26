<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub 아이콘">

# GestureHub

### 시뮬레이터를 손가락으로 다루듯.

Xcode 시뮬레이터에 **진짜 멀티터치**를 보내고 **통합 시뮬레이터 허브**로 전체 기기를 관리하는 macOS 앱입니다.<br>
10손가락 제스처, iPhone Duo 3D 힌지 스테이지, 0% CPU 즉시 프리즈, 0.26초 Vision OCR, 무프록시 네트워크 모킹은 물론,<br>
브라우저와 Linux·Windows 원격 CLI·MCP v2 자동화까지 한곳에 담았습니다.

[English](README.md) · **한국어** · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![최신 버전](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=%EC%B5%9C%EC%8B%A0&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#설치)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 도메인 도구 8개](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ai-에이전트와-mcp)
[![기여자](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&label=%EA%B8%B0%EC%97%AC%EC%9E%90&color=ff8a5c)](#기여자)

**[홈페이지](https://froloth.github.io/GestureHub/ko/)** · **[사용 설명서](https://froloth.github.io/GestureHub/ko/guide/)** · **[블로그](https://froloth.github.io/GestureHub/ko/blog/)** · **[내려받기](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[기술 노트](ARCHITECTURE.md)** · **[기능 기록표](docs/CAPABILITY_LEDGER.md)** · **[테마](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="GestureHub 메인 창. 가운데 iPhone 화면과 왼쪽 도구 막대, 오른쪽 인스펙터에서 핀치 제스처를 설정하는 모습">
</picture>

</div>

<br>

## 왜 GestureHub인가

Xcode의 기기 창과 Simulator는 손가락 **두 개**까지입니다. XCUITest의 좌표 제스처도 두 손가락 핀치·회전에서 멈춥니다.
GestureHub는 Xcode와 같은 입력 경로를 일반화해 손가락 수 제한을 없애고, 사람이 하던 조작을 반복·기록·판정할 수 있게 만들었습니다.

|  | Simulator · 기기 창 | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| 3손가락 이상 탭·스와이프·핀치 | - | - | **✓** (최대 10개) |
| 시스템 가장자리 제스처 | ✓ | - | **✓** |
| 마우스로 여러 손가락 직접 조작 | 2개까지 | - | **✓** |
| 녹화·재생, 시나리오 | - | 코드로 | **✓** |
| 시각 회귀 테스트(기준 이미지 비교) | - | - | **✓** |
| CLI · CI(JUnit) | - | ✓ | **✓** |
| AI 에이전트용 MCP 서버(AX 트리·WebInspector·핸드오프) | - | - | **✓** |
| CPU 0% 즉시 프리즈(&lt;10ms) · APFS 즉시 스냅샷 · 5ms 설치 캐시 | - | - | **✓** |
| 0.26초 Vision OCR · 무프록시 `URLSession` 네트워크 모킹 · CPU 프로파일러 | - | - | **✓** |
| iPhone Duo 3D 힌지 스테이지 · 위치 이동 · 정면 복귀(`⌥⌘0`) · 기본 상태(`⌘0`) | 일부 | - | **✓** |
| 가상머신 없는 Linux · Windows · 웹 브라우저 원격 제어 &amp; MCP | - | - | **✓** |
| 실제 iPhone · iPad · Apple Watch 자동화 | - | ✓ | **✓** (HID · XCTest) |
| Vision Pro 시선·집기·양손 핀치 | ✓ | 일부 | **✓** |

## 주요 기능

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ 여러 손가락을 마우스로
⇧클릭으로 손가락을 꽂아 두고 끌면 모두 함께 움직입니다. ⌥는 핀치·회전, ⌘는 한 손가락만 따로. 트랙패드 핀치·회전도 그대로 두 손가락이 됩니다.

### 🎯 9가지 정밀 제스처
탭, 길게 누르기, 드래그, 스와이프, 핀치, 회전, 핀치·회전, 가장자리, 끌어 놓기. 반지름·각도·시간·속도 곡선을 숫자로 맞추고 경로를 미리 봅니다.

### ⏺️ 녹화하고 다시 실행
직접 조작을 그대로 녹화해 시나리오로 만들고, 제스처·버튼·글자 입력·화면 확인·상태바 고정·위치를 한 흐름으로 묶습니다.

### 🧭 AX 트리 · 웹 인스펙터 · 센서 리플레이
시뮬레이터 접근성(AX) 트리를 변경분(delta)으로 읽고 요소별 동작·번호 안내선 스크린샷을 지원합니다. Safari 없이 `WKWebView`를 검사(민감 정보 자동 마스킹)하고, MIT 라이선스 `SensorReplay` SDK로 5채널 센서 타임라인을 재생합니다.

</td>
<td width="50%" valign="top">

### 🧪 테스트·진단·고속 런타임을 한자리에서
CPU 0% 즉시 프리즈(`freeze`), APFS Copy-on-Write 스냅샷(`saved`), 5ms 미만 바이너리 지문 캐시(`app-cache`), 0.26초 Vision OCR 텍스트 탭(`ocr tap`), 프록시 없는 `URLSession` 네트워크 캡처·장애 모킹(`net`), Speedscope CPU 프로파일러(`profile`), HIG 접근성 자동 감사(`ax audit`), JUnit·XCUITest·몽키 테스트까지 한곳에 담았습니다.

### 🥽 3D 폴더블부터 Vision Pro·실기기·원격 웹 허브까지
iPhone Duo 31-본 3D 힌지 스테이지(0.05ms 제로카피 화면, 본 스키닝 3D 레이캐스트, `⌥`·`⌥⇧` 멀티터치 손가락 원 투영, 3D 물리 측면 버튼, 1:1 기기 위치 이동, `⌥⌘0` 정면 복귀·`⌘0` 기본 상태 복귀, 양면 캡처), iPhone·iPad 버튼, Watch 크라운·페어링, TV 리모컨, Vision Pro 시선·집기, 실기기 CoreDevice HID·암호화 XCTest 러너는 물론, 내장 웹 허브(`serve`)와 `gesturectl-remote`로 Linux·Windows·브라우저에서도 시뮬레이터를 바로 다룹니다.

### 🤖 에이전트 친화 MCP v2와 자원 예산
8개 도메인 도구 기반 MCP v2(스키마 48% 축소, 구조화 JSON+한 줄 요약, 1배 JPEG, `--legacy-tools`로 기존 41개 유지), 호스트 RAM·디스크 기반 부팅 예산, 외부 도구 감지, 협력 핸드오프를 제공합니다.

### 🎨 손에 익은 색으로
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. 테마는 JSON 하나라 직접 만들어 나눌 수 있습니다.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Dracula 테마의 시나리오 탭">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Catppuccin Latte 테마의 기기 탭">
</div>

## 설치

1. **[GestureHub.dmg 내려받기](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. DMG를 열고 GestureHub를 응용 프로그램 폴더로 끌어 놓습니다.
3. 시뮬레이터를 하나 켜고 GestureHub를 실행합니다. 꺼진 기기는 툴바의 기기 메뉴에서 바로 켤 수 있습니다.

처음 쓰신다면 [사용 설명서](https://froloth.github.io/GestureHub/ko/guide/)에서 화면 조작부터 시나리오, `gesturectl`·MCP 연결까지 차례로 볼 수 있습니다.

> [!NOTE]
> **필요 환경**: macOS 26 이상, Apple Silicon Mac, Xcode와 시뮬레이터 런타임(Xcode 27.3에서 검증).
> 앱은 Developer ID로 서명하고 Apple 공증을 받았습니다. Xcode의 시뮬레이터 프레임워크를 직접 쓰기 때문에 App Store 대신 여기서 배포합니다.
> 앱 화면은 16개 언어를 지원하고 Mac의 언어 설정을 따릅니다. 설정 > 일반에서 직접 고를 수도 있습니다.

## 직접 조작

가운데 화면을 마우스나 트랙패드로 바로 다루면 그 동작이 시뮬레이터에 멀티터치로 들어갑니다. 위쪽 안내줄이 지금 누른 조합키로 무엇이 일어날지 알려 주고, 닿은 손가락은 번호와 궤적으로 보입니다.

| 입력 | 결과 |
| --- | --- |
| **드래그** | 왼쪽 도구 막대의 손가락 수(⌘1~⌘5)만큼 나란히 터치 |
| **⇧ 클릭** | 그 자리에 손가락 고정(최대 10개). 고정한 손가락을 ⇧클릭하면 빼고, ⇧드래그하면 옮김 |
| 드래그 *(고정 손가락 있음)* | 고정한 손가락이 모두 함께 이동. 클릭만 하면 N손가락 탭 |
| **⌥ 드래그** | 핀치·회전(고정 손가락이 있으면 그 중심 기준) |
| **⌘ 드래그** *(고정 손가락 있음)* | 고정 손가락은 누른 채 커서 손가락만 움직임 |
| **⌥⇧ 드래그** | 여러 손가락 평행 이동 |
| 가장자리에서 드래그 | 홈 인디케이터, 알림 센터 같은 시스템 제스처(⌃로 끄기) |
| 트랙패드 | 핀치·회전은 두 손가락, 스크롤은 한 손가락 끌기 |
| 우클릭 | 손가락 고정, 탭·길게 누르기, 제스처 시작점 지정, 좌표 복사 |
| 키보드 | 화면을 클릭한 뒤 입력하면 기기로 전달(한글 포함) |
| Esc | 고정 손가락 모두 지우기 |
| **우클릭 드래그 · ⇧ 스크롤** *(3D Duo)* | 3D 기기 모델 위치를 1:1로 자유롭게 이동(하단 3D 바의 **위치 이동** 모드에서도 일반 드래그·스크롤로 이동) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** 3D 정면 시점 복귀 · **⌘0** 현재 접힘 각도는 유지한 채 방향·3D 회전과 위치·줌·고정 손가락·프리즈를 기본 상태로 초기화 |

개발 빌드에서 트랙패드 멀티터치를 지원하는 스테이지를 연결하면 툴바, 오른쪽 조작 독, **조작 → 트랙패드**에서 모드를 고를 수 있습니다. **심리스**는 시뮬레이터 화면 위에서 시작한 손가락 입력을 전달합니다. 포인터가 화면을 벗어나면 Mac에서 다시 쓸 수 있습니다. **포커스**는 트랙패드 전체를 시뮬레이터 화면에 맞춥니다. **Esc** 또는 **⇧⌥⌘T**를 눌러 빠져나올 수 있습니다. 창이 포커스를 잃거나 화면이 잠기면 포커스가 풀립니다. 에이전트가 기기를 빌린 동안에는 트랙패드 입력이 차단됩니다. 앱은 마지막으로 선택한 **끔** 또는 **심리스**를 기억합니다.

macOS가 먼저 처리하는 시스템 제스처는 앱에서 전부 가로챌 수 없습니다. 그런 제스처가 화면을 전환하면 포커스가 풀립니다. 트랙패드를 떼거나 연결을 바꾼 뒤에는 손가락을 새로 올려 입력을 시작하세요.

**Vision Pro**: 클릭은 보고 집기, ⌥ 드래그는 양손 핀치, ⌘ 드래그는 시점 궤도 회전, ⌘⌥ 드래그는 시점 이동, 스크롤은 디지털 크라운입니다.

## 명령줄과 CI

앱 안에 같은 엔진을 쓰는 `gesturectl`이 들어 있습니다(`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # 세 손가락으로 위로 쓸기
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # 다섯 손가락으로 오므리기
gesturectl ax describe                                   # 접근성(AX) 트리 또는 변경분 조회
gesturectl ax tap --label "Sign In"                      # AX 라벨·식별자·역할로 요소 탭
gesturectl ax audit                                      # 44pt 터치 영역·라벨 누락 등 HIG 접근성 자동 감사
gesturectl ocr tap "Sign In"                             # 0.26초 Vision OCR 화면 텍스트 추출 및 즉시 탭
gesturectl freeze && gesturectl thaw                     # CPU 0% 즉시 프리즈 및 <10ms 깨우기
gesturectl saved save clean-auth                         # APFS Copy-on-Write 즉시 상태 스냅샷 저장
gesturectl net mock-add "/api/pay" --status 503          # 프록시·인증서 없는 인프로세스 네트워크 장애 모킹
gesturectl profile com.example.App --secs 5 --out p.json # Speedscope 호환 CPU 샘플링 프로파일링
gesturectl serve --port 8080 --lan --token T             # 내장 라이브 웹 허브 + 공유 링크 + 원격 /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # Linux · Windows · WSL에서 원격 CLI 및 MCP 브리지
gesturectl logs com.example.App --seconds 5              # 앱 통합 로그 스트리밍
gesturectl webinspector list                             # Safari 없는 WKWebView 대상(시뮬레이터·USB)
gesturectl budget --json                                 # 호스트 시뮬레이터 부팅 예산·점유 현황
gesturectl physical list                                 # 연결된 실기기 iPhone·iPad·Apple Watch
gesturectl run login.json --junit report.xml             # 시나리오를 테스트로, 결과는 JUnit
gesturectl run login.json --all-devices                  # 부팅된 모든 기기에서 차례로
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run`은 실패하면 0이 아닌 종료 코드를 내므로 GitHub Actions, Jenkins에 그대로 붙습니다.

## AI 에이전트와 MCP

`gesturectl mcp`는 토큰 효율을 높인 **MCP v2** 서버를 실행합니다. 8개 도메인 도구(`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`)로 `tools/list` 크기를 48% 줄였고, `structuredContent` + 한 줄 요약, 번호 안내선 포함 1배 JPEG 스크린샷, 조작 응답에 AX 변경분 합치기(`describe: true`)를 지원합니다. 기존 41개 도구 이름이 필요하면 `--legacy-tools`를 붙이세요. 바로 쓸 수 있는 에이전트 스킬도 [`skills/gesturehub/`](skills/gesturehub/SKILL.md)에 함께 들어 있습니다.

**기기 임대·호스트 자원 예산·협력 핸드오프**가 있어 여러 에이전트와 사람이 같은 시뮬레이터를 동시에 건드리지 않습니다. 호스트 RAM·디스크에 맞춰 부팅 한도를 지키고(Xcode Previews 슬롯 1개 예약), 외부 `xcodebuild`/`simctl` 점유를 안전하게 감지하며, 사람이 조작 중이거나 보호로 지정한 기기는 가져가지 않습니다. 다른 에이전트가 쓰는 기기는 `handoff`로 정중하게 요청하거나 넘겨받을 수 있습니다.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## 테마

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="설정의 테마 화면">

설정(⌘,) > **테마**에서 고르고, 보기 메뉴 > 테마로 빠르게 바꿉니다.

- 기본: 시스템, 라이트, 다크
- 개발 도구 색 조합 12종: Catppuccin Latte·Mocha, Dracula, GitHub Dark·Light, Gruvbox Dark·Light, Nord, One Dark, Solarized Dark·Light, Tokyo Night
- **투명도**: 기기 뒤 캔버스로 바탕화면이 비칩니다. "투명도 줄이기"가 켜져 있으면 끕니다.
- **테마 둘러보기**: 공개 저장소 [gesturehub-themes](https://github.com/Froloth/gesturehub-themes)에서 앱 안으로 바로 받습니다. `.ghtheme` 파일을 끌어다 놓아도 됩니다.

직접 만든 테마는 테마 저장소에 풀 리퀘스트로 보내 주세요.

<br clear="right">

## 소스에서 빌드

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # build/GestureHub.app 만들고 실행
swift test                       # 단위 테스트
```

- 배포용 DMG(서명·공증): `./scripts/package-release.sh`
- 동작 원리, 기기별 입력 경로, 한계: **[ARCHITECTURE.md](ARCHITECTURE.md)** · **[기능 기록표](docs/CAPABILITY_LEDGER.md)**

| 폴더 | 하는 일 |
| --- | --- |
| `Sources/GestureHub` | macOS 26 네이티브 3단 시뮬레이터 허브 앱(SwiftUI · SceneKit 3D 폴더블 스테이지) |
| `Sources/gesturectl` | 명령줄 도구와 MCP v2 / 레거시 서버 |
| `scripts/gesturectl-remote` | Linux · Windows(`.cmd`) · WSL용 무의존성 원격 CLI 및 HTTP `/api/mcp` 브리지 |
| `Sources/GestureKit` | 제스처 엔진, 0% CPU 프리즈, Vision OCR, 인프로세스 넷 모킹, 프로파일러, APFS 스냅샷, 웹 허브, AX 트리, 자원 예산·핸드오프, WebInspector, 실기기 브리지, MCP 서버 |
| `Sources/SimBridge` | CoreSimulator·SimulatorKit·AccessibilityPlatformTranslation·Vision Objective-C 계층 |
| `Packages/ViewInspector` | macOS TCC 권한 없이 동작하는 디버그 앱 전용 Metal 3D 뷰 계층 검사기 |
| `Packages/SensorReplay` | iOS·watchOS 앱에 부담 없이 넣을 수 있는 독립 MIT 라이선스 센서 리플레이 SDK |
| `PhysicalRunner/` | 실기기 iPhone·iPad·Apple Watch용 사용자 서명 AES-256-GCM 암호화 XCTest 러너 |
| `skills/gesturehub/` | AI 에이전트용 MCP v2 스킬 및 레퍼런스 문서 |
| `GestureLab/` | 시뮬레이터에 설치하는 검증용 iOS 앱 |
| `site/` · `docs/` | 16개 언어 홈페이지·사용 설명서·엔지니어링 블로그(GitHub Pages) |

## 알아 둘 점

- Xcode의 **비공개 프레임워크**에 기대므로 Xcode가 크게 바뀌면 깨질 수 있습니다. 필요한 기능은 실행 중에 찾고, 없으면 무엇이 안 되는지 알려 줍니다.
- 3손가락 이상 메시지 형식은 Apple이 공개한 것이 아니라 관찰로 만든 것입니다. iOS 27.0 런타임에서 검증했습니다.
- 실제 iPhone·iPad·Apple Watch 제어는 `gesturectl physical`과 MCP `physical`로 지원합니다(세션별 UUID 명시 허용 및 잠금 해제 필요; 암호 잠금 상태에서는 입력을 거부하고 스크린샷만 허용).

## Froloth 소개

**[Froloth](https://github.com/Froloth)**는 열정 넘치는 iOS 개발자 두 명이 함께 만드는 오픈소스 조직입니다. 더 나은 개발 환경과 도구를 고민하고 만들어 나누는 데 깊은 관심을 두고 있으며, AI 에이전트 기반 플랫폼과 자동화 워크플로를 탐구하고 개발하는 일에도 적극적으로 힘쓰고 있습니다.

## 기여

버그와 제안은 [이슈](https://github.com/Froloth/GestureHub/issues)로 알려 주세요. 풀 리퀘스트도 환영하고, 이 README 번역도 반깁니다.

## 기여자

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## 라이선스

GestureHub는 [GPL-3.0](LICENSE) 라이선스이며, [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE)는 앱에 부담 없이 넣을 수 있도록 독립 MIT 라이선스로 분리되어 있습니다. 인스펙터 아이콘에 [Phosphor Icons](https://github.com/phosphor-icons/core)(MIT)와 [Lucide](https://github.com/lucide-icons/lucide)(ISC)를 씁니다. 자세한 고지는 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)에 있습니다.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV, Vision Pro는 Apple Inc.의 상표입니다. GestureHub는 Apple과 관련이 없습니다.
