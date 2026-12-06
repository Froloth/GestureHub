<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub アイコン">

# GestureHub

### シミュレーターを、手に持っているかのように触る。

Xcode Simulator に **本物のマルチタッチ** を送る macOS アプリです。<br>
3 本指スワイプ、5 本指ピンチ、Vision Pro の視線とピンチまで、すべてマウスで操作でき、<br>
同じジェスチャーをシナリオ、CLI、MCP で自動化できます。

[English](README.md) · [한국어](README.ko.md) · **日本語** · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#インストール)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#ai-エージェントと-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#コントリビューター)

**[Web サイト](https://bbdyno.github.io/GestureHub/)** · **[ダウンロード](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[技術ノート](ARCHITECTURE.md)** · **[テーマ](https://github.com/bbdyno/gesturehub-themes)**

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
| AI エージェント向け MCP サーバー | - | - | **✓** |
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

</td>
<td width="50%" valign="top">

### 🧪 テストも同じ場所で
画面チェックのステップは基準画像と比較し、差分画像を残します。XCUITest コードへの書き出し、JUnit の出力、シード指定のモンキーテストにも対応しています。

### 🥽 すべてのデバイス、すべてのボタン
iPhone と iPad のサイドボタン、アクションボタン、カメラコントロール、Watch のクラウン、TV のリモコン、折りたたみ iPhone のヒンジ、Vision Pro の視線、ピンチ、視点まで。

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

1. **[GestureHub.dmg をダウンロード](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. DMG を開き、GestureHub をアプリケーションフォルダにドラッグします。
3. シミュレーターを起動してから GestureHub を開きます。ツールバーのデバイスメニューからデバイスを起動することもできます。

GestureHub を初めて使う方は、[ユーザーガイド](https://bbdyno.github.io/GestureHub/guide/) で直接操作、シナリオ、`gesturectl` と MCP の接続方法を順に確認できます。

> [!NOTE]
> **動作要件**: macOS 26 以降、Apple Silicon 搭載 Mac、シミュレーターランタイムを含む Xcode (Xcode 27.2 で動作確認済み)。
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

**Vision Pro**: クリックで注視してピンチ、⌥ ドラッグで両手ピンチ、⌘ ドラッグで視点を周回、⌘⌥ ドラッグで視点を移動、スクロールで Digital Crown を回します。

## コマンドラインと CI

アプリには同じエンジンを使う `gesturectl` が含まれています (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`)。

```bash
gesturectl swipe up --fingers 3                          # 3 本指で上にスワイプ
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # 5 本指でピンチイン
gesturectl run login.json --junit report.xml             # シナリオをテストとして実行し、JUnit で出力
gesturectl run login.json --all-devices                  # 起動中のすべてのデバイスで順に実行
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` は失敗すると 0 以外の終了コードを返すので、GitHub Actions や Jenkins にそのまま組み込めます。

## AI エージェントと MCP

`gesturectl mcp` は 41 個のツールを備えた MCP サーバーです。エージェントはデバイスを借りて (`acquire_device`)、タップ、スワイプ、ピンチ、テキスト入力、スクリーンショット、シナリオ実行を行います。
**デバイスのリース** により、複数のエージェントや人が同じシミュレーターを同時に操作することを防ぎます。エージェントが、人が使用中のデバイスや保護設定されたデバイスを奪うことはありません。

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
- **テーマを探す**: 公開リポジトリ [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes) からテーマを直接インストールするか、`.ghtheme` ファイルをアプリにドロップします。

自作のテーマができたら、テーマリポジトリにプルリクエストで送ってください。

<br clear="right">

## ソースからビルド

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # build/GestureHub.app をビルドして開く
swift test                       # ユニットテスト
```

- リリース用 DMG (署名と公証つき): `./scripts/package-release.sh`
- 仕組み、デバイスごとの入力経路、制限事項: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| フォルダ | 役割 |
| --- | --- |
| `Sources/GestureHub` | macOS アプリ (SwiftUI) |
| `Sources/gesturectl` | コマンドラインツールと MCP サーバー |
| `Sources/GestureKit` | ジェスチャーの計画と再生、シナリオ、画像比較、JUnit、XCUITest への書き出し |
| `Sources/SimBridge` | 実行時に CoreSimulator と SimulatorKit を読み込む Objective-C レイヤー |
| `GestureLab/` | 検証用にシミュレーターへインストールする iOS テストアプリ |
| `docs/` | Web サイト (GitHub Pages) |

## 知っておくと良いこと

- GestureHub は Xcode の **非公開フレームワーク** に依存しているため、Xcode の大きな変更で動かなくなる可能性があります。必要なものは実行時に探し、使えないものがあればお知らせします。
- 3 本指以上のメッセージ形式は Apple が公開していないため、観察をもとに作成し、iOS 27.0 ランタイムで検証しています。
- 実機 (USB またはワイヤレス接続の iPhone) には対応していません。

## コントリビュート

バグやアイデアは [Issues](https://github.com/bbdyno/GestureHub/issues) で報告してください。プルリクエストも、この README の翻訳も歓迎します。

## コントリビューター

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## ライセンス

[GPL-3.0](LICENSE)。インスペクターのアイコンには [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) と [Lucide](https://github.com/lucide-icons/lucide) (ISC) を使用しています。詳しくは [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) をご覧ください。

Apple、Xcode、iPhone、iPad、Apple Watch、Apple TV、Vision Pro は Apple Inc. の商標です。GestureHub は Apple とは無関係です。
