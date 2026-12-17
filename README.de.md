<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub-Symbol">

# GestureHub

### Bedien den Simulator, als hättest du ihn in der Hand.

Eine macOS-App, die **echtes Multi-Touch** an den Xcode-Simulator sendet und deine Geräteflotte in einem **einheitlichen Simulator Hub** verwaltet.<br>
10-Finger-Gesten, 3D-Scharnierbühne fürs iPhone Duo, sofortiges Einfrieren mit 0 % CPU-Last, Vision-OCR in 0,26 s und proxyfreies Netzwerk-Mocking,<br>
dazu Remote-CLI- & MCP-v2-Automatisierung für Browser, Linux und Windows an einem Ort.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · **Deutsch** · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installation)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ki-agenten-und-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#mitwirkende)

**[Website](https://froloth.github.io/GestureHub/de/)** · **[Anleitung](https://froloth.github.io/GestureHub/de/guide/)** · **[Blog](https://froloth.github.io/GestureHub/de/blog/)** · **[Download](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Technische Details](ARCHITECTURE.md)** · **[Funktionsübersicht](docs/CAPABILITY_LEDGER.md)** · **[Themes](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Hauptfenster von GestureHub: ein iPhone-Bildschirm in der Mitte, links die Werkzeugleiste und rechts der Inspektor, in dem eine Pinch-Geste eingerichtet wird">
</picture>

</div>

<br>

## Warum GestureHub

Das Gerätefenster von Xcode und der Simulator kommen über **zwei** Finger nicht hinaus. Auch die koordinatenbasierten Gesten von XCUITest enden bei Pinch und Drehen mit zwei Fingern.
GestureHub verallgemeinert denselben Eingabeweg, den Xcode nutzt, hebt die Fingergrenze auf und macht aus Handarbeit etwas, das du wiederholen, aufzeichnen und überprüfen kannst.

|  | Simulator · Gerätefenster | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Tippen, Wischen, Pinch mit 3+ Fingern | - | - | **✓** (bis zu 10) |
| System-Randgesten | ✓ | - | **✓** |
| Direkte Mehrfingersteuerung mit der Maus | bis zu 2 | - | **✓** |
| Aufzeichnen, Abspielen, Szenarien | - | im Code | **✓** |
| Visuelle Regressionstests (Referenzbilder) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| MCP-Server für KI-Agenten (AX-Baum, WebInspector, Handoff) | - | - | **✓** |
| Sofortiges Einfrieren mit 0 % CPU (&lt;10 ms) · APFS-CoW-Snapshots · &lt;5 ms Installations-Cache | - | - | **✓** |
| Vision-OCR in 0,26 s · proxyfreies `URLSession`-Netzwerk-Mocking · CPU-Profiler | - | - | **✓** |
| iPhone Duo 3D-Scharnierbühne · 1:1-Verschieben · Frontansicht (`⌥⌘0`) · Zurücksetzen (`⌘0`) | teilweise | - | **✓** |
| VM-freies Remote-Web-Hub &amp; MCP für Linux · Windows · Browser | - | - | **✓** |
| Automatisierung für physische iPhone · iPad · Apple Watch | - | ✓ | **✓** (HID · XCTest) |
| Blick, Pinch und beidhändiger Pinch auf der Vision Pro | ✓ | teilweise | **✓** |

## Funktionen

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Viele Finger, eine Maus
Mit ⇧-Klick setzt du Finger fest, dann ziehst du, um alle gemeinsam zu bewegen. ⌥ macht Pinch und Drehen, ⌘ bewegt einen einzelnen Finger für sich. Pinch und Drehen auf dem Trackpad werden direkt zu zwei Fingern.

### 🎯 Neun präzise Gesten
Tippen, langes Drücken, Ziehen, Wischen, Pinch, Drehen, Pinch + Drehen, Randgeste, Drag-and-Drop. Radius, Winkel, Dauer und Easing stellst du als Zahlen ein und siehst den Pfad vorab.

### ⏺️ Aufzeichnen und abspielen
Zeichne deine Handgriffe als Szenario auf und kombiniere dann Gesten, Tasten, Texteingabe, Bildschirmprüfungen, eine eingefrorene Statusleiste und den Standort zu einem Ablauf.

### 🧭 AX-Baum, WebInspector & SensorReplay
Lies Simulator-Bedienungshilfen-Bäume (AX) mit kompakten Deltas, Elementaktionen und nummerierten Screenshot-Hilfslinien. Untersuche `WKWebView`-Seiten ohne Safari (mit automatischer Maskierung sensibler Daten) und bereite mit dem MIT-lizenzierten `SensorReplay` SDK mehrkanalige Sensorzeitachsen vor.

</td>
<td width="50%" valign="top">

### 🧪 Tests, Diagnose & Turbo-Laufzeit
Sofortiges Einfrieren mit 0 % CPU (`freeze`), APFS-Copy-on-Write-Snapshots (`saved`), `<5 ms` Mach-O-`LC_UUID`-Installations-Cache (`app-cache`), Vision-OCR-Klick per Text in 0,26 s (`ocr tap`), proxyfreie `URLSession`-Netzwerkaufzeichnung & Fehler-Mocking (`net`), Speedscope-CPU-Profiler (`profile`), HIG-Barrierefreiheits-Audits (`ax audit`), JUnit, XCUITest-Export und Monkey-Tests mit festem Seed.

### 🥽 3D-Foldable, Vision Pro, physische Geräte & Web Hub
3D-Scharnierbühne mit 31 Knochen fürs iPhone Duo (0,05 ms Zero-Copy-Live-Bildschirme, Bone-Skinned-3D-Raycasting, projizierte `⌥`/`⌥⇧`-Multi-Touch-Kreise, physische 3D-Titantasten, 1:1-Geräteverschiebung, `⌥⌘0` Frontansicht & `⌘0` Auf Standard zurücksetzen, Dual-Aufnahme), iPhone-/iPad-Tasten, Watch-Krone & Kopplung, TV-Fernbedienung, Blick/Pinch auf der Vision Pro, physische Steuerung per CoreDevice HID & verschlüsseltem XCTest-Runner sowie ein integriertes Web Hub (`serve`) und `gesturectl-remote` für Linux, Windows und Browser.

### 🤖 Agentenbereites MCP v2 & Budgets
8 aktionsgemultiplexte MCP v2-Domänenwerkzeuge (48 % kleineres Tool-Schema, strukturiertes JSON + kompakte Zusammenfassungen, 1x-JPEG-Bildschirmfotos, `--legacy-tools` für die ursprünglichen 41 Werkzeuge), automatische Host-RAM-/Speicherbudgets fürs Starten, Erkennung externer Werkzeuge und kooperatives Agent-Handoff.

### 🎨 Farben, die du schon kennst
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Ein Theme ist eine einzige JSON-Datei, du kannst also eigene erstellen und teilen.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Tab Szenario im Theme Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Tab Gerät im Theme Catppuccin Latte">
</div>

## Installation

1. **[GestureHub.dmg herunterladen](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Öffne das DMG und zieh GestureHub in den Ordner „Programme“.
3. Starte einen Simulator und öffne GestureHub. Du kannst ein Gerät auch über das Gerätemenü in der Symbolleiste starten.

Neu bei GestureHub? Die [Anleitung](https://froloth.github.io/GestureHub/de/guide/) führt durch die direkte Steuerung, Szenarien und die Anbindung von `gesturectl` und MCP.

> [!NOTE]
> **Voraussetzungen**: macOS 26 oder neuer, ein Mac mit Apple Silicon, Xcode mit Simulator-Runtimes (getestet mit Xcode 27.3).
> Die App ist mit einer Developer ID signiert und von Apple notarisiert. Sie nutzt die Simulator-Frameworks von Xcode direkt und wird deshalb hier statt im App Store verteilt.
> Die App gibt es in 16 Sprachen, sie folgt der Sprache deines Mac. Du kannst die Sprache auch unter Einstellungen > Allgemein wählen.

## Direkte Steuerung

Bedienst du den Bildschirm in der Mitte mit Maus oder Trackpad, kommt die Bewegung als Multi-Touch im Simulator an. Die Hinweisleiste oben zeigt, was die gerade gehaltenen Sondertasten bewirken, und jeder Finger, der den Bildschirm berührt, zeigt seine Nummer und seine Spur.

| Eingabe | Ergebnis |
| --- | --- |
| **Ziehen** | Berührt mit so vielen nebeneinanderliegenden Fingern, wie links in der Werkzeugleiste eingestellt (⌘1-⌘5) |
| **⇧-Klick** | Setzt dort einen Finger fest (bis zu 10). ⇧-Klick auf einen festgesetzten Finger entfernt ihn, ⇧-Ziehen verschiebt ihn |
| Ziehen *(mit festgesetzten Fingern)* | Alle festgesetzten Finger bewegen sich gemeinsam. Ein einfacher Klick ist ein Tippen mit N Fingern |
| **⌥-Ziehen** | Pinch und Drehen (um den Mittelpunkt der festgesetzten Finger, falls vorhanden) |
| **⌘-Ziehen** *(mit festgesetzten Fingern)* | Die festgesetzten Finger bleiben liegen, nur der Finger am Cursor bewegt sich |
| **⌥⇧-Ziehen** | Bewegt mehrere Finger parallel |
| Ziehen vom Rand | Systemgesten wie der Home-Indikator und die Mitteilungszentrale (⌃ halten, um sie abzuschalten) |
| Trackpad | Pinch und Drehen als zwei Finger, Scrollen als Ziehen mit einem Finger |
| Rechtsklick | Finger festsetzen, Tippen oder langes Drücken, Startpunkt einer Geste festlegen, Koordinaten kopieren |
| Tastatur | Klick auf den Bildschirm, dann gehen Tastatureingaben an das Gerät (inklusive koreanischer Eingabe) |
| Esc | Entfernt alle festgesetzten Finger |
| **Rechtsklick-Ziehen · ⇧-Scrollen** *(3D Duo)* | Verschiebt die Position des 3D-Gerätemodells frei im Verhältnis 1:1 (oder wähle **Verschieben** in der unteren 3D-Leiste) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** richtet die gedrehte/verschobene 3D-Ansicht unter Beibehaltung des Scharnierwinkels wieder mittig nach vorn aus; **⌘0** setzt Drehung, Scharnier (180°), 3D-Ansicht & -Position, festgesetzte Finger und Einfrierzustand auf Standard zurück |

**Vision Pro**: Klicken blickt und macht Pinch, ⌥-Ziehen ist ein beidhändiger Pinch, ⌘-Ziehen kreist um den Blickpunkt, ⌘⌥-Ziehen verschiebt den Blickpunkt, und Scrollen dreht die Digital Crown.

## Kommandozeile und CI

Die App enthält `gesturectl`, das dieselbe Engine nutzt (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # mit drei Fingern nach oben wischen
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # Pinch nach innen mit fünf Fingern
gesturectl ax describe                                   # Bedienungshilfen-Baum (oder kompaktes Delta)
gesturectl ax tap --label "Sign In"                      # Tippen per AX-Label / Identifier / Rolle
gesturectl ax audit                                      # automatisches HIG-Barrierefreiheits-Audit (44pt-Ziele, Labels)
gesturectl ocr tap "Sign In"                             # Vision-OCR-Texterkennung in 0,26 s und sofortiges Tippen
gesturectl freeze && gesturectl thaw                     # sofortiges Einfrieren mit 0 % CPU und Aufwecken in <10 ms
gesturectl saved save clean-auth                         # sofortiger APFS-Copy-on-Write-Simulator-Snapshot
gesturectl net mock-add "/api/pay" --status 503          # proxyfreies In-Process-URLSession-Fehler-Mocking
gesturectl profile com.example.App --secs 5 --out p.json # Speedscope-kompatibler CPU-Sampling-Profiler
gesturectl serve --port 8080 --lan                       # Live-Web-Hub + Freigabelinks + Remote-/api/mcp
scripts/gesturectl-remote --url http://mac:8080 list     # Remote-CLI- & MCP-Brücke unter Linux, Windows und WSL
gesturectl logs com.example.App --seconds 5              # vereinheitlichte App-Protokolle streamen
gesturectl webinspector list                             # WKWebView-Ziele ohne Safari (Simulator & USB)
gesturectl budget --json                                 # Host-Simulator-Startbudget & Eigentümer
gesturectl physical list                                 # verbundene physische iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # Szenario als Test ausführen, JUnit-Ausgabe
gesturectl run login.json --all-devices                  # nacheinander auf jedem gestarteten Gerät
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` endet bei einem Fehler mit einem Exit-Code ungleich null und lässt sich so direkt in GitHub Actions oder Jenkins einsetzen.

## KI-Agenten und MCP

`gesturectl mcp` startet einen token-effizienten **MCP v2**-Server mit 8 aktionsgemultiplexten Domänenwerkzeugen (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`), die `tools/list` um 48 % verkleinern, `structuredContent` mit einzeiligen Zusammenfassungen zurückgeben, 1x-JPEG-Bildschirmfotos mit optionalen nummerierten AX-Hilfslinien unterstützen und AX-Deltas direkt in Aktionsantworten einbetten (`describe: true`). Übergebe `--legacy-tools`, um die ursprünglichen 41 Werkzeuge beim Namen zu behalten. Ein sofort einsatzbereiter Agent-Skill liegt unter [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Geräte-Leases, Budgets & kooperatives Handoff** verhindern, dass mehrere Agenten und Menschen auf demselben Simulator zusammenstoßen: Host-RAM-/Speicherbudgets vermeiden unkontrollierte Simulator-Starts (und halten stets einen Slot für Xcode Previews frei), externe `xcodebuild`/`simctl`-Läufe werden ausfallsicher erkannt, geschützte oder von Menschen bediente Geräte werden niemals übernommen, und Agenten können Geräte mit `handoff` höflich anfragen oder freigeben.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Themes

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Theme-Einstellungen">

Wähle eines unter Einstellungen (⌘,) > **Themes** oder wechsle schnell über Darstellung > Theme.

- Grundlagen: System, Hell, Dunkel
- 12 Paletten aus Entwicklertools: Catppuccin Latte und Mocha, Dracula, GitHub Dark und Light, Gruvbox Dark und Light, Nord, One Dark, Solarized Dark und Light, Tokyo Night
- **Transparenz**: Der Schreibtisch scheint durch die Arbeitsfläche hinter dem Gerät. Aus, wenn „Transparenz reduzieren“ aktiviert ist.
- **Themes durchsuchen**: Installiere Themes direkt aus dem öffentlichen Repository [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) oder zieh eine `.ghtheme`-Datei auf die App.

Ein eigenes Theme gebaut? Schick es als Pull Request an das Themes-Repository.

<br clear="right">

## Aus dem Quellcode bauen

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # baut und öffnet build/GestureHub.app
swift test                       # Unit-Tests
```

- Release-DMG (signiert und notarisiert): `./scripts/package-release.sh`
- Funktionsweise, Eingabewege pro Gerät, Grenzen: **[ARCHITECTURE.md](ARCHITECTURE.md)** und **[Funktionsübersicht](docs/CAPABILITY_LEDGER.md)**

| Ordner | Aufgabe |
| --- | --- |
| `Sources/GestureHub` | Native dreispaltige Simulator-Hub-App für macOS 26 (SwiftUI · SceneKit-3D-Foldable-Bühne) |
| `Sources/gesturectl` | Kommandozeilentool und MCP v2 / Legacy-Server |
| `scripts/gesturectl-remote` | Abhängigkeitsfreie Remote-CLI- & HTTP-`/api/mcp`-Brücke für Linux, Windows (`.cmd`) und WSL |
| `Sources/GestureKit` | Gesten-Engine, 0-%-CPU-Freeze, Vision-OCR, proxyfreies Net-Mocking, Profiler, APFS-Snapshots, Web Hub, AX-Baum, Budgets/Handoff, WebInspector, Brücke für physische Geräte, MCP-Server |
| `Sources/SimBridge` | Objective-C-Schicht für CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation und Vision |
| `Packages/ViewInspector` | TCC-freier Metal-3D-View-Hierarchie-Inspektor für Debug-signierte Simulator-Apps |
| `Packages/SensorReplay` | Eigenständiges, MIT-lizenziertes Swift-Paket zum Nutzen bereitgestellter Sensorzeitachsen in iOS-/watchOS-Apps |
| `PhysicalRunner/` | Vom Nutzer signierter, verschlüsselter (AES-256-GCM) XCTest-Runner für physische iPhone, iPad und Apple Watch |
| `skills/gesturehub/` | Agent-Skill und kompakte Referenzdokumentation für MCP v2-Workflows |
| `GestureLab/` | iOS-Test-App, die zur Überprüfung im Simulator installiert wird |
| `site/` · `docs/` | Website, Anleitung und Engineering-Blog in 16 Sprachen (GitHub Pages) |

## Gut zu wissen

- GestureHub stützt sich auf **private Frameworks** von Xcode, daher kann ein größeres Xcode-Update es unbrauchbar machen. Die App sucht zur Laufzeit, was sie braucht, und sagt dir, was nicht verfügbar ist.
- Das Nachrichtenformat für drei oder mehr Finger ist von Apple nicht dokumentiert; es wurde durch Beobachtung erarbeitet und auf der iOS-27.0-Runtime überprüft.
- Die Automatisierung physischer iPhone, iPad und Apple Watch ist über `gesturectl physical` und MCP `physical` verfügbar (erfordert eine ausdrückliche UUID-Freigabe pro Sitzung und ein entsperrtes Gerät; bei aktiviertem Code-Sperrbildschirm werden Eingaben abgewiesen, während Bildschirmfotos weiterhin möglich sind).

## Über Froloth

**[Froloth](https://github.com/Froloth)** ist eine Open-Source-Organisation, gegründet von zwei leidenschaftlichen iOS-Entwicklern. Uns liegt es am Herzen, bessere Entwicklungsumgebungen und Werkzeuge zu schaffen und zu teilen, und wir erforschen und entwickeln aktiv agentenbasierte Plattformen und Automatisierungs-Workflows.

## Mitwirken

Melde Fehler und Ideen unter [Issues](https://github.com/Froloth/GestureHub/issues). Pull Requests sind willkommen, ebenso Übersetzungen dieser README.

## Mitwirkende

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Lizenz

[GPL-3.0](LICENSE) für GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) steht eigenständig unter der MIT-Lizenz, damit Apps das Paket ohne GPL-Verpflichtungen einbinden können. Die Symbole im Inspektor stammen aus [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) und [Lucide](https://github.com/lucide-icons/lucide) (ISC). Details siehe [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV und Vision Pro sind Marken von Apple Inc. GestureHub steht in keiner Verbindung zu Apple.
