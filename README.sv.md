<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub-ikon">

# GestureHub

### Rör vid simulatorn som om du höll den i handen.

En macOS-app som skickar **riktig multitouch** till Xcode Simulator.<br>
Svep med tre fingrar, nyp med fem, blick och nyp på Vision Pro, allt med musen,<br>
och samma gester kan automatiseras med scenarier, ett CLI och MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · **Svenska**

[![Senaste versionen](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installation)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Licens: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP-verktyg](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#ai-agenter-och-mcp)
[![Bidragsgivare](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#bidragsgivare)

**[Webbplats](https://bbdyno.github.io/GestureHub/)** · **[Ladda ner](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Tekniska anteckningar](ARCHITECTURE.md)** · **[Teman](https://github.com/bbdyno/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="GestureHubs huvudfönster: en iPhone-skärm i mitten, verktygsfältet till vänster och inspektören till höger där en nypgest ställs in">
</picture>

</div>

<br>

## Varför GestureHub

Xcodes enhetsfönster och Simulator stannar vid **två** fingrar. Koordinatbaserade gester i XCUITest stannar också vid nyp och rotation med två fingrar.
GestureHub generaliserar samma indataväg som Xcode använder, tar bort gränsen för antalet fingrar och gör det du gör för hand till något du kan upprepa, spela in och verifiera.

|  | Simulator · enhetsfönster | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Tryck, svep och nyp med 3+ fingrar | - | - | **✓** (upp till 10) |
| Systemgester från skärmkanten | ✓ | - | **✓** |
| Direkt styrning av flera fingrar med musen | upp till 2 | - | **✓** |
| Inspelning, uppspelning, scenarier | - | i kod | **✓** |
| Visuella regressionstester (referensbilder) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| MCP-server för AI-agenter | - | - | **✓** |
| Blick, nyp och tvåhandsnyp på Vision Pro | ✓ | delvis | **✓** |

## Funktioner

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Många fingrar, en mus
⇧-klicka för att fästa fingrar på plats och dra sedan för att flytta alla samtidigt. ⌥ nyper och roterar, ⌘ flyttar ett enskilt finger. Nyp och rotation på styrplattan blir två fingrar precis som de är.

### 🎯 Nio precisa gester
Tryck, långt tryck, dra, svep, nyp, rotera, nyp + rotera, kantgest, dra och släpp. Ställ in radie, vinkel, längd och easing med siffror och förhandsgranska banan.

### ⏺️ Spela in och spela upp
Spela in det du gör för hand som ett scenario och kombinera sedan gester, knappar, textinmatning, skärmkontroller, en låst statusrad och plats i ett och samma flöde.

</td>
<td width="50%" valign="top">

### 🧪 Testning på samma ställe
Steg för skärmkontroll jämför mot referensbilder och sparar en diffbild. Exportera till XCUITest-kod, skriv JUnit och kör seedade monkey-tester.

### 🥽 Alla enheter, alla knappar
Sidoknappen, Action-knappen och Camera Control på iPhone och iPad, Watch-kronan, TV-fjärrkontrollen, gångjärnet på den vikbara iPhonen samt blick, nyp och synvinkel på Vision Pro.

### 🎨 Färger du redan känner igen
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Ett tema är en enda JSON-fil, så du kan göra och dela egna.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Fliken Scenario i temat Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Fliken Enhet i temat Catppuccin Latte">
</div>

## Installation

1. **[Ladda ner GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Öppna DMG-filen och dra GestureHub till mappen Program.
3. Starta en simulator och öppna GestureHub. Du kan också starta en enhet från enhetsmenyn i verktygsfältet.

Ny med GestureHub? [Användarguiden](https://bbdyno.github.io/GestureHub/guide/) går igenom direktstyrning, scenarier och hur du kopplar in `gesturectl` och MCP.

> [!NOTE]
> **Krav**: macOS 26 eller senare, en Mac med Apple Silicon, Xcode med simulatorkörmiljöer (testat med Xcode 27.2).
> Appen är signerad med Developer ID och notariserad av Apple. Den använder Xcodes simulatorramverk direkt och distribueras därför här i stället för i App Store.
> Appen finns på 16 språk och följer språket på din Mac. Du kan också välja språk under Inställningar > Allmänt.

## Direktstyrning

Använd musen eller styrplattan på skärmen i mitten så når rörelsen simulatorn som multitouch. Tipsfältet högst upp visar vad de modifierartangenter du håller ned kommer att göra, och varje finger som rör skärmen visar sitt nummer och sitt spår.

| Indata | Resultat |
| --- | --- |
| **Dra** | Rör med så många fingrar sida vid sida som är inställt i verktygsfältet till vänster (⌘1-⌘5) |
| **⇧-klick** | Fäster ett finger där (upp till 10). ⇧-klicka på ett fäst finger för att ta bort det, ⇧-dra för att flytta det |
| Dra *(med fästa fingrar)* | Alla fästa fingrar rör sig tillsammans. Ett vanligt klick är ett tryck med N fingrar |
| **⌥-dra** | Nyp och rotera (runt de fästa fingrarnas mittpunkt om det finns några) |
| **⌘-dra** *(med fästa fingrar)* | De fästa fingrarna ligger kvar medan bara fingret under pekaren rör sig |
| **⌥⇧-dra** | Flyttar flera fingrar parallellt |
| Dra från en kant | Systemgester som hemindikatorn och Notiscenter (håll ned ⌃ för att stänga av) |
| Styrplatta | Nyp och rotation som två fingrar, rullning som dragning med ett finger |
| Högerklick | Fäst ett finger, tryck eller långt tryck, ange en gests startpunkt, kopiera koordinater |
| Tangentbord | Klicka på skärmen och skriv för att skicka tangenter till enheten (koreansk inmatning ingår) |
| Esc | Tar bort alla fästa fingrar |

**Vision Pro**: klick tittar och nyper, ⌥-dra är ett tvåhandsnyp, ⌘-dra kretsar runt synvinkeln, ⌘⌥-dra flyttar synvinkeln och rullning vrider Digital Crown.

## Kommandorad och CI

Appen innehåller `gesturectl`, som använder samma motor (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # svep uppåt med tre fingrar
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # nyp ihop med fem fingrar
gesturectl run login.json --junit report.xml             # kör ett scenario som test, JUnit-utdata
gesturectl run login.json --all-devices                  # på varje startad enhet i tur och ordning
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` avslutas med en nollskild kod vid fel, så det passar direkt in i GitHub Actions eller Jenkins.

## AI-agenter och MCP

`gesturectl mcp` är en MCP-server med 41 verktyg. En agent lånar en enhet (`acquire_device`) och trycker, sveper, nyper, skriver, tar skärmbilder och kör scenarier.
**Enhetslån** hindrar flera agenter och personer från att röra samma simulator samtidigt, och agenter tar aldrig en enhet som en person använder eller som är markerad som skyddad.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Teman

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Temainställningar">

Välj ett i Inställningar (⌘,) > **Teman**, eller byt snabbt via Visa > Tema.

- Grundteman: System, Ljust, Mörkt
- 12 paletter från utvecklarverktyg: Catppuccin Latte och Mocha, Dracula, GitHub Dark och Light, Gruvbox Dark och Light, Nord, One Dark, Solarized Dark och Light, Tokyo Night
- **Genomskinlighet**: skrivbordet syns genom ytan bakom enheten. Av när "Minska genomskinlighet" är på.
- **Bläddra bland teman**: installera teman direkt från det publika förrådet [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes), eller släpp en `.ghtheme`-fil på appen.

Har du gjort ett eget tema? Skicka det som en pull request till temaförrådet.

<br clear="right">

## Bygg från källkod

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # bygger och öppnar build/GestureHub.app
swift test                       # enhetstester
```

- Release-DMG (signerad och notariserad): `./scripts/package-release.sh`
- Hur det fungerar, indatavägar per enhet, begränsningar: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Mapp | Vad den gör |
| --- | --- |
| `Sources/GestureHub` | macOS-appen (SwiftUI) |
| `Sources/gesturectl` | Kommandoradsverktyg och MCP-server |
| `Sources/GestureKit` | Planering och uppspelning av gester, scenarier, bildjämförelse, JUnit, XCUITest-export |
| `Sources/SimBridge` | Objective-C-lager som laddar CoreSimulator och SimulatorKit vid körning |
| `GestureLab/` | iOS-testapp som installeras i simulatorn för verifiering |
| `docs/` | Webbplats (GitHub Pages) |

## Bra att veta

- GestureHub bygger på Xcodes **privata ramverk**, så en större ändring i Xcode kan få det att sluta fungera. Appen letar upp det den behöver vid körning och talar om vad som saknas.
- Meddelandeformatet för tre eller fler fingrar är inte publicerat av Apple. Det har tagits fram genom observation och verifierats på körmiljön för iOS 27.0.
- Fysiska enheter (iPhone via USB eller trådlöst) stöds inte.

## Bidra

Rapportera buggar och idéer under [Issues](https://github.com/bbdyno/GestureHub/issues). Pull requests är välkomna, liksom översättningar av den här README-filen.

## Bidragsgivare

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licens

[GPL-3.0](LICENSE). Ikonerna i inspektören kommer från [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) och [Lucide](https://github.com/lucide-icons/lucide) (ISC). Se [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) för detaljer.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV och Vision Pro är varumärken som tillhör Apple Inc. GestureHub är inte knutet till Apple.
