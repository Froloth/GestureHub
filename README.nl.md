<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub-icoon">

# GestureHub

### Bedien de Simulator alsof je hem in je hand hebt.

Een macOS-app die **echte multi-touch** naar de Xcode Simulator stuurt en je apparaten beheert vanuit een **geünificeerde Simulator Hub**.<br>
Gebaren met 10 vingers, 3D-scharnierpodium voor iPhone Duo, directe freeze met 0% CPU, Vision OCR in 0,26 s en proxyvrije netwerkmocking,<br>
plus automatisering op afstand via browser en Linux · Windows met CLI en MCP v2 op één plek.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · **Nederlands** · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installeren)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domeintools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ai-agents-en-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#bijdragers)

**[Website](https://froloth.github.io/GestureHub/nl/)** · **[Gebruikershandleiding](https://froloth.github.io/GestureHub/nl/guide/)** · **[Blog](https://froloth.github.io/GestureHub/nl/blog/)** · **[Downloaden](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Technische notities](ARCHITECTURE.md)** · **[Mogelijkhedenoverzicht](docs/CAPABILITY_LEDGER.md)** · **[Thema's](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Hoofdvenster van GestureHub: een iPhone-scherm in het midden, de werkbalk links en de inspector rechts, waar een knijpgebaar wordt ingesteld">
</picture>

</div>

<br>

## Waarom GestureHub

Het apparaatvenster van Xcode en de Simulator houden op bij **twee** vingers. Ook de coördinaatgebaren van XCUITest gaan niet verder dan knijpen en draaien met twee vingers.
GestureHub generaliseert hetzelfde invoerpad dat Xcode gebruikt, haalt de limiet op het aantal vingers weg en maakt van wat je met de hand doet iets dat je kunt herhalen, opnemen en controleren.

|  | Simulator · apparaatvenster | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Tikken, vegen, knijpen met 3+ vingers | - | - | **✓** (tot 10) |
| Systeemgebaren vanaf de rand | ✓ | - | **✓** |
| Meerdere vingers direct bedienen met de muis | tot 2 | - | **✓** |
| Opnemen, afspelen, scenario's | - | in code | **✓** |
| Visuele regressietests (referentieafbeeldingen) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| MCP-server voor AI-agents (AX-structuur, WebInspector, handoff) | - | - | **✓** |
| Directe freeze met 0% CPU (&lt;10 ms) · APFS CoW-snapshots · installatiecache &lt;5 ms | - | - | **✓** |
| Vision OCR in 0,26 s · proxyvrije `URLSession`-netwerkmocking · CPU-profiler | - | - | **✓** |
| 3D-scharnierpodium voor iPhone Duo · 1:1 verplaatsen · Vooraanzicht (`⌥⌘0`) · Herstel (`⌘0`) | deels | - | **✓** |
| VM-vrije externe Web Hub &amp; MCP voor Linux · Windows · browser | - | - | **✓** |
| Automatisering voor fysieke iPhone · iPad · Apple Watch | - | ✓ | **✓** (HID · XCTest) |
| Kijken, knijpen en knijpen met twee handen op Vision Pro | ✓ | deels | **✓** |

## Functies

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Veel vingers, één muis
⇧-klik om vingers vast te zetten en sleep om ze allemaal tegelijk te verplaatsen. ⌥ knijpt en draait, ⌘ beweegt één vinger los van de rest. Knijpen en draaien op het trackpad komen gewoon als twee vingers binnen.

### 🎯 Negen precieze gebaren
Tikken, lang drukken, slepen, vegen, knijpen, draaien, knijpen + draaien, rand, slepen en neerzetten. Stel straal, hoek, duur en easing in met getallen en bekijk het pad vooraf.

### ⏺️ Opnemen en afspelen
Neem wat je met de hand doet op als scenario en combineer daarna gebaren, knoppen, tekstinvoer, schermcontroles, een bevroren statusbalk en locatie in één flow.

### 🧭 AX-structuur, WebInspector en SensorReplay
Lees de toegankelijkheidsstructuur van de simulator uit met compacte delta's, elementacties en genummerde hulplijnen op screenshots. Inspecteer `WKWebView`-pagina's zonder Safari (met automatische geheimmaskering) en zet meerkanaals sensortijdlijnen klaar met de MIT-gelicentieerde `SensorReplay` SDK.

</td>
<td width="50%" valign="top">

### 🧪 Testen, diagnostiek en turbo-runtime
Directe freeze met 0% CPU (`freeze`), APFS Copy-on-Write-snapshots (`saved`), `<5 ms` Mach-O `LC_UUID`-installatiecache (`app-cache`), tikken op tekst met Vision OCR in 0,26 s (`ocr tap`), proxyvrije `URLSession`-netwerkopname en foutsimulatie (`net`), Speedscope CPU-profiler (`profile`), HIG-toegankelijkheidsaudits (`ax audit`), JUnit, XCUITest-export en monkeytests met seed.

### 🥽 3D-vouwbaar, Vision Pro, fysiek en Web Hub
3D-scharnierpodium met 31 botten voor iPhone Duo (0,05 ms zero-copy live schermen, 3D-raycasting met bone skinning, geprojecteerde `⌥`/`⌥⇧`-multitouchcirkels, fysieke 3D-knoppen van titanium, 1:1 verplaatsen van de apparaatpositie, `⌥⌘0` Vooraanzicht & `⌘0` standaardwaarden herstellen, dubbele opname), iPhone/iPad-knoppen, Watch-kroon en koppeling, TV-afstandsbediening, kijken/knijpen op Vision Pro, fysieke CoreDevice HID en versleutelde XCTest-runner, plus een ingebouwde Web Hub (`serve`) en `gesturectl-remote` voor Linux, Windows en browsers.

### 🤖 Agent-ready MCP v2 en budgetten
8 actie-gemultiplexte MCP v2-domeintools (48% kleiner toolschema, gestructureerde JSON + compacte samenvattingen, 1x JPEG-screenshots, `--legacy-tools` voor de oorspronkelijke 41 tools), automatische opstartbudgetten voor RAM/schijf van de host, detectie van externe tools en beleefde agent-handoff.

### 🎨 Kleuren die je al kent
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Een thema is één JSON-bestand, dus je kunt er makkelijk zelf een maken en delen.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Tabblad Scenario in het Dracula-thema">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Tabblad Apparaat in het Catppuccin Latte-thema">
</div>

## Installeren

1. **[Download GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Open de DMG en sleep GestureHub naar de map Apps.
3. Start een simulator en open GestureHub. Je kunt ook een apparaat opstarten via het apparaatmenu in de werkbalk.

Nieuw met GestureHub? De [gebruikershandleiding](https://froloth.github.io/GestureHub/nl/guide/) laat zien hoe directe bediening en scenario's werken en hoe je `gesturectl` en MCP koppelt.

> [!NOTE]
> **Vereisten**: macOS 26 of nieuwer, een Mac met Apple Silicon, Xcode met simulatorruntimes (getest met Xcode 27.3).
> De app is ondertekend met een Developer ID en genotariseerd door Apple. Omdat hij rechtstreeks de simulatorframeworks van Xcode gebruikt, wordt hij hier verspreid en niet via de App Store.
> De app is beschikbaar in 16 talen en volgt de taal van je Mac. Je kunt ook een taal kiezen via Instellingen > Algemeen.

## Directe bediening

Gebruik de muis of het trackpad op het scherm in het midden, dan komt de beweging als multi-touch in de simulator aan. De hintbalk bovenaan laat zien wat de modificatietoetsen die je ingedrukt houdt doen, en elke vinger die het scherm raakt toont zijn nummer en spoor.

| Invoer | Resultaat |
| --- | --- |
| **Slepen** | Raakt aan met zoveel vingers naast elkaar als ingesteld in de werkbalk links (⌘1-⌘5) |
| **⇧ klik** | Zet daar een vinger vast (tot 10). ⇧-klik op een vastgezette vinger om hem te verwijderen, ⇧-sleep om hem te verplaatsen |
| Slepen *(met vastgezette vingers)* | Alle vastgezette vingers bewegen samen. Een gewone klik is een tik met N vingers |
| **⌥ slepen** | Knijpen en draaien (rond het midden van de vastgezette vingers, als die er zijn) |
| **⌘ slepen** *(met vastgezette vingers)* | De vastgezette vingers blijven liggen en alleen de cursorvinger beweegt |
| **⌥⇧ slepen** | Verplaatst meerdere vingers parallel |
| Slepen vanaf een rand | Systeemgebaren zoals de home-indicator en het berichtencentrum (houd ⌃ ingedrukt om dit uit te zetten) |
| Trackpad | Knijpen en draaien als twee vingers, scrollen als slepen met één vinger |
| Rechtsklik | Vinger vastzetten, tikken of lang drukken, het startpunt van een gebaar instellen, coördinaten kopiëren |
| Toetsenbord | Klik op het scherm en typ om toetsen naar het apparaat te sturen (Koreaanse invoer inbegrepen) |
| Esc | Verwijdert alle vastgezette vingers |
| **Rechtsslepen · ⇧ scrollen** *(3D Duo)* | Verplaatst de positie van het 3D-apparaatmodel 1:1 (of kies de modus **Verplaatsen** in de onderste 3D-balk) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** zet een gedraaid/verplaatst 3D-aanzicht terug naar midden-voor; **⌘0** herstelt richting, 3D-rotatie, -positie en -zoom, vastgezette vingers en bevroren status met behoud van de huidige vouwhoek |

**Vision Pro**: klikken is kijken en knijpen, ⌥ slepen is knijpen met twee handen, ⌘ slepen draait om het gezichtspunt heen, ⌘⌥ slepen verplaatst het gezichtspunt en scrollen draait aan de Digital Crown.

## Opdrachtregel en CI

De app bevat `gesturectl`, dat dezelfde engine gebruikt (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # met drie vingers omhoog vegen
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # met vijf vingers dichtknijpen
gesturectl ax describe                                   # toegankelijkheidsstructuur (of compacte delta)
gesturectl ax tap --label "Sign In"                      # tikken op AX-label / identifier / rol
gesturectl ax audit                                      # geautomatiseerde HIG-toegankelijkheidsaudit (44pt-doelen, labels)
gesturectl ocr tap "Sign In"                             # Vision OCR-tekstherkenning in 0,26 s en direct tikken
gesturectl freeze && gesturectl thaw                     # directe freeze met 0% CPU en wekken in <10 ms
gesturectl saved save clean-auth                         # directe APFS Copy-on-Write simulatorsnapshot
gesturectl net mock-add "/api/pay" --status 503          # proxyvrije in-process URLSession-foutmocking
gesturectl profile com.example.App --secs 5 --out p.json # Speedscope-compatibele CPU-samplingprofiler
gesturectl serve --port 8080 --lan --token T             # live Web Hub + deellinks + externe /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # externe CLI- en MCP-brug op Linux, Windows en WSL
gesturectl logs com.example.App --seconds 5              # uniforme applogs streamen
gesturectl webinspector list                             # WKWebView-doelen zonder Safari (sim & USB)
gesturectl budget --json                                 # simulator-opstartbudget en eigenaars van host
gesturectl physical list                                 # verbonden fysieke iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # scenario als test draaien, JUnit-uitvoer
gesturectl run login.json --all-devices                  # op elk opgestart apparaat om de beurt
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` stopt bij een fout met een exitcode die niet nul is, dus het past zonder gedoe in GitHub Actions of Jenkins.

## AI-agents en MCP

`gesturectl mcp` draait een tokenzuinige **MCP v2**-server met 8 actie-gemultiplexte domeintools (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`) die `tools/list` met 48% verkleinen, `structuredContent` met samenvattingen van één regel teruggeven, 1x JPEG-screenshots met optionele genummerde AX-hulplijnen ondersteunen en AX-delta's direct in actiereacties opnemen (`describe: true`). Geef `--legacy-tools` mee om de oorspronkelijke 41 tools op naam te behouden. Een kant-en-klare agentskill is opgenomen in [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Apparaatreserveringen, budgetten en coöperatieve handoff** voorkomen dat meerdere agents en mensen op dezelfde simulator botsen: hostbudgetten voor RAM en schijf voorkomen ongecontroleerd opstarten (en houden altijd een slot vrij voor Xcode Previews), externe runs van `xcodebuild`/`simctl` worden fail-safe gedetecteerd, beschermde of door mensen bediende apparaten worden nooit overgenomen en agents kunnen apparaten netjes aanvragen of vrijgeven met `handoff`.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Thema's

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Thema-instellingen">

Kies er een in Instellingen (⌘,) > **Thema's**, of wissel snel via Weergave > Thema.

- Basis: Systeem, Licht, Donker
- 12 paletten uit ontwikkeltools: Catppuccin Latte en Mocha, Dracula, GitHub Dark en Light, Gruvbox Dark en Light, Nord, One Dark, Solarized Dark en Light, Tokyo Night
- **Doorschijnendheid**: het bureaublad schijnt door het canvas achter het apparaat heen. Staat uit wanneer "Verminder transparantie" aan staat.
- **Thema's bekijken**: installeer thema's rechtstreeks uit de openbare repository [gesturehub-themes](https://github.com/Froloth/gesturehub-themes), of sleep een `.ghtheme`-bestand op de app.

Zelf een thema gemaakt? Stuur het als pull request naar de themarepository.

<br clear="right">

## Bouwen vanuit de broncode

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # bouwt en opent build/GestureHub.app
swift test                       # unittests
```

- Release-DMG (ondertekend en genotariseerd): `./scripts/package-release.sh`
- Hoe het werkt, invoerpaden per apparaat, beperkingen: **[ARCHITECTURE.md](ARCHITECTURE.md)** en **[Mogelijkhedenoverzicht](docs/CAPABILITY_LEDGER.md)**

| Map | Wat het doet |
| --- | --- |
| `Sources/GestureHub` | Native macOS 26 Simulator Hub-app met 3 kolommen (SwiftUI · SceneKit 3D-vouwbaar podium) |
| `Sources/gesturectl` | Opdrachtregeltool en MCP v2 / legacy-server |
| `scripts/gesturectl-remote` | Externe CLI- en HTTP `/api/mcp`-brug zonder afhankelijkheden voor Linux, Windows (`.cmd`) en WSL |
| `Sources/GestureKit` | Gebarenengine, 0% CPU-freeze, Vision OCR, proxyvrije netwerkmocking, profiler, APFS-snapshots, Web Hub, AX-structuur, budgetten/handoff, WebInspector, brug voor fysieke apparaten, MCP-server |
| `Sources/SimBridge` | Objective-C-laag voor CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation en Vision |
| `Packages/ViewInspector` | Metal 3D-viewhiërarchie-inspector zonder TCC voor debug-ondertekende Simulator-apps |
| `Packages/SensorReplay` | Zelfstandig MIT-gelicentieerd Swift-pakket voor het verwerken van klaargezette sensortijdlijnen in iOS/watchOS-apps |
| `PhysicalRunner/` | Door de gebruiker ondertekende versleutelde (AES-256-GCM) XCTest-runner voor fysieke iPhone, iPad en Apple Watch |
| `skills/gesturehub/` | Agentskill en beknopte referentiedocumentatie voor MCP v2-workflows |
| `GestureLab/` | iOS-testapp die in de simulator wordt geïnstalleerd om te verifiëren |
| `site/` · `docs/` | Website in 16 talen, gebruikershandleiding en engineeringblog (GitHub Pages) |

## Goed om te weten

- GestureHub leunt op **private frameworks** van Xcode, dus een grote Xcode-update kan het breken. Het zoekt tijdens runtime op wat het nodig heeft en meldt wat niet beschikbaar is.
- Het berichtformaat voor drie of meer vingers is niet door Apple gepubliceerd; het is op basis van observatie opgebouwd en geverifieerd op de iOS 27.0-runtime.
- Automatisering van fysieke iPhone, iPad en Apple Watch is beschikbaar via `gesturectl physical` en MCP `physical` (vereist expliciete UUID-toestemming per sessie en een ontgrendeld apparaat; een toegangscodevergrendeling weigert invoer terwijl screenshots wel mogelijk blijven).

## Over Froloth

**[Froloth](https://github.com/Froloth)** is een opensource-organisatie opgericht door twee gedreven iOS-ontwikkelaars. We vinden het belangrijk om betere ontwikkelomgevingen en tools te bouwen en te delen, en we verkennen en ontwikkelen actief platforms en automatiseringsworkflows op basis van AI-agents.

## Bijdragen

Meld bugs en ideeën via [Issues](https://github.com/Froloth/GestureHub/issues). Pull requests zijn welkom, en vertalingen van deze README ook.

## Bijdragers

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licentie

[GPL-3.0](LICENSE) voor GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) heeft een zelfstandige MIT-licentie zodat apps het zonder GPL-verplichtingen kunnen insluiten. De iconen in de inspector komen van [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) en [Lucide](https://github.com/lucide-icons/lucide) (ISC). Zie [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) voor details.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV en Vision Pro zijn handelsmerken van Apple Inc. GestureHub is niet gelieerd aan Apple.
