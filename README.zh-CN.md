<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub 图标">

# GestureHub

### 像握在手里一样操作模拟器。

一款向 Xcode Simulator 发送**真实多点触控**并通过**统一模拟器中心**管理全部设备的 macOS 应用。<br>
10 指手势、iPhone Duo 3D 铰链舞台、0% CPU 瞬时冻结、0.26 秒 Vision OCR 与免代理网络模拟，<br>
再加上浏览器及 Linux · Windows 远程 CLI 与 MCP v2 自动化，尽在一处。

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · **简体中文** · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#安装)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ai-智能体与-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#贡献者)

**[官网](https://froloth.github.io/GestureHub/zh-hans/)** · **[用户指南](https://froloth.github.io/GestureHub/zh-hans/guide/)** · **[博客](https://froloth.github.io/GestureHub/zh-hans/blog/)** · **[下载](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[技术说明](ARCHITECTURE.md)** · **[功能记录表](docs/CAPABILITY_LEDGER.md)** · **[主题](https://github.com/Froloth/gesturehub-themes)**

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
| 面向 AI 智能体的 MCP 服务器（AX 树、WebInspector、交接） | - | - | **✓** |
| 0% CPU 瞬时冻结（&lt;10 ms） · APFS 写时复制快照 · &lt;5 ms 安装缓存 | - | - | **✓** |
| 0.26 秒 Vision OCR · 免代理 `URLSession` 网络模拟 · CPU 性能分析器 | - | - | **✓** |
| iPhone Duo 3D 铰链舞台 · 1:1 位置移动 · 返回正面（`⌥⌘0`） · 恢复默认状态（`⌘0`） | 部分支持 | - | **✓** |
| 免虚拟机的 Linux · Windows · 浏览器远程 Web Hub &amp; MCP | - | - | **✓** |
| 真机 iPhone · iPad · Apple Watch 自动化 | - | ✓ | **✓**（HID · XCTest） |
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

### 🧭 AX 树、WebInspector 与传感器回放
以紧凑增量（delta）读取模拟器辅助功能树，支持元素操作和带编号引导线的截屏。无需 Safari 即可检查 `WKWebView` 页面（支持自动脱敏密钥），并使用 MIT 许可的 `SensorReplay` SDK 暂存多通道传感器时间线。

</td>
<td width="50%" valign="top">

### 🧪 测试、诊断与极速运行时
0% CPU 瞬时冻结（`freeze`）、APFS 写时复制快照（`saved`）、`<5 ms` Mach-O `LC_UUID` 安装缓存（`app-cache`）、0.26 秒 Vision OCR 按文本轻点（`ocr tap`）、免代理 `URLSession` 网络抓包与故障模拟（`net`）、Speedscope CPU 性能分析器（`profile`）、HIG 辅助功能审计（`ax audit`）、JUnit、XCUITest 导出与带种子的 monkey 测试。

### 🥽 3D 折叠屏、Vision Pro、真机与 Web Hub
31 骨骼 iPhone Duo 3D 铰链舞台（0.05 ms 零拷贝实时画面、骨骼蒙皮 3D 射线投射、`⌥`/`⌥⇧` 多点触控手指圆圈投射、3D 物理钛金属按钮、1:1 设备位置移动、`⌥⌘0` 返回正面与 `⌘0` 恢复默认状态、双屏同时截取）、iPhone/iPad 按钮、Watch 表冠与配对、TV 遥控器、Vision Pro 注视/捏合、真机 CoreDevice HID 与加密 XCTest 运行器，以及内置 Web Hub（`serve`）和面向 Linux、Windows 与浏览器的 `gesturectl-remote`。

### 🤖 面向智能体的 MCP v2 与资源预算
8 个动作复用的 MCP v2 域工具（工具 Schema 缩减 48%、结构化 JSON + 紧凑摘要、1 倍 JPEG 截屏、可用 `--legacy-tools` 兼容原有 41 个工具），以及自动主机 RAM/磁盘启动预算、外部工具检测和礼貌的智能体交接。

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

1. **[下载 GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. 打开 DMG，将 GestureHub 拖到“应用程序”文件夹。
3. 启动一个模拟器，然后打开 GestureHub。也可以通过工具栏中的设备菜单启动设备。

第一次使用 GestureHub？[用户指南](https://froloth.github.io/GestureHub/zh-hans/guide/)会逐步介绍直接控制、场景，以及如何连接 `gesturectl` 和 MCP。

> [!NOTE]
> **系统要求**：macOS 26 或更高版本、Apple 芯片 Mac、包含模拟器运行时的 Xcode（已在 Xcode 27.3 上测试）。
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
| **右键拖动 · ⇧ 滚动** *（3D Duo）* | 以 1:1 自由移动 3D 设备模型位置（或在底部 3D 栏切换到 **位置移动** 模式直接拖动/滚动） |
| **⌥⌘0 · ⌘0** | **⌥⌘0** 在保留当前铰链角度的同时将旋转/移动后的 3D 视角还原至正面中央；**⌘0** 将旋转、铰链（180°）、3D 视角与位置、固定手指及冻结状态一并恢复为默认值 |

**Vision Pro**：点按即注视并捏合，⌥ 拖动为双手捏合，⌘ 拖动环绕视角，⌘⌥ 拖动移动视角，滚动则旋转 Digital Crown。

## 命令行与 CI

应用内附带 `gesturectl`，它使用同一套引擎（`/Applications/GestureHub.app/Contents/MacOS/gesturectl`）。

```bash
gesturectl swipe up --fingers 3                          # 三指向上轻扫
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # 五指向内捏合
gesturectl ax describe                                   # 辅助功能 (AX) 树（或紧凑增量）
gesturectl ax tap --label "Sign In"                      # 按 AX 标签 / 标识符 / 角色轻点
gesturectl ax audit                                      # 自动 HIG 辅助功能审计（44pt 触控区域、标签缺失）
gesturectl ocr tap "Sign In"                             # 0.26 秒 Vision OCR 文本识别与即时轻点
gesturectl freeze && gesturectl thaw                     # 0% CPU 瞬时冻结与 <10 ms 唤醒
gesturectl saved save clean-auth                         # APFS 写时复制瞬时模拟器快照
gesturectl net mock-add "/api/pay" --status 503          # 免代理进程内 URLSession 网络故障模拟
gesturectl profile com.example.App --secs 5 --out p.json # 兼容 Speedscope 的 CPU 采样性能分析器
gesturectl serve --port 8080 --lan                       # 实时 Web Hub + 分享链接 + 远程 /api/mcp
scripts/gesturectl-remote --url http://mac:8080 list     # Linux、Windows 与 WSL 上的远程 CLI 与 MCP 桥接
gesturectl logs com.example.App --seconds 5              # 流式传输应用统一日志
gesturectl webinspector list                             # 无需 Safari 的 WKWebView 目标（模拟器与 USB）
gesturectl budget --json                                 # 主机模拟器启动预算与占用情况
gesturectl physical list                                 # 已连接的真机 iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # 把场景当作测试运行，输出 JUnit
gesturectl run login.json --all-devices                  # 在所有已启动的设备上依次运行
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` 失败时会返回非零退出码，因此可以直接接入 GitHub Actions 或 Jenkins。

## AI 智能体与 MCP

`gesturectl mcp` 运行一个高令牌效率的 **MCP v2** 服务器，提供 8 个动作复用的域工具（`device`、`gesture`、`input`、`inspect`、`app`、`library`、`webinspector`、`physical`），可将 `tools/list` 缩减 48%，返回带单行摘要的 `structuredContent`，支持带可选编号 AX 引导线的 1 倍 JPEG 截屏，并在操作回复中折叠附带 AX 增量（`describe: true`）。传入 `--legacy-tools` 可保留原有的 41 个工具名称。[`skills/gesturehub/`](skills/gesturehub/SKILL.md) 中还附带了开箱即用的智能体技能。

**设备租约、预算与协作交接**可防止多个智能体和人在同一台模拟器上发生冲突：主机 RAM/磁盘预算防止无节制启动（始终为 Xcode Previews 预留一个槽位），安全检测外部 `xcodebuild`/`simctl` 运行，绝不抢占受保护或正由人操控的设备，智能体还可以通过 `handoff` 礼貌地请求或归还设备。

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
- **浏览主题**：直接从公开仓库 [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) 安装主题，或把 `.ghtheme` 文件拖到应用上。

做了自己的主题？欢迎向主题仓库提交 Pull Request。

<br clear="right">

## 从源码构建

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # 构建并打开 build/GestureHub.app
swift test                       # 单元测试
```

- 发布用 DMG（已签名并公证）：`./scripts/package-release.sh`
- 工作原理、各设备的输入通路、限制：**[ARCHITECTURE.md](ARCHITECTURE.md)** · **[功能记录表](docs/CAPABILITY_LEDGER.md)**

| 文件夹 | 作用 |
| --- | --- |
| `Sources/GestureHub` | macOS 26 原生三栏式 Simulator Hub 应用（SwiftUI · SceneKit 3D 折叠屏舞台） |
| `Sources/gesturectl` | 命令行工具与 MCP v2 / 旧版服务器 |
| `scripts/gesturectl-remote` | 面向 Linux、Windows（`.cmd`）与 WSL 的零依赖远程 CLI 与 HTTP `/api/mcp` 桥接脚本 |
| `Sources/GestureKit` | 手势引擎、0% CPU 冻结、Vision OCR、免代理网络模拟、性能分析器、APFS 快照、Web Hub、AX 树、预算与交接、WebInspector、真机桥接、MCP 服务器 |
| `Sources/SimBridge` | 面向 CoreSimulator、SimulatorKit、AccessibilityPlatformTranslation 与 Vision 的 Objective-C 层 |
| `Packages/ViewInspector` | 面向调试签名模拟器应用的零 TCC 权限 Metal 3D 视图层级检查器 |
| `Packages/SensorReplay` | 可在 iOS/watchOS 应用内消费已暂存传感器时间线的独立 MIT 许可 Swift Package |
| `PhysicalRunner/` | 面向真机 iPhone、iPad 和 Apple Watch 的用户签名加密（AES-256-GCM）XCTest 运行器 |
| `skills/gesturehub/` | 面向 MCP v2 工作流的智能体技能与简明参考文档 |
| `GestureLab/` | 安装到模拟器中用于验证的 iOS 测试应用 |
| `site/` · `docs/` | 16 种语言的官网、用户指南与工程博客 (GitHub Pages) |

## 须知

- GestureHub 依赖 Xcode 的**私有框架**，因此 Xcode 的重大更新可能导致它无法使用。它会在运行时查找所需内容，并告诉你哪些功能不可用。
- 三指及以上的消息格式并未由 Apple 公开，它是根据观察实现的，并已在 iOS 27.0 运行时上验证。
- 真机 iPhone、iPad 和 Apple Watch 自动化可通过 `gesturectl physical` 和 MCP `physical` 使用（需要按会话显式允许 UUID 并解锁设备；锁屏状态下会拒绝输入，但仍允许截屏）。

## 关于 Froloth

**[Froloth](https://github.com/Froloth)** 是由两位充满热情的 iOS 开发者共同创立的开源组织。我们非常注重打造并分享更好的开发环境与工具，同时也积极探索和构建基于智能体的平台与自动化工作流。

## 参与贡献

欢迎在 [Issues](https://github.com/Froloth/GestureHub/issues) 中报告 bug 或提出想法。同样欢迎 Pull Request，以及本 README 的翻译。

## 贡献者

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## 许可证

GestureHub 采用 [GPL-3.0](LICENSE) 许可证；[`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) 采用独立的 MIT 许可证，以便 App 可以嵌入而不受 GPL 约束。检查器图标使用了 [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) 和 [Lucide](https://github.com/lucide-icons/lucide) (ISC)。详情请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

Apple、Xcode、iPhone、iPad、Apple Watch、Apple TV 和 Vision Pro 是 Apple Inc. 的商标。GestureHub 与 Apple 没有任何关联。
