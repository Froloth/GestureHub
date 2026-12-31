<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub icon">

# GestureHub

### Touch the Simulator like it's in your hand.

A macOS app that sends **real multi-touch** to the Xcode Simulator and manages your fleet from a **unified Simulator Hub**.<br>
10-finger gestures, iPhone Duo 3D hinge stage, 0% CPU instant freeze, 0.26 s Vision OCR, and proxy-free network mocking,<br>
plus browser and Linux · Windows remote CLI & MCP v2 automation in one place.

**English** · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#install)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (13 tools)](https://img.shields.io/badge/MCP%20v2-13%20tools-3ee0d0?style=flat-square)](#ai-agents-and-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#contributors)

**[Website](https://froloth.github.io/GestureHub/)** · **[User guide](https://froloth.github.io/GestureHub/guide/)** · **[Blog](https://froloth.github.io/GestureHub/blog/)** · **[Download](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Technical notes](ARCHITECTURE.md)** · **[Capability ledger](docs/CAPABILITY_LEDGER.md)** · **[Themes](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="GestureHub main window: an iPhone screen in the center, the tool bar on the left and the inspector on the right setting up a pinch gesture">
</picture>

</div>

<br>

## Why GestureHub

Xcode's device window and the Simulator stop at **two** fingers. XCUITest coordinate gestures also stop at two-finger pinch and rotate.
GestureHub generalizes the same input path Xcode uses, removes the finger limit, and turns what you do by hand into something you can repeat, record and verify.

|  | Simulator · device window | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Tap, swipe, pinch with 3+ fingers | - | - | **✓** (up to 10) |
| System edge gestures | ✓ | - | **✓** |
| Direct multi-finger control with the mouse | up to 2 | - | **✓** |
| Record, replay, scenarios | - | in code | **✓** |
| Visual regression tests (baseline images) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| MCP server for AI agents (AX tree, WebInspector, handoff) | - | - | **✓** |
| 0% CPU instant freeze (&lt;10 ms) · APFS CoW snapshots · &lt;5 ms install cache | - | - | **✓** |
| 0.26 s Vision OCR · proxy-free `URLSession` network mocking · CPU profiler | - | - | **✓** |
| iPhone Duo 3D hinge stage · 1:1 Move · Front View (`⌥⌘0`) · Reset (`⌘0`) | partly | - | **✓** |
| VM-free Linux · Windows · browser remote Web Hub &amp; MCP | - | - | **✓** |
| Physical iPhone · iPad · Apple Watch automation | - | ✓ | **✓** (HID · XCTest) |
| Vision Pro gaze, pinch, two-hand pinch | ✓ | partly | **✓** |

## Features

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Many fingers, one mouse
⇧-click to pin fingers in place, then drag to move them all together. ⌥ pinches and rotates, ⌘ moves a single finger on its own. Trackpad pinch and rotate become two fingers as they are.

### 🎯 Nine precise gestures
Tap, long press, drag, swipe, pinch, rotate, pinch + rotate, edge, drag and drop. Set radius, angle, duration and easing with numbers and preview the path.

### ⏺️ Record and replay
Record what you do by hand as a scenario, then combine gestures, buttons, text input, screen checks, a frozen status bar and location into one flow.

### 🧭 AX tree, WebInspector & sensor replay
Read simulator Accessibility trees with compact deltas, element actions and numbered screenshot guides. Inspect `WKWebView` pages without Safari (with automatic secret redaction), and stage multi-channel sensor timelines with the MIT-licensed `SensorReplay` SDK.

</td>
<td width="50%" valign="top">

### 🧪 Testing, diagnostics & turbo runtime
0% CPU instant freeze (`freeze`), APFS Copy-on-Write snapshots (`saved`), `<5 ms` Mach-O `LC_UUID` install cache (`app-cache`), 0.26 s Vision OCR click-by-text (`ocr tap`), proxy-free `URLSession` network capture & failure mocking (`net`), Speedscope CPU profiler (`profile`), HIG accessibility audits (`ax audit`), JUnit, XCUITest export and seeded monkey tests.

### 🥽 3D foldable, Vision Pro, physical & Web Hub
31-bone iPhone Duo 3D hinge stage (0.05 ms zero-copy live screens, bone-skinned 3D raycast, projected `⌥`/`⌥⇧` multi-touch circles, 3D physical titanium buttons, 1:1 device position move, `⌥⌘0` Front View & `⌘0` Reset to Default, Dual capture), iPhone/iPad buttons, Watch crown & pairing, TV remote, Vision Pro gaze/pinch, physical CoreDevice HID & encrypted XCTest runner, plus a built-in Web Hub (`serve`) and `gesturectl-remote` for Linux, Windows and browsers.

### 🤖 Agent-ready MCP v2 & budgets
8 action-multiplexed MCP v2 domain tools (48% smaller tool schema, structured JSON + compact summaries, 1x JPEG screenshots, `--legacy-tools` for the original 41 tools), automatic host RAM/disk boot budgets, external-tool detection and polite agent handoff.

### 🎨 Colors you already know
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. A theme is a single JSON file, so you can make and share your own.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Scenario tab in the Dracula theme">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Device tab in the Catppuccin Latte theme">
</div>

## Install

1. **[Download GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Open the DMG and drag GestureHub into the Applications folder.
3. Boot a simulator and launch GestureHub. You can also boot a device from the device menu in the toolbar.

New to GestureHub? The [user guide](https://froloth.github.io/GestureHub/guide/) walks through direct control, scenarios, and connecting `gesturectl` and MCP.

> [!NOTE]
> **Requirements**: macOS 26 or later, an Apple Silicon Mac, Xcode with simulator runtimes (tested with Xcode 27.3).
> The app is signed with a Developer ID and notarized by Apple. It uses Xcode's simulator frameworks directly, so it is distributed here instead of the App Store.
> The app is available in 16 languages and follows your Mac's language. You can also pick one in Settings > General.

## Direct control

Use the mouse or trackpad on the screen in the middle and the motion reaches the simulator as multi-touch. The hint bar at the top tells you what the modifier keys you are holding will do, and every finger that touches shows its number and trail.

| Input | Result |
| --- | --- |
| **Drag** | Touches with as many fingers side by side as set in the tool bar on the left (⌘1-⌘5) |
| **⇧ click** | Pins a finger there (up to 10). ⇧-click a pinned finger to remove it, ⇧-drag to move it |
| Drag *(with pinned fingers)* | All pinned fingers move together. A plain click is an N-finger tap |
| **⌥ drag** | Pinch and rotate (around the pinned fingers' center if there are any) |
| **⌘ drag** *(with pinned fingers)* | Pinned fingers stay down while only the cursor finger moves |
| **⌥⇧ drag** | Moves several fingers in parallel |
| Drag from an edge | System gestures such as the home indicator and Notification Center (hold ⌃ to turn off) |
| Trackpad | Pinch and rotate as two fingers, scroll as a one-finger drag |
| Right-click | Pin a finger, tap or long press, set a gesture's start point, copy coordinates |
| Keyboard | Click the screen, then type to send keys to the device (Korean input included) |
| Esc | Exits trackpad Focus if active. Otherwise, clears all pinned fingers |
| **Right-drag · ⇧ scroll** *(3D Duo)* | Moves the 3D device model position 1:1 (or select **Move** mode in the bottom 3D bar) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** returns rotated/moved 3D view to front-center; **⌘0** resets orientation, 3D rotation, position & zoom, pinned fingers and frozen state while keeping the current fold angle |

**Vision Pro**: click looks and pinches, ⌥ drag is a two-hand pinch, ⌘ drag orbits the viewpoint, ⌘⌥ drag moves the viewpoint, and scrolling turns the Digital Crown.

### Trackpad modes

In a development build, connect a simulator that supports trackpad multi-touch. Choose a mode from the toolbar, the control dock on the right, or **Controls → Trackpad**.

| Mode | How to use it |
| --- | --- |
| **Off** | Use the standard pinch, rotate, and scroll gestures listed above. Individual finger positions stay on the Mac. |
| **Seamless** | Move the pointer over the simulator screen, then place two or more fingers on the trackpad. The gesture starts at the pointer. Move the pointer off the screen to resume using the Mac. |
| **Focus** | Use the whole trackpad as the simulator screen. Place one or more fingers where you want to touch. Press **Esc** or **⇧⌥⌘T** to return to your last **Off** or **Seamless** setting. |

Switching windows or apps, or locking the Mac, releases Focus. macOS can still handle system gestures such as switching desktops. GestureHub remembers **Off** or **Seamless** across launches. After reconnecting or switching trackpads, lift your fingers and touch down again.

While an agent holds the simulator lease, GestureHub blocks trackpad input to that simulator. Once the lease ends, select **Focus** again if you need it.

## Command line and CI

The app includes `gesturectl`, which uses the same engine (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # three-finger swipe up
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # five-finger pinch in
gesturectl ax describe                                   # Accessibility tree (or compact delta)
gesturectl ax tap --label "Sign In"                      # tap by AX label / identifier / role
gesturectl ax audit                                      # automated HIG accessibility audit (44pt targets, labels)
gesturectl ocr tap "Sign In"                             # 0.26 s Vision OCR text extraction and instant tap
gesturectl freeze && gesturectl thaw                     # 0% CPU instant freeze and <10 ms wake
gesturectl saved save clean-auth                         # instant APFS Copy-on-Write simulator snapshot
gesturectl net mock-add "/api/pay" --status 503          # proxy-free in-process URLSession failure mocking
gesturectl profile com.example.App --secs 5 --out p.json # Speedscope-compatible CPU sampling profiler
gesturectl serve --port 8080 --lan --token T             # live Web Hub + share links + remote /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # remote CLI & MCP bridge on Linux, Windows and WSL
gesturectl logs com.example.App --seconds 5              # stream app unified logs
gesturectl webinspector list                             # Safari-free WKWebView targets (sim & USB)
gesturectl budget --json                                 # host simulator boot budget & owners
gesturectl physical list                                 # connected physical iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # run a scenario as a test, JUnit output
gesturectl run login.json --all-devices                  # on every booted device in turn
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` exits with a non-zero code on failure, so it drops straight into GitHub Actions or Jenkins.

## AI agents and MCP

`gesturectl mcp` runs a token-efficient **MCP v2** server. With GestureHub.app it has 13 tools: 8 action-multiplexed domain tools for simulators and real devices (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`), `get_app_state`, `act` and `tutor` for Mac apps, `browser`, and `help`. With `--no-app` or `--areas simulator` it has the 8 and `help`. The 8 shrink their `tools/list` by 48%, return `structuredContent` with one-line summaries, support 1x JPEG screenshots with optional numbered AX guides, and fold AX deltas into action replies (`describe: true`). Pass `--legacy-tools` to keep the original 41 tools by name. A ready-to-use agent skill is included in [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Device leases, budgets & cooperative handoff** keep multiple agents and people from colliding on the same simulator: host RAM/disk budgets prevent runaway boots (always reserving a slot for Xcode Previews), external `xcodebuild`/`simctl` runs are detected fail-safely, protected or human-operated devices are never taken, and agents can politely request or release devices with `handoff`.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Themes

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Theme settings">

Pick one in Settings (⌘,) > **Themes**, or switch quickly from View > Theme.

- Basics: System, Light, Dark
- 12 developer-tool palettes: Catppuccin Latte and Mocha, Dracula, GitHub Dark and Light, Gruvbox Dark and Light, Nord, One Dark, Solarized Dark and Light, Tokyo Night
- **Translucency**: the desktop shows through the canvas behind the device. Off when "Reduce transparency" is on.
- **Browse themes**: install themes straight from the public [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) repository, or drop a `.ghtheme` file onto the app.

Made a theme of your own? Send it as a pull request to the themes repository.

<br clear="right">

## Build from source

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # builds and opens build/GestureHub.app
swift test                       # unit tests
```

- Release DMG (signed and notarized): `./scripts/package-release.sh`
- How it works, input paths per device, limits: **[ARCHITECTURE.md](ARCHITECTURE.md)** and **[Capability ledger](docs/CAPABILITY_LEDGER.md)**

| Folder | What it does |
| --- | --- |
| `Sources/GestureHub` | Native macOS 26 3-column Simulator Hub app (SwiftUI · SceneKit 3D foldable stage) |
| `Sources/gesturectl` | Command line tool and MCP v2 / legacy server |
| `scripts/gesturectl-remote` | Zero-dependency remote CLI & HTTP `/api/mcp` bridge for Linux, Windows (`.cmd`) and WSL |
| `Sources/GestureKit` | Gesture engine, 0% CPU freeze, Vision OCR, proxy-free net mocking, profiler, APFS snapshots, Web Hub, AX tree, budgets/handoff, WebInspector, physical bridge, MCP server |
| `Sources/SimBridge` | Objective-C layer for CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation and Vision |
| `Packages/ViewInspector` | Zero-TCC Metal 3D view hierarchy inspector for debug-signed Simulator apps |
| `Packages/SensorReplay` | Standalone MIT-licensed Swift package for consuming staged sensor timelines inside iOS/watchOS apps |
| `PhysicalRunner/` | User-signed encrypted (AES-256-GCM) XCTest runner for physical iPhone, iPad and Apple Watch |
| `skills/gesturehub/` | Agent skill and concise reference docs for MCP v2 workflows |
| `GestureLab/` | iOS test app installed in the simulator for verification |
| `site/` · `docs/` | 16-language website, user guide and engineering blog (GitHub Pages) |

## Good to know

- GestureHub relies on Xcode's **private frameworks**, so a major Xcode change can break it. It looks up what it needs at runtime and tells you what is not available.
- The message format for three or more fingers is not published by Apple; it was built from observation and verified on the iOS 27.0 runtime.
- For a physical iPhone, iPad or Apple Watch, select the intended UUID on each MCP connection with `physical allow`. You decide which device agents may use: GestureHub.app remembers the approval, also after a restart, until you stop the use in the menu bar menu or somebody calls `release` with `revoke:true`. After that it refuses the device to every client until you allow it again. The menu shows each device in use with the agent, its purpose and the time left. The agent decides how long its work takes: `ttl_seconds` and `purpose` belong to its own connection, and a new `allow` sets a new time without asking you. Agents and scripts that come back use `approved_only:true`. In a terminal, `gesturectl physical xctest_start` approves a device that nobody has approved yet, and with `--no-app` it runs a private runner instead. The app keeps the XCTest runner warm across `physical release` and reconnects, until the latest end that a connection has set. `xctest_start` switches apps on a ready runner. Use `xctest_stop` to end the runner or `release` with `revoke:true` to clear both. A locked device refuses input but allows screenshots. See [physical devices](skills/gesturehub/references/physical-devices.md) for CLI and standalone behavior, and [the integration contract](docs/INTEGRATION.md) to call GestureHub from a script or another app.

## About Froloth

**[Froloth](https://github.com/Froloth)** is an open-source organization created by two passionate iOS developers. We care deeply about building and sharing better developer environments and tools, and we are actively exploring and crafting agent-based platforms and automation workflows.

## Contributing

Report bugs and ideas in [Issues](https://github.com/Froloth/GestureHub/issues). Pull requests are welcome, and so are translations of this README.

## Contributors

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## License

[GPL-3.0](LICENSE) for GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) is independently licensed under MIT so apps can embed it without GPL obligations. The inspector icons use [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) and [Lucide](https://github.com/lucide-icons/lucide) (ISC). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for details.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV and Vision Pro are trademarks of Apple Inc. GestureHub is not affiliated with Apple.
