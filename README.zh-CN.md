<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub 图标">

# GestureHub

### 像握在手里一样操作模拟器。

一款向 Xcode Simulator 发送**真实多点触控**的 macOS 应用。<br>
三指轻扫、五指捏合、Vision Pro 的注视与捏合，全都可以用鼠标完成，<br>
同样的手势还能通过场景、CLI 和 MCP 实现自动化。

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · **简体中文** · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#安装)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#ai-智能体与-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#贡献者)

**[官网](https://bbdyno.github.io/GestureHub/)** · **[下载](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[技术说明](ARCHITECTURE.md)** · **[主题](https://github.com/bbdyno/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="GestureHub 主窗口：中间是 iPhone 屏幕，左侧是工具栏，右侧检查器正在设置捏合手势">
</picture>

</div>

<br>

## 为什么选择 GestureHub

Xcode 的设备窗口和 Simulator 最多只支持**两根**手指。XCUITest 的坐标手势同样止步于双指捏合和旋转。
GestureHub 将 Xcode 使用的同一条输入通路通用化，去掉了手指数量的限制，并把你手动完成的操作变成可以重复、录制和验证的流程。

|  | Simulator · 设备窗口 | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| 三指及以上的轻点、轻扫、捏合 | - | - | **✓**（最多 10 指） |
| 系统边缘手势 | ✓ | - | **✓** |
| 用鼠标直接控制多根手指 | 最多 2 指 | - | **✓** |
| 录制、回放、场景 | - | 需写代码 | **✓** |
| 视觉回归测试（基准图） | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| 面向 AI 智能体的 MCP 服务器 | - | - | **✓** |
| Vision Pro 注视、捏合、双手捏合 | ✓ | 部分支持 | **✓** |

## 功能

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ 一只鼠标，多根手指
⇧ 点按可将手指固定在原处，然后拖动即可让它们一起移动。⌥ 用于捏合和旋转，⌘ 则只移动单根手指。触控板的捏合和旋转会原样转换为两根手指。

### 🎯 九种精确手势
轻点、长按、拖动、轻扫、捏合、旋转、捏合 + 旋转、边缘、拖放。可以用数值设置半径、角度、时长和缓动曲线，并预览轨迹。

### ⏺️ 录制与回放
把手动操作录制为场景，再将手势、按钮、文本输入、屏幕检查、冻结状态栏和位置组合成一个完整流程。

</td>
<td width="50%" valign="top">

### 🧪 测试也在同一个地方
屏幕检查步骤会与基准图进行比对，并保留差异图。支持导出为 XCUITest 代码、生成 JUnit 报告，以及运行带种子的 monkey 测试。

### 🥽 所有设备，所有按钮
iPhone 和 iPad 的侧边按钮、操作按钮和相机控制，Watch 表冠，TV 遥控器，折叠屏 iPhone 的铰链，以及 Vision Pro 的注视、捏合和视角。

### 🎨 熟悉的配色
Dracula、Nord、Tokyo Night、Catppuccin、Gruvbox、Solarized、One Dark、GitHub。每个主题只是一个 JSON 文件，你也可以自己制作并分享。

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Dracula 主题下的场景标签页">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Catppuccin Latte 主题下的设备标签页">
</div>

## 安装

1. **[下载 GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. 打开 DMG，将 GestureHub 拖到“应用程序”文件夹。
3. 启动一个模拟器，然后打开 GestureHub。也可以通过工具栏中的设备菜单启动设备。

第一次使用 GestureHub？[用户指南](https://bbdyno.github.io/GestureHub/guide/)会逐步介绍直接控制、场景，以及如何连接 `gesturectl` 和 MCP。

> [!NOTE]
> **系统要求**：macOS 26 或更高版本、Apple 芯片 Mac、包含模拟器运行时的 Xcode（已在 Xcode 27.2 上测试）。
> 应用使用 Developer ID 签名并经过 Apple 公证。由于直接使用 Xcode 的模拟器框架，因此在这里分发，而不是通过 App Store。
> 应用支持 16 种语言，并跟随 Mac 的语言设置。你也可以在“设置 > 通用”中选择语言。

## 直接控制

在中间的屏幕上使用鼠标或触控板，动作会以多点触控的形式传给模拟器。顶部的提示栏会告诉你当前按住的修饰键会产生什么效果，每根触碰屏幕的手指都会显示编号和轨迹。

| 输入 | 效果 |
| --- | --- |
| **拖动** | 按左侧工具栏中设置的手指数（⌘1-⌘5）并排触摸 |
| **⇧ 点按** | 在该位置固定一根手指（最多 10 根）。⇧ 点按已固定的手指可将其移除，⇧ 拖动可移动它 |
| 拖动 *（已有固定手指时）* | 所有固定的手指一起移动。直接点按即为 N 指轻点 |
| **⌥ 拖动** | 捏合和旋转（如有固定手指，则以它们的中心为基准） |
| **⌘ 拖动** *（已有固定手指时）* | 固定的手指保持按下，只有光标处的手指移动 |
| **⌥⇧ 拖动** | 多根手指平行移动 |
| 从边缘拖动 | 主屏幕指示条、通知中心等系统手势（按住 ⌃ 可关闭） |
| 触控板 | 捏合和旋转作为两根手指，滚动作为单指拖动 |
| 右键点按 | 固定手指、轻点或长按、设置手势起点、复制坐标 |
| 键盘 | 先点按屏幕，再输入即可把按键发送到设备（支持韩文输入） |
| Esc | 清除所有固定的手指 |

**Vision Pro**：点按即注视并捏合，⌥ 拖动为双手捏合，⌘ 拖动环绕视角，⌘⌥ 拖动移动视角，滚动则旋转 Digital Crown。

## 命令行与 CI

应用内附带 `gesturectl`，它使用同一套引擎（`/Applications/GestureHub.app/Contents/MacOS/gesturectl`）。

```bash
gesturectl swipe up --fingers 3                          # 三指向上轻扫
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # 五指向内捏合
gesturectl run login.json --junit report.xml             # 把场景当作测试运行，输出 JUnit
gesturectl run login.json --all-devices                  # 在所有已启动的设备上依次运行
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` 失败时会返回非零退出码，因此可以直接接入 GitHub Actions 或 Jenkins。

## AI 智能体与 MCP

`gesturectl mcp` 是一个提供 41 个工具的 MCP 服务器。智能体先租用一台设备（`acquire_device`），然后执行轻点、轻扫、捏合、输入文字、截图和运行场景等操作。
**设备租约**可以防止多个智能体和人同时操作同一台模拟器，智能体也绝不会占用正在被人使用或被标记为受保护的设备。

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## 主题

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="主题设置">

在“设置”（⌘,）> **主题** 中选择，或通过“显示”>“主题”快速切换。

- 基础：系统、浅色、深色
- 12 款开发工具配色：Catppuccin Latte 和 Mocha、Dracula、GitHub Dark 和 Light、Gruvbox Dark 和 Light、Nord、One Dark、Solarized Dark 和 Light、Tokyo Night
- **半透明**：设备后方的画布会透出桌面。开启“降低透明度”时此效果关闭。
- **浏览主题**：直接从公开仓库 [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes) 安装主题，或把 `.ghtheme` 文件拖到应用上。

做了自己的主题？欢迎向主题仓库提交 Pull Request。

<br clear="right">

## 从源码构建

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # 构建并打开 build/GestureHub.app
swift test                       # 单元测试
```

- 发布用 DMG（已签名并公证）：`./scripts/package-release.sh`
- 工作原理、各设备的输入通路、限制：**[ARCHITECTURE.md](ARCHITECTURE.md)**

| 文件夹 | 作用 |
| --- | --- |
| `Sources/GestureHub` | macOS 应用 (SwiftUI) |
| `Sources/gesturectl` | 命令行工具和 MCP 服务器 |
| `Sources/GestureKit` | 手势规划与回放、场景、图像比对、JUnit、XCUITest 导出 |
| `Sources/SimBridge` | 在运行时加载 CoreSimulator 和 SimulatorKit 的 Objective-C 层 |
| `GestureLab/` | 安装到模拟器中用于验证的 iOS 测试应用 |
| `docs/` | 官网 (GitHub Pages) |

## 须知

- GestureHub 依赖 Xcode 的**私有框架**，因此 Xcode 的重大更新可能导致它无法使用。它会在运行时查找所需内容，并告诉你哪些功能不可用。
- 三指及以上的消息格式并未由 Apple 公开，它是根据观察实现的，并已在 iOS 27.0 运行时上验证。
- 不支持真机（通过 USB 或无线连接的 iPhone）。

## 参与贡献

欢迎在 [Issues](https://github.com/bbdyno/GestureHub/issues) 中报告 bug 或提出想法。同样欢迎 Pull Request，以及本 README 的翻译。

## 贡献者

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## 许可证

[GPL-3.0](LICENSE)。检查器图标使用了 [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) 和 [Lucide](https://github.com/lucide-icons/lucide) (ISC)。详情请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

Apple、Xcode、iPhone、iPad、Apple Watch、Apple TV 和 Vision Pro 是 Apple Inc. 的商标。GestureHub 与 Apple 没有任何关联。
