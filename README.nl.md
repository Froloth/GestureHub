<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub-icoon">

# GestureHub

### Bedien de Simulator alsof je hem in je hand hebt.

Een macOS-app die **echte multi-touch** naar de Xcode Simulator stuurt.<br>
Vegen met drie vingers, knijpen met vijf vingers, kijken en knijpen op Vision Pro, allemaal met je muis,<br>
en dezelfde gebaren geautomatiseerd via scenario's, een CLI en MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · **Nederlands** · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installeren)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#ai-agents-en-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#bijdragers)

**[Website](https://bbdyno.github.io/GestureHub/)** · **[Downloaden](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Technische notities](ARCHITECTURE.md)** · **[Thema's](https://github.com/bbdyno/gesturehub-themes)**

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
| MCP-server voor AI-agents | - | - | **✓** |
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

</td>
<td width="50%" valign="top">

### 🧪 Testen op dezelfde plek
Schermcontrolestappen vergelijken met referentieafbeeldingen en bewaren een verschilafbeelding. Exporteer naar XCUITest-code, schrijf JUnit-rapporten en draai monkeytests met een seed.

### 🥽 Elk apparaat, elke knop
De zijknop, Actieknop en Camerabediening op iPhone en iPad, de Watch-kroon, de afstandsbediening van de TV, het scharnier van de opvouwbare iPhone, en kijken, knijpen en het gezichtspunt op Vision Pro.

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

1. **[Download GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Open de DMG en sleep GestureHub naar de map Apps.
3. Start een simulator en open GestureHub. Je kunt ook een apparaat opstarten via het apparaatmenu in de werkbalk.

Nieuw met GestureHub? De [gebruikershandleiding](https://bbdyno.github.io/GestureHub/guide/) laat zien hoe directe bediening en scenario's werken en hoe je `gesturectl` en MCP koppelt.

> [!NOTE]
> **Vereisten**: macOS 26 of nieuwer, een Mac met Apple Silicon, Xcode met simulatorruntimes (getest met Xcode 27.2).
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

**Vision Pro**: klikken is kijken en knijpen, ⌥ slepen is knijpen met twee handen, ⌘ slepen draait om het gezichtspunt heen, ⌘⌥ slepen verplaatst het gezichtspunt en scrollen draait aan de Digital Crown.

## Opdrachtregel en CI

De app bevat `gesturectl`, dat dezelfde engine gebruikt (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # met drie vingers omhoog vegen
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # met vijf vingers dichtknijpen
gesturectl run login.json --junit report.xml             # scenario als test draaien, JUnit-uitvoer
gesturectl run login.json --all-devices                  # op elk opgestart apparaat om de beurt
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` stopt bij een fout met een exitcode die niet nul is, dus het past zonder gedoe in GitHub Actions of Jenkins.

## AI-agents en MCP

`gesturectl mcp` is een MCP-server met 41 tools. Een agent reserveert een apparaat (`acquire_device`) en tikt, veegt, knijpt, typt, maakt screenshots en draait scenario's.
**Apparaatreserveringen** voorkomen dat meerdere agents en mensen tegelijk dezelfde simulator bedienen, en agents nemen nooit een apparaat over dat iemand gebruikt of dat als beschermd is gemarkeerd.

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
- **Thema's bekijken**: installeer thema's rechtstreeks uit de openbare repository [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes), of sleep een `.ghtheme`-bestand op de app.

Zelf een thema gemaakt? Stuur het als pull request naar de themarepository.

<br clear="right">

## Bouwen vanuit de broncode

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # bouwt en opent build/GestureHub.app
swift test                       # unittests
```

- Release-DMG (ondertekend en genotariseerd): `./scripts/package-release.sh`
- Hoe het werkt, invoerpaden per apparaat, beperkingen: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Map | Wat het doet |
| --- | --- |
| `Sources/GestureHub` | De macOS-app (SwiftUI) |
| `Sources/gesturectl` | Opdrachtregeltool en MCP-server |
| `Sources/GestureKit` | Gebaren plannen en afspelen, scenario's, afbeeldingsvergelijking, JUnit, XCUITest-export |
| `Sources/SimBridge` | Objective-C-laag die CoreSimulator en SimulatorKit tijdens runtime laadt |
| `GestureLab/` | iOS-testapp die in de simulator wordt geïnstalleerd om te verifiëren |
| `docs/` | Website (GitHub Pages) |

## Goed om te weten

- GestureHub leunt op **private frameworks** van Xcode, dus een grote Xcode-update kan het breken. Het zoekt tijdens runtime op wat het nodig heeft en meldt wat niet beschikbaar is.
- Het berichtformaat voor drie of meer vingers is niet door Apple gepubliceerd; het is op basis van observatie opgebouwd en geverifieerd op de iOS 27.0-runtime.
- Fysieke apparaten (iPhone via USB of draadloos) worden niet ondersteund.

## Bijdragen

Meld bugs en ideeën via [Issues](https://github.com/bbdyno/GestureHub/issues). Pull requests zijn welkom, en vertalingen van deze README ook.

## Bijdragers

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licentie

[GPL-3.0](LICENSE). De iconen in de inspector komen van [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) en [Lucide](https://github.com/lucide-icons/lucide) (ISC). Zie [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) voor details.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV en Vision Pro zijn handelsmerken van Apple Inc. GestureHub is niet gelieerd aan Apple.
