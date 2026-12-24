<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub アイコン">

# GestureHub

### シミュレーターを、手に持っているかのように触る。

Xcode Simulator に **本物のマルチタッチ** を送り、**統合シミュレーターハブ** から全デバイスを管理する macOS アプリです。<br>
10 本指ジェスチャー、iPhone Duo 3D ヒンジステージ、CPU 0% の瞬時フリーズ、0.26 秒の Vision OCR、プロキシ不要のネットワークモックに加え、<br>
ブラウザや Linux · Windows からのリモート CLI & MCP v2 自動化まで 1 つにまとめています。

[English](README.md) · [한국어](README.ko.md) · **日本語** · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#インストール)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ai-エージェントと-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#コントリビューター)

**[Web サイト](https://froloth.github.io/GestureHub/ja/)** · **[ユーザーガイド](https://froloth.github.io/GestureHub/ja/guide/)** · **[ブログ](https://froloth.github.io/GestureHub/ja/blog/)** · **[ダウンロード](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[技術ノート](ARCHITECTURE.md)** · **[機能一覧表](docs/CAPABILITY_LEDGER.md)** · **[テーマ](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="GestureHub のメインウィンドウ: 中央に iPhone の画面、左にツールバー、右にピンチジェスチャーを設定中のインスペクター">
</picture>

</div>

<br>

## GestureHub を使う理由

Xcode のデバイスウィンドウと Simulator で使えるのは **2 本** の指までです。XCUITest の座標ジェスチャーも 2 本指のピンチと回転が限界です。
GestureHub は Xcode と同じ入力経路を汎用化して指の本数の制限をなくし、手で行った操作を繰り返し、記録し、検証できるものに変えます。

|  | Simulator · デバイスウィンドウ | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| 3 本指以上でのタップ、スワイプ、ピンチ | - | - | **✓** (最大 10 本) |
| システムのエッジジェスチャー | ✓ | - | **✓** |
| マウスで複数の指を直接操作 | 2 本まで | - | **✓** |
| 記録、再生、シナリオ | - | コードで | **✓** |
| ビジュアルリグレッションテスト (基準画像) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| AI エージェント向け MCP サーバー (AX ツリー、WebInspector、ハンドオフ) | - | - | **✓** |
| CPU 0% の瞬時フリーズ (&lt;10 ms) · APFS CoW スナップショット · &lt;5 ms インストールキャッシュ | - | - | **✓** |
| 0.26 秒の Vision OCR · プロキシ不要の `URLSession` ネットワークモック · CPU プロファイラー | - | - | **✓** |
| iPhone Duo 3D ヒンジステージ · 1:1 位置移動 · 正面に戻す (`⌥⌘0`) · デフォルトに戻す (`⌘0`) | 一部 | - | **✓** |
| VM 不要の Linux · Windows · ブラウザ向けリモート Web Hub &amp; MCP | - | - | **✓** |
| 実機 iPhone · iPad · Apple Watch の自動化 | - | ✓ | **✓** (HID · XCTest) |
| Vision Pro の視線、ピンチ、両手ピンチ | ✓ | 一部 | **✓** |

## 機能

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ 1 つのマウスで何本もの指を
⇧ クリックで指をその場に固定し、ドラッグでまとめて動かします。⌥ でピンチと回転、⌘ で 1 本の指だけを動かせます。トラックパッドのピンチと回転は、そのまま 2 本の指になります。

### 🎯 9 種類の精密なジェスチャー
タップ、長押し、ドラッグ、スワイプ、ピンチ、回転、ピンチ + 回転、エッジ、ドラッグ&ドロップ。半径、角度、時間、イージングを数値で指定し、軌跡をプレビューできます。

### ⏺️ 記録と再生
手で行った操作をシナリオとして記録し、ジェスチャー、ボタン、テキスト入力、画面チェック、ステータスバーの固定、位置情報を 1 つのフローにまとめられます。

### 🧭 AX ツリー、WebInspector、センサーリプレイ
シミュレーターのアクセシビリティツリーをコンパクトな差分 (delta) で読み取り、要素ごとのアクションや番号ガイド付きスクリーンショットに対応します。Safari なしで `WKWebView` ページを検査でき (シークレットの自動マスク付き)、MIT ライセンスの `SensorReplay` SDK でマルチチャンネルのセンサータイムラインをステージングできます。

</td>
<td width="50%" valign="top">

### 🧪 テスト、診断、高速ランタイム
CPU 0% の瞬時フリーズ (`freeze`)、APFS Copy-on-Write スナップショット (`saved`)、`<5 ms` の Mach-O `LC_UUID` インストールキャッシュ (`app-cache`)、0.26 秒の Vision OCR テキスト指定タップ (`ocr tap`)、プロキシ不要の `URLSession` ネットワークキャプチャ・障害モック (`net`)、Speedscope CPU プロファイラー (`profile`)、HIG アクセシビリティ自動監査 (`ax audit`)、JUnit、XCUITest 書き出し、シード指定のモンキーテストに対応しています。

### 🥽 3D 折りたたみ、Vision Pro、実機、Web Hub
31 ボーン構成の iPhone Duo 3D ヒンジステージ (0.05 ms ゼロコピーライブ画面、ボーンスキニング 3D レイキャスト、`⌥` / `⌥⇧` マルチタッチ指サークルの投影、3D 物理チタンボタン、1:1 デバイス位置移動、`⌥⌘0` 正面に戻す・`⌘0` デフォルトに戻す、両面キャプチャ)、iPhone / iPad ボタン、Watch のクラウンとペアリング、TV リモコン、Vision Pro の視線・ピンチ、実機向け CoreDevice HID と暗号化 XCTest ランナーに加え、内蔵 Web Hub (`serve`) と `gesturectl-remote` で Linux、Windows、ブラウザからも操作できます。

### 🤖 エージェント向け MCP v2 とリソース予算
8 個のアクション多重化 MCP v2 ドメインツール (ツールスキーマ 48% 削減、構造化 JSON + 1 行サマリー、1 倍 JPEG スクリーンショット、従来の 41 ツール互換の `--legacy-tools`)、ホストの RAM・ディスクに基づく自動起動予算、外部ツール検知、協調的なエージェントハンドオフを備えています。

### 🎨 おなじみの配色
Dracula、Nord、Tokyo Night、Catppuccin、Gruvbox、Solarized、One Dark、GitHub。テーマは 1 つの JSON ファイルなので、自分で作って共有することもできます。

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Dracula テーマのシナリオタブ">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Catppuccin Latte テーマのデバイスタブ">
</div>

## インストール

1. **[GestureHub.dmg をダウンロード](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. DMG を開き、GestureHub をアプリケーションフォルダにドラッグします。
3. シミュレーターを起動してから GestureHub を開きます。ツールバーのデバイスメニューからデバイスを起動することもできます。

GestureHub を初めて使う方は、[ユーザーガイド](https://froloth.github.io/GestureHub/ja/guide/) で直接操作、シナリオ、`gesturectl` と MCP の接続方法を順に確認できます。

> [!NOTE]
> **動作要件**: macOS 26 以降、Apple Silicon 搭載 Mac、シミュレーターランタイムを含む Xcode (Xcode 27.3 で動作確認済み)。
> アプリは Developer ID で署名され、Apple の公証を受けています。Xcode のシミュレーターフレームワークを直接使うため、App Store ではなくここで配布しています。
> アプリは16言語に対応し、Macの言語設定に従います。設定 > 一般 で言語を選ぶこともできます。

## 直接操作

中央の画面上でマウスやトラックパッドを使うと、その動きがマルチタッチとしてシミュレーターに届きます。上部のヒントバーには押している修飾キーで何が起きるかが表示され、触れている指にはそれぞれ番号と軌跡が表示されます。

| 入力 | 動作 |
| --- | --- |
| **ドラッグ** | 左のツールバーで設定した本数 (⌘1-⌘5) の指を横に並べてタッチ |
| **⇧ クリック** | その位置に指を固定 (最大 10 本)。固定した指を ⇧ クリックすると解除、⇧ ドラッグで移動 |
| ドラッグ *(固定した指がある状態)* | 固定したすべての指が一緒に動く。単なるクリックは N 本指タップ |
| **⌥ ドラッグ** | ピンチと回転 (固定した指があればその中心が基準) |
| **⌘ ドラッグ** *(固定した指がある状態)* | 固定した指は置いたまま、カーソルの指だけが動く |
| **⌥⇧ ドラッグ** | 複数の指を平行に動かす |
| 端からドラッグ | ホームインジケーターや通知センターなどのシステムジェスチャー (⌃ を押していると無効) |
| トラックパッド | ピンチと回転は 2 本指として、スクロールは 1 本指のドラッグとして送る |
| 右クリック | 指の固定、タップや長押し、ジェスチャーの開始点の設定、座標のコピー |
| キーボード | 画面をクリックしてから入力すると、キーがデバイスに送られる (韓国語入力にも対応) |
| Esc | 固定した指をすべて解除 |
| **右ドラッグ · ⇧ スクロール** *(3D Duo)* | 3D デバイスモデルの位置を 1:1 で自由に移動 (下部 3D バーの **位置移動** モードでも通常ドラッグ・スクロールで移動) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** は回転・移動した 3D 視点を正面中央に戻す。**⌘0** は現在の折りたたみ角度を維持したまま、向き、3D 回転と位置・ズーム、固定した指、フリーズ状態をデフォルトに戻す |

**Vision Pro**: クリックで注視してピンチ、⌥ ドラッグで両手ピンチ、⌘ ドラッグで視点を周回、⌘⌥ ドラッグで視点を移動、スクロールで Digital Crown を回します。

## コマンドラインと CI

アプリには同じエンジンを使う `gesturectl` が含まれています (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`)。

```bash
gesturectl swipe up --fingers 3                          # 3 本指で上にスワイプ
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # 5 本指でピンチイン
gesturectl ax describe                                   # アクセシビリティ (AX) ツリー (またはコンパクトな差分)
gesturectl ax tap --label "Sign In"                      # AX ラベル / 識別子 / ロールでタップ
gesturectl ax audit                                      # HIG アクセシビリティ自動監査 (44pt ターゲット、ラベル欠落)
gesturectl ocr tap "Sign In"                             # 0.26 秒の Vision OCR テキスト抽出と即時タップ
gesturectl freeze && gesturectl thaw                     # CPU 0% の瞬時フリーズと <10 ms 復帰
gesturectl saved save clean-auth                         # APFS Copy-on-Write による瞬時シミュレータースナップショット
gesturectl net mock-add "/api/pay" --status 503          # プロキシ不要のインプロセス URLSession 障害モック
gesturectl profile com.example.App --secs 5 --out p.json # Speedscope 互換の CPU サンプリングプロファイラー
gesturectl serve --port 8080 --lan --token T             # ライブ Web Hub + 共有リンク + リモート /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # Linux、Windows、WSL からのリモート CLI & MCP ブリッジ
gesturectl logs com.example.App --seconds 5              # アプリの統合ログをストリーミング
gesturectl webinspector list                             # Safari 不要の WKWebView 対象 (シミュレーター・USB)
gesturectl budget --json                                 # ホストのシミュレーター起動予算と所有者一覧
gesturectl physical list                                 # 接続済みの実機 iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # シナリオをテストとして実行し、JUnit で出力
gesturectl run login.json --all-devices                  # 起動中のすべてのデバイスで順に実行
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` は失敗すると 0 以外の終了コードを返すので、GitHub Actions や Jenkins にそのまま組み込めます。

## AI エージェントと MCP

`gesturectl mcp` は、8 個のアクション多重化ドメインツール (`device`、`gesture`、`input`、`inspect`、`app`、`library`、`webinspector`、`physical`) を備えたトークン効率の高い **MCP v2** サーバーを起動します。`tools/list` のサイズを 48% 削減し、`structuredContent` と 1 行サマリーを返し、番号付き AX ガイドを添えられる 1 倍 JPEG スクリーンショットや操作応答への AX 差分の同梱 (`describe: true`) に対応しています。従来の 41 個のツール名をそのまま使う場合は `--legacy-tools` を渡してください。すぐ使えるエージェントスキルも [`skills/gesturehub/`](skills/gesturehub/SKILL.md) に同梱されています。

**デバイスのリース、起動予算、協調ハンドオフ**により、複数のエージェントや人が同じシミュレーターで衝突することを防ぎます。ホストの RAM・ディスクに基づく予算で無制限な起動を抑え (Xcode Previews 用に常に 1 スロットを確保)、外部の `xcodebuild` / `simctl` 実行を安全に検知し、人が操作中のデバイスや保護設定されたデバイスは奪わず、エージェントは `handoff` で丁寧にデバイスの引き渡しをリクエストまたは解放できます。

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## テーマ

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="テーマ設定">

設定 (⌘,) > **テーマ** で選ぶか、表示 > テーマ からすばやく切り替えられます。

- 基本: システム、ライト、ダーク
- 開発ツールでおなじみの 12 パレット: Catppuccin Latte と Mocha、Dracula、GitHub Dark と Light、Gruvbox Dark と Light、Nord、One Dark、Solarized Dark と Light、Tokyo Night
- **半透明**: デバイスの背後のキャンバスからデスクトップが透けて見えます。「透明度を下げる」がオンのときは無効になります。
- **テーマを探す**: 公開リポジトリ [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) からテーマを直接インストールするか、`.ghtheme` ファイルをアプリにドロップします。

自作のテーマができたら、テーマリポジトリにプルリクエストで送ってください。

<br clear="right">

## ソースからビルド

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # build/GestureHub.app をビルドして開く
swift test                       # ユニットテスト
```

- リリース用 DMG (署名と公証つき): `./scripts/package-release.sh`
- 仕組み、デバイスごとの入力経路、制限事項: **[ARCHITECTURE.md](ARCHITECTURE.md)** · **[機能一覧表](docs/CAPABILITY_LEDGER.md)**

| フォルダ | 役割 |
| --- | --- |
| `Sources/GestureHub` | macOS 26 ネイティブの 3 カラム Simulator Hub アプリ (SwiftUI · SceneKit 3D 折りたたみステージ) |
| `Sources/gesturectl` | コマンドラインツールと MCP v2 / レガシーサーバー |
| `scripts/gesturectl-remote` | Linux、Windows (`.cmd`)、WSL 用の依存ゼロのリモート CLI & HTTP `/api/mcp` ブリッジ |
| `Sources/GestureKit` | ジェスチャーエンジン、CPU 0% フリーズ、Vision OCR、プロキシ不要ネットモック、プロファイラー、APFS スナップショット、Web Hub、AX ツリー、予算・ハンドオフ、WebInspector、実機ブリッジ、MCP サーバー |
| `Sources/SimBridge` | CoreSimulator、SimulatorKit、AccessibilityPlatformTranslation、Vision 用の Objective-C レイヤー |
| `Packages/ViewInspector` | デバッグ署名済みシミュレーターアプリ向けの TCC 不要 Metal 3D ビュー階層インスペクター |
| `Packages/SensorReplay` | iOS / watchOS アプリ内でステージング済みセンサータイムラインを利用できる独立した MIT ライセンスの Swift パッケージ |
| `PhysicalRunner/` | 実機 iPhone、iPad、Apple Watch 用のユーザー署名済み・暗号化 (AES-256-GCM) XCTest ランナー |
| `skills/gesturehub/` | MCP v2 ワークフロー用のエージェントスキルと簡潔なリファレンス文書 |
| `GestureLab/` | 検証用にシミュレーターへインストールする iOS テストアプリ |
| `site/` · `docs/` | 16 言語対応の Web サイト、ユーザーガイド、エンジニアリングブログ (GitHub Pages) |

## 知っておくと良いこと

- GestureHub は Xcode の **非公開フレームワーク** に依存しているため、Xcode の大きな変更で動かなくなる可能性があります。必要なものは実行時に探し、使えないものがあればお知らせします。
- 3 本指以上のメッセージ形式は Apple が公開していないため、観察をもとに作成し、iOS 27.0 ランタイムで検証しています。
- 実機 iPhone、iPad、Apple Watch の自動化は `gesturectl physical` と MCP `physical` で利用できます (セッションごとの明示的な UUID 許可とロック解除が必要です。パスコードロック中は入力を拒否し、スクリーンショットのみ許可します)。

## Froloth について

**[Froloth](https://github.com/Froloth)** は、情熱あふれる 2 人の iOS 開発者がともに作るオープンソース組織です。より良い開発環境やツールを考え、作って共有することに深い関心を寄せており、エージェントベースのプラットフォームや自動化ワークフローの探求と開発にも積極的に取り組んでいます。

## コントリビュート

バグやアイデアは [Issues](https://github.com/Froloth/GestureHub/issues) で報告してください。プルリクエストも、この README の翻訳も歓迎します。

## コントリビューター

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## ライセンス

GestureHub 本体は [GPL-3.0](LICENSE)、[`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) はアプリに GPL の義務なく組み込めるよう独立した MIT ライセンスです。インスペクターのアイコンには [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) と [Lucide](https://github.com/lucide-icons/lucide) (ISC) を使用しています。詳しくは [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) をご覧ください。

Apple、Xcode、iPhone、iPad、Apple Watch、Apple TV、Vision Pro は Apple Inc. の商標です。GestureHub は Apple とは無関係です。
