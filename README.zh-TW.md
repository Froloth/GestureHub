<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub 圖示">

# GestureHub

### 像拿在手上一樣操作模擬器。

一款向 Xcode Simulator 傳送**真正多點觸控**的 macOS App。<br>
三指滑動、五指捏合、Vision Pro 的凝視與捏合，全都能用滑鼠完成，<br>
同樣的手勢還能透過情境腳本、CLI 和 MCP 自動化。

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · **繁體中文** · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#安裝)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ai-代理與-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#貢獻者)

**[網站](https://froloth.github.io/GestureHub/)** · **[下載](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[技術說明](ARCHITECTURE.md)** · **[功能清單](docs/CAPABILITY_LEDGER.md)** · **[主題](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="GestureHub 主視窗：中間是 iPhone 螢幕，左側是工具列，右側的檢閱器正在設定捏合手勢">
</picture>

</div>

<br>

## 為什麼選擇 GestureHub

Xcode 的裝置視窗和 Simulator 最多只到**兩根**手指。XCUITest 的座標手勢同樣只到雙指捏合與旋轉。
GestureHub 將 Xcode 所用的同一條輸入路徑通用化，拿掉手指數量的限制，並把你手動完成的操作變成可以重複、錄製和驗證的流程。

|  | Simulator · 裝置視窗 | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| 三指以上的點一下、滑動、捏合 | - | - | **✓**（最多 10 指） |
| 系統邊緣手勢 | ✓ | - | **✓** |
| 用滑鼠直接控制多根手指 | 最多 2 指 | - | **✓** |
| 錄製、重播、情境腳本 | - | 需寫程式 | **✓** |
| 視覺回歸測試（基準圖） | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| 給 AI 代理使用的 MCP 伺服器（AX 樹、WebInspector、交接） | - | - | **✓** |
| 實體 iPhone · iPad · Apple Watch 自動化 | - | ✓ | **✓**（HID · XCTest） |
| Vision Pro 凝視、捏合、雙手捏合 | ✓ | 部分支援 | **✓** |

## 功能

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ 一支滑鼠，多根手指
⇧ 點一下可把手指固定在原處，再拖移就能讓它們一起移動。⌥ 用來捏合和旋轉，⌘ 則只移動單一手指。觸控式軌跡板的捏合與旋轉會原樣轉成兩根手指。

### 🎯 九種精準手勢
點一下、長按、拖移、滑動、捏合、旋轉、捏合 + 旋轉、邊緣、拖放。可用數值設定半徑、角度、時長與緩動曲線，並預覽軌跡。

### ⏺️ 錄製與重播
把手動操作錄成情境腳本，再將手勢、按鈕、文字輸入、畫面檢查、凍結狀態列與位置組合成一個完整流程。

### 🧭 AX 樹、WebInspector 與感測器重播
以精簡差異（delta）讀取模擬器的輔助使用樹，並支援元素操作與編號導引截圖。無需 Safari 即可檢閱 `WKWebView` 頁面（自動遮罩機密資訊），並透過 MIT 授權的 `SensorReplay` SDK 預置多通道感測器時間軸。

</td>
<td width="50%" valign="top">

### 🧪 測試也在同一個地方
畫面檢查步驟會與基準圖比對，並保留差異圖。支援匯出成 XCUITest 程式碼、產生 JUnit 報告、串流 App 日誌或 `--console-pty`、探測裝置功能、預置照片，以及執行指定種子的 monkey 測試。

### 🥽 所有裝置，模擬器與實體裝置
iPhone 與 iPad 的側邊按鈕、動作按鈕和相機控制，Watch 錶冠，TV 遙控器，摺疊 iPhone Duo 即時轉軸角度與旋轉，Vision Pro 凝視與捏合，以及透過 CoreDevice HID 與加密 XCTest 執行器控制實體 iPhone、iPad 與 Apple Watch。

### 🤖 專為代理打造的 MCP v2 與預算管理
8 個多工動作的 MCP v2 領域工具（工具 Schema 縮減 48%、結構化 JSON 與精簡摘要、1x JPEG 截圖，以及 `--legacy-tools` 相容原有 41 個工具）、自動主機 RAM 與磁碟開機預算、外部工具偵測，以及禮貌性的代理交接機制。

### 🎨 熟悉的配色
Dracula、Nord、Tokyo Night、Catppuccin、Gruvbox、Solarized、One Dark、GitHub。每個主題只是一個 JSON 檔，你也可以自己做一個並分享出去。

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Dracula 主題下的情境腳本分頁">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Catppuccin Latte 主題下的裝置分頁">
</div>

## 安裝

1. **[下載 GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. 打開 DMG，把 GestureHub 拖到「應用程式」檔案夾。
3. 啟動一個模擬器，再打開 GestureHub。也可以從工具列的裝置選單啟動裝置。

第一次使用 GestureHub？[使用指南](https://froloth.github.io/GestureHub/guide/)會一步步介紹直接控制、情境腳本，以及如何連接 `gesturectl` 和 MCP。

> [!NOTE]
> **系統需求**：macOS 26 或以上版本、搭載 Apple 晶片的 Mac、含模擬器執行環境的 Xcode（已在 Xcode 27.2 測試）。
> App 以 Developer ID 簽署並經過 Apple 公證。由於直接使用 Xcode 的模擬器框架，因此在這裡發佈，而不是透過 App Store。
> App 支援 16 種語言，並跟隨 Mac 的語言設定。你也可以在「設定 > 一般」中選擇語言。

## 直接控制

在中間的螢幕上使用滑鼠或觸控式軌跡板，動作就會以多點觸控的形式傳到模擬器。上方的提示列會告訴你目前按住的輔助鍵會做什麼，每根碰到螢幕的手指都會顯示編號與軌跡。

| 輸入 | 結果 |
| --- | --- |
| **拖移** | 依左側工具列設定的手指數（⌘1-⌘5）並排觸碰 |
| **⇧ 點一下** | 在該位置固定一根手指（最多 10 根）。⇧ 點一下已固定的手指可移除，⇧ 拖移可移動它 |
| 拖移 *（已有固定手指時）* | 所有固定的手指一起移動。直接點一下即為 N 指點一下 |
| **⌥ 拖移** | 捏合與旋轉（若有固定手指，則以它們的中心為基準） |
| **⌘ 拖移** *（已有固定手指時）* | 固定的手指保持按住，只有游標所在的手指移動 |
| **⌥⇧ 拖移** | 多根手指平行移動 |
| 從邊緣拖移 | 主畫面指示條、通知中心等系統手勢（按住 ⌃ 可關閉） |
| 觸控式軌跡板 | 捏合與旋轉視為兩根手指，捲動視為單指拖移 |
| 按右鍵 | 固定手指、點一下或長按、設定手勢起點、拷貝座標 |
| 鍵盤 | 先點一下螢幕，再打字即可把按鍵送到裝置（支援韓文輸入） |
| Esc | 清除所有固定的手指 |

**Vision Pro**：點一下即凝視並捏合，⌥ 拖移為雙手捏合，⌘ 拖移環繞視角，⌘⌥ 拖移移動視角，捲動則轉動 Digital Crown。

## 命令列與 CI

App 內附 `gesturectl`，使用同一套引擎（`/Applications/GestureHub.app/Contents/MacOS/gesturectl`）。

```bash
gesturectl swipe up --fingers 3                          # 三指向上滑動
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # 五指向內捏合
gesturectl ax describe                                   # 輔助使用（AX）樹（或精簡差異）
gesturectl ax tap --label "Sign In"                      # 依 AX 標籤 / 識別碼 / 角色點擊
gesturectl logs com.example.App --seconds 5              # 串流 App 統一日誌
gesturectl webinspector list                             # 無需 Safari 的 WKWebView 目標（模擬器與 USB）
gesturectl budget --json                                 # 主機模擬器開機預算與持有者
gesturectl physical list                                 # 已連接的實體 iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # 把情境腳本當成測試執行，輸出 JUnit
gesturectl run login.json --all-devices                  # 在所有已啟動的裝置上依序執行
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` 失敗時會回傳非零結束碼，可以直接放進 GitHub Actions 或 Jenkins。

## AI 代理與 MCP

`gesturectl mcp` 會執行一個高 Token 效率的 **MCP v2** 伺服器，提供 8 個多工動作的領域工具（`device`、`gesture`、`input`、`inspect`、`app`、`library`、`webinspector`、`physical`），能將 `tools/list` 縮減 48%、回傳附帶單行摘要的 `structuredContent`、支援可選編號 AX 導引線的 1x JPEG 截圖，並在操作回應中直接帶回 AX 差異（`describe: true`）。傳入 `--legacy-tools` 即可保留原有的 41 個獨立工具名稱。內附開箱即用的代理技能檔案：[`skills/gesturehub/`](skills/gesturehub/SKILL.md)。

**裝置租用、資源預算與協作交接**可避免多個代理與使用者同時操作同一台模擬器：主機 RAM 與磁碟預算可防止無節制開機（並永遠為 Xcode Previews 保留 1 個名額），能安全偵測外部 `xcodebuild` / `simctl` 執行，絕不會搶走受保護或正在被人操作的裝置，且代理之間可透過 `handoff` 禮貌地請求或釋放裝置。

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## 主題

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="主題設定">

在「設定」（⌘,）> **主題** 中選擇，或從「顯示方式」>「主題」快速切換。

- 基本：系統、淺色、深色
- 12 款開發工具配色：Catppuccin Latte 和 Mocha、Dracula、GitHub Dark 和 Light、Gruvbox Dark 和 Light、Nord、One Dark、Solarized Dark 和 Light、Tokyo Night
- **半透明**：裝置後方的畫布會透出桌面。開啟「減少透明度」時會關閉此效果。
- **瀏覽主題**：直接從公開儲存庫 [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) 安裝主題，或把 `.ghtheme` 檔拖到 App 上。

做了自己的主題嗎？歡迎向主題儲存庫送出 Pull Request。

<br clear="right">

## 從原始碼建置

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # 建置並打開 build/GestureHub.app
swift test                       # 單元測試
```

- 發佈用 DMG（已簽署並公證）：`./scripts/package-release.sh`
- 運作原理、各裝置的輸入路徑、限制：**[ARCHITECTURE.md](ARCHITECTURE.md)** 與 **[功能清單](docs/CAPABILITY_LEDGER.md)**

| 檔案夾 | 用途 |
| --- | --- |
| `Sources/GestureHub` | macOS App (SwiftUI) |
| `Sources/gesturectl` | 命令列工具與 MCP v2 / 舊版伺服器 |
| `Sources/GestureKit` | 手勢引擎、AX 樹、預算/交接、WebInspector、SensorReplay 預置、實體裝置橋接、MCP 伺服器 |
| `Sources/SimBridge` | 負責 CoreSimulator、SimulatorKit 與 AccessibilityPlatformTranslation 的 Objective-C 層 |
| `Packages/SensorReplay` | 獨立的 MIT 授權 Swift 套件，供 iOS/watchOS App 在內部讀取預置的感測器時間軸 |
| `PhysicalRunner/` | 供實體 iPhone、iPad 與 Apple Watch 使用的使用者簽署加密（AES-256-GCM）XCTest 執行器 |
| `skills/gesturehub/` | 適用於 MCP v2 工作流程的代理技能與精簡參考文件 |
| `GestureLab/` | 安裝到模擬器中用來驗證的 iOS 測試 App |
| `docs/` | 網站 (GitHub Pages) |

## 注意事項

- GestureHub 依賴 Xcode 的**私有框架**，因此 Xcode 的重大更新可能讓它無法運作。它會在執行階段尋找所需的項目，並告訴你哪些功能無法使用。
- 三指以上的訊息格式並未由 Apple 公開，而是根據觀察實作，並已在 iOS 27.0 執行環境上驗證。
- 透過 `gesturectl physical` 與 MCP `physical` 支援實體 iPhone、iPad 與 Apple Watch 自動化（需依工作階段明確允許 UUID 且裝置需解鎖；裝置處於密碼鎖定時會拒絕輸入，但仍允許截圖）。

## 關於 Froloth

**[Froloth](https://github.com/Froloth)** 是由兩位充滿熱忱的 iOS 開發者共同創立的開源組織。我們致力於打造並分享更好的開發環境與工具，也積極探索與開發以代理為基礎的平台與自動化工作流程。

## 參與貢獻

歡迎在 [Issues](https://github.com/Froloth/GestureHub/issues) 回報 bug 或提出想法。也歡迎 Pull Request，以及這份 README 的翻譯。

## 貢獻者

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## 授權

GestureHub 採用 [GPL-3.0](LICENSE) 授權；[`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) 則獨立採用 MIT 授權，讓 App 可以嵌入而不受 GPL 條款限制。檢閱器圖示使用 [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) 和 [Lucide](https://github.com/lucide-icons/lucide) (ISC)。詳情請見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

Apple、Xcode、iPhone、iPad、Apple Watch、Apple TV 和 Vision Pro 是 Apple Inc. 的商標。GestureHub 與 Apple 沒有任何關聯。
